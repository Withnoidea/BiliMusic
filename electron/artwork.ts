import { app, ipcMain, nativeImage, net } from 'electron'
import fs from 'node:fs/promises'
import path from 'node:path'
import { createHash } from 'node:crypto'
import { catalogJson, neteaseSong } from './musicCatalog'
import { assertTrustedSender } from './security'
import { musicText, scoreArtworkSong } from '../src/utils/musicIdentity'
import type { ArtworkRequest, ArtworkResult, CatalogSong } from '../src/types/musicCatalog'

const MAX_IMAGE = 1024 * 1024
const pending = new Map<string, Promise<ArtworkResult | null>>()
const waiting: Array<() => void> = []
let active = 0

function validate(input: ArtworkRequest): ArtworkRequest {
  if (!input || typeof input.title !== 'string' || typeof input.artist !== 'string' || input.title.length > 200 || input.artist.length > 200 || (input.album !== undefined && (typeof input.album !== 'string' || input.album.length > 200)) || !Number.isFinite(input.duration) || input.duration < 0 || input.duration > 86400) throw new Error('无效的歌曲封面查询')
  return { title: input.title.trim(), artist: input.artist.trim(), album: input.album?.trim(), duration: input.duration }
}

export function artworkImageUrl(value: string): string | null {
  try {
    const url = new URL(value)
    if (url.protocol !== 'https:' || url.username || url.password || (url.port && url.port !== '443')) return null
    if (!['music.126.net', 'gtimg.cn'].some(host => url.hostname === host || url.hostname.endsWith('.' + host))) return null
    return url.href
  } catch { return null }
}

export function webpDimensions(bytes: Buffer): { width: number; height: number } | null {
  if (bytes.length < 30 || bytes.toString('ascii', 0, 4) !== 'RIFF' || bytes.toString('ascii', 8, 12) !== 'WEBP' || bytes.readUInt32LE(4) + 8 > bytes.length) return null
  const format = bytes.toString('ascii', 12, 16)
  if (format === 'VP8X') return { width: bytes.readUIntLE(24, 3) + 1, height: bytes.readUIntLE(27, 3) + 1 }
  if (format === 'VP8L' && bytes[20] === 0x2f) return { width: 1 + (bytes[21] | (bytes[22] & 0x3f) << 8), height: 1 + ((bytes[22] >> 6) | bytes[23] << 2 | (bytes[24] & 0x0f) << 10) }
  if (format === 'VP8 ' && bytes.toString('hex', 23, 26) === '9d012a') return { width: bytes.readUInt16LE(26) & 0x3fff, height: bytes.readUInt16LE(28) & 0x3fff }
  return null
}

async function imageData(value: string): Promise<string | null> {
  const url = artworkImageUrl(value)
  if (!url) return null
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), 8000)
  try {
    const response = await net.fetch(url, { credentials: 'omit', signal: controller.signal, redirect: 'error', headers: { Accept: 'image/jpeg,image/png,image/webp', Referer: url.includes('gtimg.cn') ? 'https://y.qq.com/' : 'https://music.163.com/' } })
    if (!response.ok || !/^image\/(?:jpe?g|png|webp)(?:;|$)/i.test(response.headers.get('content-type') || '') || Number(response.headers.get('content-length')) > MAX_IMAGE || !response.body) return null
    const reader = response.body.getReader()
    const chunks: Uint8Array[] = []
    let bytes = 0
    while (true) {
      const next = await reader.read()
      if (next.done) break
      bytes += next.value.length
      if (bytes > MAX_IMAGE) { await reader.cancel(); return null }
      chunks.push(next.value)
    }
    const buffer = Buffer.concat(chunks)
    const webp = webpDimensions(buffer)
    // Chromium decodes WebP; nativeImage only reliably accepts PNG/JPEG on Windows.
    if (webp) return webp.width >= 16 && webp.height >= 16 && webp.width <= 4096 && webp.height <= 4096 ? 'data:image/webp;base64,' + buffer.toString('base64') : null
    const image = nativeImage.createFromBuffer(buffer)
    if (image.isEmpty()) return null
    const size = image.getSize()
    if (size.width > 4096 || size.height > 4096 || size.width < 16 || size.height < 16) return null
    return image.resize({ width: Math.min(384, size.width), quality: 'good' }).toDataURL()
  } finally { clearTimeout(timer) }
}

async function qqSongs(input: ArtworkRequest): Promise<CatalogSong[]> {
  const url = new URL('https://c.y.qq.com/soso/fcgi-bin/client_search_cp')
  for (const [key, value] of Object.entries({ w: artworkQuery(input), format: 'json', p: '1', n: '8' })) url.searchParams.set(key, value)
  const data = await catalogJson(url.href, 'https://y.qq.com/')
  if (data.code !== 0 || !Array.isArray(data.data?.song?.list)) return []
  return data.data.song.list.map((song: any) => ({ id: 'qq:' + song.songid, title: String(song.songname || ''), artist: (song.singer || []).map((artist: any) => artist.name).join(' / '), album: String(song.albumname || ''), duration: Number(song.interval) || 0, coverUrl: /^[a-zA-Z0-9]+$/.test(song.albummid || '') ? `https://y.gtimg.cn/music/photo_new/T002R300x300M000${song.albummid}.jpg` : '' }))
}

async function neteaseSongs(input: ArtworkRequest): Promise<CatalogSong[]> {
  const url = new URL('https://music.163.com/api/search/get')
  for (const [key, value] of Object.entries({ s: artworkQuery(input), type: '1', limit: '8' })) url.searchParams.set(key, value)
  const data = await catalogJson(url.href, 'https://music.163.com/')
  return Array.isArray(data.result?.songs) ? data.result.songs.map(neteaseSong) : []
}

function artworkQuery(input: ArtworkRequest) {
  const title = input.title.replace(/\s*\([^)]*(?:feat\.?|ft\.?)\s[^)]*\)/gi, '').trim()
  return `${title} ${input.artist.split(' / ')[0]}`
}

async function findArtwork(input: ArtworkRequest): Promise<ArtworkResult | null> {
  for (const source of ['qq', 'netease'] as const) {
    try {
      const songs = await (source === 'qq' ? qqSongs(input) : neteaseSongs(input))
      const choices = songs.map(song => ({ song, score: scoreArtworkSong(input, song) })).filter((choice): choice is { song: CatalogSong; score: number } => choice.score !== null).sort((a, b) => b.score - a.score || Number(musicText(b.song.album) === musicText(input.album || '')) - Number(musicText(a.song.album) === musicText(input.album || '')))
      for (const { song } of choices.slice(0, 2)) {
        if (!song.coverUrl && source === 'netease') {
          const id = song.id.slice('netease:'.length)
          if (!/^\d{1,20}$/.test(id)) continue
          const c = encodeURIComponent(JSON.stringify([{ id: Number(id) }]))
          const detail = await catalogJson(`https://music.163.com/api/v3/song/detail?c=${c}`, 'https://music.163.com/')
          const row = detail.songs?.find((item: any) => String(item.id) === id)
          if (row) song.coverUrl = neteaseSong(row).coverUrl
        }
        const dataUrl = await imageData(song.coverUrl)
        if (dataUrl) return { dataUrl, source, title: song.title, artist: song.artist, album: song.album }
      }
    } catch { /* Keep embedded artwork/playback working when an online provider is unavailable. */ }
  }
  return null
}

async function trimCache(directory: string) {
  const files = (await fs.readdir(directory)).filter(file => /^[a-f0-9]{64}\.json$/.test(file))
  if (files.length <= 300) return
  const entries = await Promise.all(files.map(async file => ({ file, time: (await fs.stat(path.join(directory, file))).mtimeMs })))
  entries.sort((a, b) => b.time - a.time)
  await Promise.all(entries.slice(300).map(entry => fs.unlink(path.join(directory, entry.file)).catch(() => {})))
}

export async function lookupArtwork(raw: ArtworkRequest): Promise<ArtworkResult | null> {
  const input = validate(raw)
  if (!input.title || !input.artist || /^(?:未知歌手|unknown artist)$/i.test(input.artist)) return null
  const key = createHash('sha256').update(JSON.stringify([musicText(input.title), musicText(input.artist), musicText(input.album || ''), Math.round(input.duration)])).digest('hex')
  if (pending.has(key)) return pending.get(key)!
  if (pending.size >= 64) throw new Error('封面查询繁忙，请稍后重试')
  const request = (async () => {
    const directory = path.join(app.getPath('userData'), 'music-artwork')
    const file = path.join(directory, key + '.json')
    try {
      const cached = await fs.readFile(file, 'utf8')
      if (cached.length < 2 * MAX_IMAGE) {
        const value = JSON.parse(cached)
        if (value.expires > Date.now() && (value.result === null || (['qq', 'netease'].includes(value.result?.source) && /^data:image\/(?:png|webp);base64,[a-z0-9+/=]+$/i.test(value.result?.dataUrl) && scoreArtworkSong(input, { ...value.result, duration: input.duration }) !== null))) return value.result
      }
    } catch { /* Missing cache is normal. */ }
    if (active >= 2) await new Promise<void>(resolve => waiting.push(resolve))
    else active++
    try {
      const result = await findArtwork(input)
      await fs.mkdir(directory, { recursive: true })
      await fs.writeFile(file + '.tmp', JSON.stringify({ result, expires: Date.now() + (result ? 30 * 24 * 60 : 5) * 60 * 1000 })).then(() => fs.rename(file + '.tmp', file)).catch(() => {})
      void trimCache(directory).catch(() => {})
      return result
    } finally { const next = waiting.shift(); if (next) next(); else active-- }
  })()
  pending.set(key, request)
  try { return await request } finally { pending.delete(key) }
}

export function registerArtworkHandlers() {
  ipcMain.handle('music-catalog:artwork', (event, input: ArtworkRequest) => { assertTrustedSender(event); return lookupArtwork(input) })
}
