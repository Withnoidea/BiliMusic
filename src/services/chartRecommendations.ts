import { searchVideo, type SearchResult } from '@/services/bilibiliApi'
import { parseDuration } from '@/utils/duration'
import { musicText, sameArtist, scoreSongVideo } from '@/utils/musicIdentity'
import type { ChartSong } from '@/types/musicCatalog'
import type { MusicFeedOptions, VideoInfo } from './api'

interface MatchEntry { at: number; video: SearchResult | null }
const CACHE_KEY = 'bilimusic_chart_matches_v1'
const matches = new Map<string, MatchEntry>()
const pending = new Map<string, Promise<SearchResult | null>>()
let restored = false
let nextSearchAt = 0

const matchKey = (song: ChartSong) => JSON.stringify([song.id, song.title, song.artist, Math.round(song.duration)])
function restoreMatches() {
  if (!restored) {
    restored = true
    try { for (const [key, value] of Object.entries(JSON.parse(localStorage.getItem(CACHE_KEY) || '{}')).slice(-400)) matches.set(key, value as MatchEntry) } catch { /* Empty cache. */ }
  }
}

function cachedMatch(song: ChartSong) {
  const cached = matches.get(matchKey(song))
  return cached && Number.isFinite(cached.at) && Date.now() - cached.at < (cached.video ? 24 * 60 : 20) * 60 * 1000 ? cached : undefined
}

async function matchSong(song: ChartSong): Promise<SearchResult | null> {
  restoreMatches()
  const key = matchKey(song)
  const cached = cachedMatch(song)
  if (cached) return cached.video
  const existing = pending.get(key)
  if (existing) return existing
  const request = (async () => {
    const startAt = Math.max(Date.now(), nextSearchAt)
    // Spread searches across four workers instead of serializing every 350ms.
    nextSearchAt = startAt + 150
    if (startAt > Date.now()) await new Promise(resolve => setTimeout(resolve, startAt - Date.now()))
    const response = await searchVideo(`${song.title} ${song.artist.split(' / ')[0]}`, 1, 20, { order: 'totalrank' })
    const choices = (response.result || []).map(video => ({ video, score: scoreSongVideo(song, { title: video.title, artist: video.author, duration: parseDuration(video.duration) }) })).filter((choice): choice is { video: SearchResult; score: number } => choice.score !== null).sort((a, b) => b.score - a.score || (b.video.play || 0) - (a.video.play || 0))
    const video = choices[0]?.video || null
    matches.set(key, { at: Date.now(), video })
    if (matches.size > 400) matches.delete(matches.keys().next().value!)
    try { localStorage.setItem(CACHE_KEY, JSON.stringify(Object.fromEntries(matches))) } catch { /* Playback never requires storage. */ }
    return video
  })()
  pending.set(key, request)
  try { return await request } finally { pending.delete(key) }
}

export async function getChartMusicFeed(options: MusicFeedOptions): Promise<VideoInfo[]> {
  restoreMatches()
  const snapshot = await window.electronAPI?.musicCatalog?.charts()
  if (!snapshot?.songs.length) throw new Error('暂时无法读取公开音乐榜单，请检查网络后刷新')
  const requested = Math.max(1, Math.min(24, options.limit || 18))
  const unique = new Map<string, ChartSong>()
  for (const song of snapshot.songs) {
    if (options.chartId && options.chartId !== song.chartId) continue
    const key = musicText(song.title + ' ' + song.artist)
    if (!unique.has(key)) unique.set(key, song)
  }
  const pool = [...unique.values()]
  const offset = Math.abs(Math.floor(options.seed)) % Math.max(1, pool.length)
  const candidates = [...pool.slice(offset), ...pool.slice(0, offset)]
  const preferred = (options.recentTracks || []).slice(0, 30)
  if (options.mode === 'recommend') candidates.sort((a, b) => Number(preferred.some(track => sameArtist(track.artist, b.artist))) - Number(preferred.some(track => sameArtist(track.artist, a.artist))))
  const result: Array<{ order: number; video: VideoInfo }> = []
  const used = new Set(options.seenTrackIds)
  let cursor = 0, consecutiveErrors = 0, searches = 0
  const maximumSearches = Math.max(24, requested * 2)
  await Promise.all(Array.from({ length: 4 }, async () => {
    while (cursor < candidates.length && result.length < requested && !options.signal?.aborted) {
      const order = cursor++, song = candidates[order]
      const cached = cachedMatch(song)
      if (cached && (!cached.video || used.has(cached.video.bvid))) continue
      if (!cached && (searches >= maximumSearches || consecutiveErrors >= 3)) continue
      if (!cached) searches++
      try {
        const video = await matchSong(song)
        consecutiveErrors = 0
        if (!video || options.signal?.aborted || used.has(video.bvid) || result.length >= requested) continue
        // Validate cached matches again; cache contents cannot bypass strict admission.
        if (scoreSongVideo(song, { title: video.title, artist: video.author, duration: parseDuration(video.duration) }) === null) continue
        used.add(video.bvid)
        result.push({ order, video: {
          bvid: video.bvid, aid: video.aid, cid: 0, title: song.title, desc: video.description || '', album: song.album,
          pic: song.coverUrl || video.pic.replace(/^(?:http:)?\/\//, 'https://'), ownerName: song.artist, ownerMid: 0, duration: parseDuration(video.duration), musicCategory: true,
          stat: { view: video.play || 0, like: 0, favorite: 0 },
          recommendation: { chartName: song.chartName, chartUrl: song.chartUrl, rank: song.rank, updatedAt: song.updatedAt, videoTitle: video.title.replace(/<[^>]*>/g, ''), uploader: video.author, stale: snapshot.stale },
        } })
        options.onProgress?.(Math.min(result.length, requested), requested)
      } catch { consecutiveErrors++ }
    }
  }))
  if (options.signal?.aborted) throw new DOMException('已取消加载', 'AbortError')
  if (!result.length) throw new Error(consecutiveErrors ? 'B站歌曲匹配暂时不可用，请稍后刷新' : '本批榜单暂无可确认的未展示歌曲，请换一批或切换榜单')
  return result.sort((a, b) => a.order - b.order).map(item => item.video)
}
