import { app, ipcMain, net } from 'electron'
import fs from 'node:fs/promises'
import path from 'node:path'
import { assertTrustedSender } from './security'
import type { CatalogSong, ChartSnapshot, ChartSong } from '../src/types/musicCatalog'

const CHARTS = [
  { id: 'netease-hot', name: '网易云热歌榜', url: 'https://music.163.com/discover/toplist?id=3778678', playlist: '3778678' },
  { id: 'netease-new', name: '网易云新歌榜', url: 'https://music.163.com/discover/toplist?id=3779629', playlist: '3779629' },
  { id: 'qq-hot', name: 'QQ音乐热歌榜', url: 'https://y.qq.com/n/ryqq/toplist/26', playlist: '26' },
] as const
const MAX_SONGS = 80
let snapshot: ChartSnapshot | null = null
let pendingCharts: Promise<ChartSnapshot> | null = null

export async function catalogJson(url: string, referer: string): Promise<any> {
  const controller = new AbortController()
  const timeout = setTimeout(() => controller.abort(), 8000)
  try {
    const response = await net.fetch(url, { signal: controller.signal, credentials: 'omit', headers: { Referer: referer, Accept: 'application/json', 'User-Agent': 'BiliMusic/1.4 (https://github.com/Withnoidea/BiliMusic)' } })
    if (!response.ok) throw new Error(`音乐信息服务返回 ${response.status}`)
    if (Number(response.headers.get('content-length')) > 4 * 1024 ** 2) throw new Error('音乐信息响应过大')
    const text = await response.text()
    if (text.length > 4 * 1024 ** 2) throw new Error('音乐信息响应过大')
    return JSON.parse(text)
  } finally { clearTimeout(timeout) }
}

export function neteaseSong(row: any): CatalogSong {
  return { id: 'netease:' + row.id, title: String(row.name || ''), artist: (row.ar || row.artists || []).map((artist: any) => artist.name).filter(Boolean).join(' / '), album: String(row.al?.name || row.album?.name || ''), duration: Number(row.dt || row.duration || 0) / 1000, coverUrl: String(row.al?.picUrl || row.album?.picUrl || '').replace(/^http:/, 'https:') }
}

async function chart(definition: typeof CHARTS[number]): Promise<ChartSong[]> {
  let songs: CatalogSong[], updatedAt = Date.now()
  if (definition.id === 'qq-hot') {
    const data = await catalogJson('https://c.y.qq.com/v8/fcg-bin/fcg_v8_toplist_cp.fcg?topid=26&format=json', 'https://y.qq.com/')
    if (data.code !== 0 || !Array.isArray(data.songlist)) throw new Error('QQ音乐榜单暂时不可用')
    updatedAt = Date.parse(data.date) || updatedAt
    songs = data.songlist.slice(0, MAX_SONGS).map(({ data: row }: any) => ({ id: 'qq:' + row.songid, title: String(row.songname || ''), artist: (row.singer || []).map((artist: any) => artist.name).join(' / '), album: String(row.albumname || ''), duration: Number(row.interval) || 0, coverUrl: /^[a-zA-Z0-9]+$/.test(row.albummid || '') ? `https://y.gtimg.cn/music/photo_new/T002R300x300M000${row.albummid}.jpg` : '' }))
  } else {
    const data = await catalogJson(`https://music.163.com/api/v6/playlist/detail?id=${definition.playlist}&n=${MAX_SONGS}`, 'https://music.163.com/')
    if (data.code !== 200 || !Array.isArray(data.playlist?.tracks)) throw new Error('网易云榜单暂时不可用')
    updatedAt = Number(data.playlist.updateTime) || updatedAt
    const ids = (data.playlist.trackIds || []).slice(0, MAX_SONGS).map((entry: any) => Number(entry.id)).filter(Number.isSafeInteger)
    let rows = data.playlist.tracks
    if (ids.length > rows.length) {
      const c = encodeURIComponent(JSON.stringify(ids.map((id: number) => ({ id }))))
      const detail = await catalogJson(`https://music.163.com/api/v3/song/detail?c=${c}`, 'https://music.163.com/')
      if (detail.code === 200 && Array.isArray(detail.songs)) {
        const indexed = new Map(detail.songs.map((song: any) => [song.id, song]))
        rows = ids.map((id: number) => indexed.get(id)).filter(Boolean)
      }
    }
    songs = rows.slice(0, MAX_SONGS).map(neteaseSong)
  }
  return songs.map((song, index) => ({ ...song, chartId: definition.id, chartName: definition.name, chartUrl: definition.url, rank: index + 1, updatedAt })).filter(song => song.title && song.artist && song.duration > 0)
}

export async function publicCharts(): Promise<ChartSnapshot> {
  const file = path.join(app.getPath('userData'), 'public-music-charts.json')
  if (!snapshot) {
    try {
      const cached = JSON.parse(await fs.readFile(file, 'utf8'))
      if (Array.isArray(cached.songs) && cached.songs.length <= MAX_SONGS * CHARTS.length && Number.isFinite(cached.fetchedAt) && cached.songs.every((song: ChartSong) => CHARTS.some(source => source.id === song.chartId) && typeof song.title === 'string' && typeof song.artist === 'string' && Number.isFinite(song.rank))) snapshot = cached
    } catch { /* A damaged cache never becomes chart content. */ }
  }
  if (snapshot && Date.now() - snapshot.fetchedAt < 60 * 60 * 1000) return { ...snapshot, stale: false }
  if (pendingCharts) return pendingCharts
  pendingCharts = (async () => {
    const results = await Promise.allSettled(CHARTS.map(chart))
    const pools = results.map(result => result.status === 'fulfilled' ? result.value : [])
    const songs: ChartSong[] = []
    for (let index = 0; index < MAX_SONGS; index++) for (const pool of pools) if (pool[index]) songs.push(pool[index])
    if (!songs.length) {
      if (snapshot && Date.now() - snapshot.fetchedAt < 7 * 24 * 60 * 60 * 1000) return { ...snapshot, stale: true }
      throw new Error('公开音乐榜单暂时无法加载，请检查网络后重试')
    }
    snapshot = { songs, fetchedAt: Date.now(), stale: false, unavailable: CHARTS.filter((_source, index) => !pools[index].length).map(source => source.name) }
    await fs.writeFile(file + '.tmp', JSON.stringify(snapshot)).then(() => fs.rename(file + '.tmp', file)).catch(() => {})
    return snapshot
  })()
  try { return await pendingCharts } finally { pendingCharts = null }
}

export function registerMusicCatalogHandlers() {
  ipcMain.handle('music-catalog:charts', event => { assertTrustedSender(event); return publicCharts() })
}
