import { app, BrowserWindow, dialog, ipcMain, protocol } from 'electron'
import { createHash } from 'node:crypto'
import fs from 'node:fs/promises'
import { createReadStream } from 'node:fs'
import path from 'node:path'
import { Readable } from 'node:stream'
import { isWithin, assertTrustedSender, validateAbsolutePath } from './security'
import { readLocalMetadata, readLocalArtwork, readLocalLyrics } from './localMusicMetadata'

const MUSIC_FOLDER_FILE = 'local-music-folder.json'
const AUDIO_EXTENSIONS = new Set(['.aac', '.flac', '.m4a', '.mp3', '.oga', '.ogg', '.opus', '.wav'])
const MAX_TRACKS = 10000
const MAX_DEPTH = 24

interface LocalMusicTrack {
  id: string
  title: string
  artist: string
  album?: string
  coverUrl: string
  duration: number
  videoUrl: string
  bvid: string
  playCount: number
  isLiked: boolean
  isLocal: true
  localAudioUrl: string
  lyricSearchQuery: string
  audioFormat: string
}

interface LocalMusicLibrary {
  folder: string | null
  tracks: LocalMusicTrack[]
  scanWarnings: string[]
}

interface AudioEntry {
  folder: string
  filePath: string
}

const audioEntries = new Map<string, AudioEntry>()

function settingsPath() {
  return path.join(app.getPath('userData'), MUSIC_FOLDER_FILE)
}

async function readMusicFolder(): Promise<string | null> {
  try {
    const saved = JSON.parse(await fs.readFile(settingsPath(), 'utf8'))
    if (typeof saved.folder !== 'string') return null
    return await fs.realpath(validateAbsolutePath(saved.folder))
  } catch {
    return null
  }
}

async function saveMusicFolder(folder: string) {
  await fs.writeFile(settingsPath(), JSON.stringify({ folder }), 'utf8')
}

function trackNames(filename: string) {
  const basename = path.basename(filename, path.extname(filename)).replace(/^\d{1,3}[.\s_-]+/, '').trim()
  const parts = basename.split(/\s+[-–—]\s+/)
  if (parts.length > 1) {
    return { artist: parts[0].trim() || '\u672a\u77e5\u827a\u672f\u5bb6', title: parts.slice(1).join(' - ').trim() || basename }
  }
  return { artist: '\u672a\u77e5\u827a\u672f\u5bb6', title: basename || filename }
}

async function indexFolder(folder: string): Promise<LocalMusicLibrary> {
  const tracks: LocalMusicTrack[] = []
  const files: string[] = []
  const scanWarnings: string[] = []
  const pending: Array<{ folder: string; depth: number }> = [{ folder, depth: 0 }]

  while (pending.length && files.length < MAX_TRACKS) {
    const current = pending.pop()!
    let entries
    try {
      entries = await fs.readdir(current.folder, { withFileTypes: true })
    } catch {
      if (current.depth === 0) throw new Error('\u65e0\u6cd5\u8bfb\u53d6\u97f3\u4e50\u6587\u4ef6\u5939\uff0c\u8bf7\u68c0\u67e5\u6587\u4ef6\u5939\u6743\u9650\u6216\u78c1\u76d8\u8fde\u63a5\u3002')
      scanWarnings.push(current.folder)
      continue
    }

    for (const entry of entries) {
      if (files.length >= MAX_TRACKS) break
      const filePath = path.join(current.folder, entry.name)
      if (entry.isDirectory() && current.depth < MAX_DEPTH) {
        pending.push({ folder: filePath, depth: current.depth + 1 })
        continue
      }
      if (!entry.isFile() || !AUDIO_EXTENSIONS.has(path.extname(entry.name).toLowerCase())) continue

      files.push(filePath)
    }
  }

  let cursor = 0
  let metadataFailures = 0
  await Promise.all(Array.from({ length: Math.min(4, files.length) }, async () => {
    while (cursor < files.length) {
      const filePath = files[cursor++]
      const realFile = await fs.realpath(filePath).catch(() => null)
      if (!realFile || !isWithin(folder, realFile)) { metadataFailures++; continue }
      const token = createHash('sha256').update(filePath).digest('hex')
      if (audioEntries.size >= MAX_TRACKS * 2) audioEntries.delete(audioEntries.keys().next().value!)
      audioEntries.set(token, { folder, filePath })
      const names = trackNames(filePath)
      const metadata = await readLocalMetadata(realFile).catch(() => { metadataFailures++; return null })
      tracks.push({
        id: `local-${token}`,
        title: metadata?.title || names.title,
        artist: metadata?.artist || names.artist,
        album: metadata?.album || undefined,
        coverUrl: metadata?.hasArtwork ? `bilimusic-local-audio://artwork/${token}` : '',
        duration: metadata?.duration || 0,
        videoUrl: '',
        bvid: '',
        playCount: 0,
        isLiked: false,
        isLocal: true,
        localAudioUrl: `bilimusic-local-audio://local/${token}`,
        lyricSearchQuery: path.basename(filePath, path.extname(filePath)),
        audioFormat: metadata?.audioFormat || path.extname(filePath).slice(1).toUpperCase(),
      })
    }
  }))

  tracks.sort((left, right) => left.title.localeCompare(right.title, 'zh-CN'))
  const warnings = scanWarnings.length ? [`有 ${scanWarnings.length} 个子文件夹无法读取，已跳过这些文件夹。`] : []
  if (metadataFailures) warnings.push(`${metadataFailures} 个文件的音频信息无法读取，已保留文件名；可尝试播放或检查文件是否损坏。`)
  if (files.length >= MAX_TRACKS) warnings.push(`曲库最多显示 ${MAX_TRACKS} 首歌曲，请选择更具体的文件夹。`)
  return {
    folder,
    tracks,
    scanWarnings: warnings,
  }
}

async function getLibrary(): Promise<LocalMusicLibrary> {
  const folder = await readMusicFolder()
  if (!folder) return { folder: null, tracks: [], scanWarnings: [] }
  return indexFolder(folder)
}

function contentType(filePath: string) {
  const extension = path.extname(filePath).toLowerCase()
  if (extension === '.mp3') return 'audio/mpeg'
  if (extension === '.m4a') return 'audio/mp4'
  if (extension === '.aac') return 'audio/aac'
  if (extension === '.flac') return 'audio/flac'
  if (extension === '.wav') return 'audio/wav'
  if (extension === '.opus') return 'audio/ogg; codecs=opus'
  if (extension === '.oga' || extension === '.ogg') return 'audio/ogg'
  return 'application/octet-stream'
}

async function serveAudio(request: Request): Promise<Response> {
  const url = new URL(request.url)
  const token = url.pathname.slice(1)
  if (!['local', 'artwork'].includes(url.hostname) || !/^[a-f0-9]{64}$/.test(token) || !['GET', 'HEAD'].includes(request.method)) {
    return new Response(null, { status: 404 })
  }

  let entry = audioEntries.get(token)
  if (!entry) {
    const folder = await readMusicFolder()
    if (folder) {
      await indexFolder(folder)
      entry = audioEntries.get(token)
    }
  }
  if (!entry) return new Response(null, { status: 404 })

  try {
    const [realFolder, realFile] = await Promise.all([fs.realpath(entry.folder), fs.realpath(entry.filePath)])
    const stat = await fs.stat(realFile)
    if (!isWithin(realFolder, realFile) || !stat.isFile()) return new Response(null, { status: 404 })

    if (url.hostname === 'artwork') {
      const artwork = await readLocalArtwork(realFile)
      if (!artwork) return new Response(null, { status: 404 })
      return new Response(request.method === 'HEAD' ? null : new Uint8Array(artwork.data), {
        headers: { 'Content-Type': artwork.contentType, 'Content-Length': String(artwork.data.length), 'Cache-Control': 'no-store', 'Access-Control-Allow-Origin': 'app://local' },
      })
    }

    const headers = new Headers({
      'Accept-Ranges': 'bytes',
      'Cache-Control': 'no-store',
      'Content-Type': contentType(realFile),
      'Last-Modified': stat.mtime.toUTCString(),
    })
    const range = request.headers.get('range')
    let start = 0
    let end = Math.max(0, stat.size - 1)
    let status = 200
    if (range) {
      const match = range.match(/^bytes=(\d*)-(\d*)$/)
      if (!match || stat.size === 0) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${stat.size}` } })
      if (!match[1]) {
        const suffixLength = Number(match[2])
        if (!suffixLength) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${stat.size}` } })
        start = Math.max(0, stat.size - suffixLength)
      } else {
        start = Number(match[1])
        if (match[2]) end = Math.min(end, Number(match[2]))
      }
      if (start >= stat.size || start > end) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${stat.size}` } })
      status = 206
      headers.set('Content-Range', `bytes ${start}-${end}/${stat.size}`)
    }

    const length = stat.size === 0 ? 0 : end - start + 1
    headers.set('Content-Length', String(length))
    if (request.method === 'HEAD' || length === 0) return new Response(null, { status, headers })
    const stream = createReadStream(realFile, { start, end })
    return new Response(Readable.toWeb(stream) as ReadableStream, { status, headers })
  } catch {
    return new Response(null, { status: 404 })
  }
}

export function registerLocalMusicHandlers(getWindow: () => BrowserWindow | null) {
  ipcMain.handle('local-music:list', async (event): Promise<LocalMusicLibrary> => {
    assertTrustedSender(event)
    return getLibrary()
  })

  ipcMain.handle('local-music:select-folder', async (event, requestedDefault?: string): Promise<LocalMusicLibrary | null> => {
    assertTrustedSender(event)
    const defaultPath = requestedDefault ? validateAbsolutePath(requestedDefault) : await readMusicFolder() || app.getPath('music')
    const window = getWindow()
    if (!window) return null
    const result = await dialog.showOpenDialog(window, {
      defaultPath,
      properties: ['openDirectory'],
      title: '\u9009\u62e9\u672c\u5730\u97f3\u4e50\u6587\u4ef6\u5939',
    })
    if (result.canceled || !result.filePaths[0]) return null
    const folder = await fs.realpath(result.filePaths[0])
    if (!(await fs.stat(folder)).isDirectory() || folder === path.parse(folder).root) throw new Error('\u8bf7\u9009\u62e9\u5177\u4f53\u7684\u97f3\u4e50\u6587\u4ef6\u5939')
    const library = await indexFolder(folder)
    await saveMusicFolder(folder)
    return library
  })

  ipcMain.handle('local-music:get-lyrics', async (event, trackId: string) => {
    assertTrustedSender(event)
    if (typeof trackId !== 'string' || !/^local-[a-f0-9]{64}$/.test(trackId)) throw new Error('无效的本地歌曲')
    const token = trackId.slice('local-'.length)
    if (!audioEntries.has(token)) await getLibrary()
    const entry = audioEntries.get(token)
    if (!entry) return null
    return readLocalLyrics(entry.folder, entry.filePath)
  })

  protocol.handle('bilimusic-local-audio', serveAudio)
}
