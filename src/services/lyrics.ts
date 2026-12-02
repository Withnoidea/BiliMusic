/**
 * 歌词服务（渲染层）
 *
 * 数据源：OIAPI QQ Music Lyric。主进程负责跨域请求，本层负责：
 * B站视频标题清洗 → 关键词候选 → QQ音乐候选评分 → LRC 解析 → 缓存 → 手动纠正。
 */

import type { Track } from '@/types'
import { getLyricPreference, saveLyricPreference } from '@/utils/lyricLibrary'

export interface LyricLine {
  time: number
  text: string
  translation?: string
}

export interface LyricResult {
  lines: LyricLine[]
  synced: boolean
  instrumental: boolean
  trackName: string
  artistName: string
  sourceId: string
  source?: 'local' | 'embedded' | 'qq' | 'lrclib'
}

export interface LyricCandidate {
  id: string
  songId: string | number
  mid: string
  trackName: string
  artistName: string
  albumName: string
  duration: number
  image: string
  instrumental?: boolean
}

type RawOiapiSong = Awaited<ReturnType<NonNullable<typeof window.electronAPI>['lyricsApi']['search']>>[number]

function bridge() {
  return typeof window !== 'undefined' ? window.electronAPI?.lyricsApi : undefined
}

async function oiSearch(keyword: string, limit = 10): Promise<LyricCandidate[]> {
  const api = bridge()
  if (!api) return []
  const rows = await api.search(keyword, 1, limit)
  return rows.map(normalizeCandidate).filter(Boolean) as LyricCandidate[]
}

async function oiGetLyric(id: string | number): Promise<{ content: string; instrumental: boolean }> {
  const api = bridge()
  if (!api) return { content: '', instrumental: false }
  const data = await api.get(id, 'lrc')
  return { content: data?.content || data?.conteng || '', instrumental: data?.instrumental === true }
}

function normalizeCandidate(item: RawOiapiSong): LyricCandidate | null {
  if (!item?.name || !item.id) return null
  return {
    id: String(item.id),
    songId: item.id,
    mid: item.mid || '',
    trackName: item.name || '',
    artistName: Array.isArray(item.singer) ? item.singer.join(' / ') : '',
    albumName: item.album || '',
    duration: Number(item.duration) || 0,
    image: item.image || '',
    instrumental: item.instrumental,
  }
}

// ===== B站标题清洗 / 查询候选构造 =====

const NOISE = /(official|lyrics?|audio|video|m\/?v|hd|4k|8k|live|cover|remix|remaster|reimagined|suno|feat\.?|ft\.?|prod\.?|demo|hi-?res|ost|bgm|歌词|动态歌词|高音质|无损|纯享|完整版|官方|现场|翻唱|翻自|改编|原唱|伴奏|钢琴版|弹唱|直播|街唱|试听|修复|重制|超清|字幕|珍藏|节目|片段|合集|歌单|循环|精选|盘点|排行|榜单|小时|分钟|首|教学|讲解)/i
const CJK_NOISE = /(官方版|官方MV|官方音频|官方|现场版|现场|完整版|纯享版|纯享|高音质|无损音质|无损|动态歌词|歌词版|超清|修复版|高清修复|重制版|中日字幕|双语字幕|字幕|试听|伴奏|钢琴版|翻唱|翻自|改编|原唱|纯音乐|直播弹唱|弹唱|街唱|男声|女声|原调|弱混|珍藏|教学|讲解|课程|合集|歌单|循环|精选|盘点|排行榜|榜单|一小时|小时|分钟|首|后台播放|附下载地址|下载地址)/g
const LATIN_NOISE = /\b(official|lyrics?|audio|video|m\/?v|mv|hd|4k|8k|live|cover|remix|remaster(?:ed)?|reimagined|suno|hi-?res|ost|bgm)\b/gi
const SEP = /[-–—_|/\\·•～~「」『』"'`*:：，,;；]/g
const EMOJI = /[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2190}-\u{21FF}\u{2B00}-\u{2BFF}]/gu
const CJK_QUOTE = /[《<]([^》>]+)[》>]/g

function uniqPush(list: string[], value: string) {
  const v = value.replace(/\s+/g, ' ').trim()
  if (v.length >= 2 && !list.some(x => norm(x) === norm(v))) list.push(v)
}

function cleanSeg(raw: string): string {
  if (!raw) return ''
  let s = raw.normalize('NFKC')
  s = s.replace(/#[^\s#]+/g, ' ')
  s = s.replace(EMOJI, ' ')
  s = s.replace(/[!！?？.。]+/g, ' ')
  s = s.replace(CJK_NOISE, ' ')
  s = s.replace(LATIN_NOISE, ' ')
  s = s.replace(/\b\d+\s*(?:首|小时|分钟|mins?|hours?)\b/gi, ' ')
  s = s.replace(SEP, ' ')
  return s.replace(/\s+/g, ' ').trim()
}

export function cleanTitle(raw: string): string {
  if (!raw) return ''
  let s = raw.normalize('NFKC')
  s = s.replace(CJK_QUOTE, ' $1 ')
  s = s.replace(/[【[(（]([^】\])）]*)[】\])）]/g, (_m, inner: string) => (NOISE.test(inner) ? ' ' : ` ${inner} `))
  return cleanSeg(s) || raw.trim().slice(0, 40)
}

function quotedTitles(raw: string): string[] {
  const out: string[] = []
  const normalized = raw.normalize('NFKC')
  for (const match of normalized.matchAll(CJK_QUOTE)) {
    uniqPush(out, cleanSeg(match[1]))
  }
  return out
}

function stripQuoted(raw: string): string {
  return raw.normalize('NFKC').replace(CJK_QUOTE, ' ')
}

function compactKeywordParts(raw: string): string[] {
  const out: string[] = []
  const normalized = raw.normalize('NFKC')
  const parts = normalized
    .replace(CJK_QUOTE, ' $1 ')
    .split(/[【】[\]()（）]|[-–—_|/\\·•～~「」『』"'`*:：，,;；]/)
  for (const part of parts) uniqPush(out, cleanSeg(part))
  return out.filter(part => !NOISE.test(part))
}

function queryCandidates(raw: string, artist = '', originalTitle = ''): string[] {
  const cands: string[] = []
  if (artist.trim()) {
    uniqPush(cands, `${raw} ${artist}`)
    uniqPush(cands, `${artist} ${raw}`)
  }
  if (originalTitle.trim()) uniqPush(cands, originalTitle)
  const quotes = quotedTitles(raw)
  const context = cleanSeg(stripQuoted(raw))

  for (const title of quotes) {
    uniqPush(cands, title)
    if (context) uniqPush(cands, `${title} ${context}`)
  }

  for (const part of compactKeywordParts(raw)) uniqPush(cands, part)
  uniqPush(cands, cleanTitle(raw))

  const compact = cleanTitle(raw).split(' ').filter(token => token.length > 1 && !NOISE.test(token))
  for (const token of compact) uniqPush(cands, token)

  return cands
    .filter(candidate => !/^(av|bv)[\da-z]+$/i.test(candidate))
    .slice(0, 8)
}

// ===== LRC 解析 =====

const TIME_TAG = /\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]/g
const META_LINE = /^(ti|ar|al|by|offset|kana|tool|length):/i

export function parseLrc(lrc: string): LyricLine[] {
  const out: LyricLine[] = []
  const offset = Number(lrc.match(/\[offset:([+-]?\d+)\]/i)?.[1] || 0) / 1000
  for (const rawLine of lrc.split('\n')) {
    TIME_TAG.lastIndex = 0
    const times: number[] = []
    let m: RegExpExecArray | null
    while ((m = TIME_TAG.exec(rawLine)) !== null) {
      const min = parseInt(m[1], 10)
      const sec = parseInt(m[2], 10)
      const frac = m[3] ? parseInt(m[3].padEnd(3, '0').slice(0, 3), 10) / 1000 : 0
      times.push(min * 60 + sec + frac)
    }
    if (!times.length) continue
    const text = rawLine.replace(TIME_TAG, '').trim()
    if (!text || META_LINE.test(text)) continue
    for (const t of times) out.push({ time: Math.max(0, t - offset), text })
  }
  const grouped = new Map<number, LyricLine>()
  for (const line of out.sort((a, b) => a.time - b.time)) {
    const previous = grouped.get(line.time)
    if (!previous) grouped.set(line.time, line)
    else if (previous.text !== line.text && !previous.translation?.split('\n').includes(line.text)) previous.translation = [previous.translation, line.text].filter(Boolean).join('\n')
  }
  return [...grouped.values()]
}

function plainToLines(plain: string): LyricLine[] {
  return plain
    .split('\n')
    .map((t) => t.trim())
    .filter(Boolean)
    .filter((t) => !/^\[(?:ti|ar|al|by|offset|kana|tool|length):.*\]$/i.test(t))
    .map((text) => ({ time: -1, text }))
}

// ===== 相似度 / 候选排序 =====

function norm(s: string): string {
  return (s || '').normalize('NFKC').toLowerCase().replace(/[\s\p{P}\p{S}]/gu, '')
}

function bigrams(s: string): Set<string> {
  const set = new Set<string>()
  if (s.length === 1) { set.add(s); return set }
  for (let i = 0; i < s.length - 1; i++) set.add(s.slice(i, i + 2))
  return set
}

function dice(a: string, b: string): number {
  const na = norm(a)
  const nb = norm(b)
  if (!na || !nb) return 0
  if (na === nb) return 1
  if (na.includes(nb) || nb.includes(na)) return 0.86
  const ba = bigrams(na)
  const bb = bigrams(nb)
  let inter = 0
  for (const g of ba) if (bb.has(g)) inter++
  return (2 * inter) / (ba.size + bb.size)
}

function normIncludes(haystack: string, needle: string): boolean {
  const h = norm(haystack)
  const n = norm(needle)
  return n.length >= 2 && h.includes(n)
}

function scoreCandidate(c: LyricCandidate, ctx: { rawTitle: string; clean: string; duration: number; quoted: string[]; artistName: string }): number {
  const quotedScore = Math.max(0, ...ctx.quoted.map(q => dice(c.trackName, q)))
  let score = 0
  score += normIncludes(ctx.rawTitle, c.trackName) ? 360 : dice(c.trackName, ctx.clean) * 180
  score += normIncludes(ctx.rawTitle, c.artistName) ? 280 : 0
  score += dice(c.artistName, ctx.artistName) * 180
  score += quotedScore * 300
  score += c.albumName && normIncludes(ctx.rawTitle, c.albumName) ? 40 : 0

  if (ctx.duration > 0 && c.duration > 0) {
    const diff = Math.abs(ctx.duration - c.duration)
    if (diff <= 4) score += 130
    else if (diff <= 10) score += 85
    else if (diff <= 25) score += 35
    else score -= Math.min(diff, 240) * 1.25
    if (ctx.duration > 900 && c.duration < 600) score -= 360
  }

  if (/伴奏|karaoke|instrumental/i.test(c.trackName) && !/伴奏|karaoke|instrumental/i.test(ctx.rawTitle)) score -= 120
  if (/翻唱|cover/i.test(c.trackName) && !/翻唱|cover/i.test(ctx.rawTitle)) score -= 80
  return score
}

async function searchBestCandidates(track: Track): Promise<LyricCandidate[]> {
  const artist = /^(?:未知艺术家|未知歌手|unknown(?: artist)?)$/i.test(track.artist.trim()) ? '' : track.artist
  const queries = queryCandidates(
    track.title,
    track.isLocal ? artist : '',
    track.isLocal ? track.lyricSearchQuery : '',
  )
  if (!queries.length) return []

  const seen = new Map<string, LyricCandidate>()
  const responses = await Promise.allSettled(queries.slice(0, 3).map(query => oiSearch(query, 10)))
  if (responses.every(response => response.status === 'rejected')) throw new Error('暂时无法连接歌词服务，请稍后重试')
  for (const response of responses) {
    if (response.status !== 'fulfilled') continue
    for (const row of response.value) if (!seen.has(row.id)) seen.set(row.id, row)
  }

  const ctx = {
    rawTitle: track.isLocal ? `${track.title} ${track.lyricSearchQuery || ''}` : track.title,
    clean: cleanTitle(track.title),
    duration: track.duration || 0,
    quoted: quotedTitles(track.title),
    artistName: track.isLocal ? artist || '' : '',
  }

  return [...seen.values()]
    .filter(candidate => !track.isLocal || !artist || dice(candidate.artistName, artist) >= 0.3)
    .map(candidate => ({ candidate, score: scoreCandidate(candidate, ctx) }))
    .filter(({ candidate, score }) => score >= 120 && (
      normIncludes(ctx.rawTitle, candidate.trackName) || dice(candidate.trackName, ctx.clean) >= 0.35 || ctx.quoted.some(title => dice(candidate.trackName, title) >= 0.6)
    ))
    .sort((left, right) => right.score - left.score)
    .slice(0, 3)
    .map(({ candidate }) => candidate)
}

function lyricToResult(candidate: LyricCandidate, content: string, instrumental = false): LyricResult | null {
  const syncedLines = parseLrc(content)
  const lines = syncedLines.length ? syncedLines : plainToLines(content)
  if (!lines.length && !instrumental) return null
  return {
    lines,
    synced: syncedLines.length > 0,
    instrumental,
    trackName: candidate.trackName,
    artistName: candidate.artistName,
    sourceId: String(candidate.songId),
    source: String(candidate.songId).startsWith('lrclib:') ? 'lrclib' : 'qq',
  }
}

// ===== 缓存 =====

const CACHE_KEY = 'bilimusic_lyrics_v3'
const MISS_TTL = 5 * 60 * 1000
const pendingRequests = new Map<string, Promise<LyricResult | null>>()
const generations = new Map<string, number>()

type CacheEntry =
  | { status: 'ok'; result: LyricResult; signature: string; manual: boolean; ts: number }
  | { status: 'miss'; ts: number; signature: string }

function readCache(): Record<string, CacheEntry> {
  try {
    const value = JSON.parse(localStorage.getItem(CACHE_KEY) || '{}')
    return value && typeof value === 'object' && !Array.isArray(value) ? value : {}
  } catch {
    return {}
  }
}

function writeCache(map: Record<string, CacheEntry>): void {
  try {
    const entries = Object.entries(map)
    if (entries.length > 400) {
      entries.sort((left, right) => right[1].ts - left[1].ts)
      for (const [id, entry] of entries.slice(400)) if (entry.status !== 'ok' || !entry.manual) delete map[id]
    }
    localStorage.setItem(CACHE_KEY, JSON.stringify(map))
  } catch {
    // 配额满等情况忽略。
  }
}

function cacheOk(trackId: string, result: LyricResult, signature: string, manual = false): void {
  const map = readCache()
  map[trackId] = { status: 'ok', result, signature, manual, ts: Date.now() }
  writeCache(map)
}

function cacheMiss(trackId: string, signature: string): void {
  const map = readCache()
  map[trackId] = { status: 'miss', ts: Date.now(), signature }
  writeCache(map)
}

export function clearLyricCache(trackId: string): void {
  generations.set(trackId, (generations.get(trackId) || 0) + 1)
  for (const key of pendingRequests.keys()) if (key.startsWith(`${trackId}:`)) pendingRequests.delete(key)
  const map = readCache()
  delete map[trackId]
  writeCache(map)
}

export async function getLyricForTrack(track: Track): Promise<LyricResult | null> {
  const manual = getLyricPreference(track)?.result
  if (manual) return manual
  const signature = JSON.stringify([track.title, track.artist, Math.round(track.duration || 0), track.lyricSearchQuery, 'identity-v4'])
  const key = `${track.id}:${signature}`
  const pending = pendingRequests.get(key)
  if (pending) return pending
  const generation = generations.get(track.id) || 0
  const current = () => (generations.get(track.id) || 0) === generation
  const request = (async () => {
    const entry = readCache()[track.id]
    if (entry?.status === 'ok' && entry.manual) return entry.result
    if (track.isLocal && /^local-[a-f0-9]{64}$/.test(track.id)) {
      const local = await window.electronAPI?.localMusic?.getLyrics?.(track.id).catch(() => null)
      if (local?.content) {
        const candidate = { id: track.id, songId: track.id, mid: '', trackName: track.title, artistName: track.artist, albumName: track.album || '', duration: track.duration, image: '' }
        const result = lyricToResult(candidate, local.content)
        if (result) return { ...result, source: local.source }
      }
    }
    if (entry?.signature === signature) {
      if (entry.status === 'ok' && entry.result.source !== 'local' && entry.result.source !== 'embedded') return entry.result
      if (entry.status === 'miss' && Date.now() - entry.ts < MISS_TTL) return null
    }
    const candidates = await searchBestCandidates(track)
    let unavailable = 0
    for (const candidate of candidates) {
      try {
        const data = await oiGetLyric(candidate.songId)
        const result = lyricToResult(candidate, data.content, data.instrumental || candidate.instrumental)
        if (!result) continue
        if (current()) cacheOk(track.id, result, signature)
        return result
      } catch {
        unavailable++
      }
    }
    if (unavailable) throw new Error('歌词暂时无法加载，请稍后重试')
    if (current()) cacheMiss(track.id, signature)
    return null
  })()
  pendingRequests.set(key, request)
  try {
    return await request
  } finally {
    if (pendingRequests.get(key) === request) pendingRequests.delete(key)
  }
}

export async function searchLyricCandidates(query: string): Promise<LyricCandidate[]> {
  const q = cleanTitle(query.trim())
  if (!q) return []
  return oiSearch(q, 20)
}

export async function chooseLyricCandidate(trackId: string, record: LyricCandidate): Promise<LyricResult | null> {
  clearLyricCache(trackId)
  const generation = generations.get(trackId)
  const data = await oiGetLyric(record.songId)
  const result = lyricToResult(record, data.content, data.instrumental || record.instrumental)
  if (result && generation === generations.get(trackId)) cacheOk(trackId, result, '', true)
  if (result && typeof window.dispatchEvent === 'function' && typeof CustomEvent === 'function') setTimeout(() => window.dispatchEvent(new CustomEvent('bilimusic:lyric-match-changed', { detail: trackId })), 0)
  return result
}

export function importLyricLrc(track: Track, content: string) {
  if (content.length > 60000) throw new Error('歌词文件过大，请选择 60,000 字符以内的 LRC')
  const lines = parseLrc(content)
  if (!lines.length) throw new Error('没有找到有效的 LRC 时间轴，请检查文件内容')
  const result: LyricResult = { lines, synced: true, instrumental: false, trackName: track.title, artistName: track.artist, sourceId: 'imported', source: 'local' }
  saveLyricPreference(track, { result })
}

export function exportLyricLrc(result: LyricResult, offset = 0) {
  const time = (value: number) => { const seconds = Math.max(0, value - offset); return `[${String(Math.floor(seconds / 60)).padStart(2, '0')}:${(seconds % 60).toFixed(2).padStart(5, '0')}]` }
  return result.lines.map(line => `${time(line.time)}${line.text}${line.translation ? `\n${time(line.time)}${line.translation}` : ''}`).join('\n')
}
