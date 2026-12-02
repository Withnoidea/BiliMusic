import { app, BrowserWindow, dialog, ipcMain, protocol, shell } from 'electron'
import { createHash } from 'node:crypto'
import fs from 'node:fs/promises'
import { createReadStream, watch, type FSWatcher } from 'node:fs'
import path from 'node:path'
import { Readable } from 'node:stream'
import { isWithin, assertTrustedSender, validateAbsolutePath, audioFile } from './security'
import { configureLocalMetadataCache, readLocalMetadata, readLocalArtwork, readLocalLyrics } from './localMusicMetadata'
import { localTrackIdentity, type LocalNameSource } from './localTrackIdentity'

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
  metadataWarning?: string
  displayUpdatedAt?: string
  fileKey: string
}

interface LocalMusicLibrary {
  folder: string | null
  folders?: string[]
  tracks: LocalMusicTrack[]
  scanWarnings: string[]
  downloads?: Array<{ id: string; fileKey: string }>
}

interface LocalDownloadInput { id: string; filename: string; directory?: string; size?: number }
const fileKey = (filePath: string) => createHash('sha256').update(process.platform === 'win32' ? filePath.toLowerCase() : filePath).digest('hex')

interface AudioEntry {
  folder: string
  filePath: string
}

const audioEntries = new Map<string, AudioEntry>()
const scans = new Map<string, { at: number; result: Promise<LocalMusicLibrary> }>()
const watchers = new Map<string, FSWatcher>()
let identities: Record<string, string> | undefined
let overrides: Record<string, { title: string; artist: string; updatedAt?: string }> = {}
let persistTimer: ReturnType<typeof setTimeout> | undefined
let writeIndex = Promise.resolve()

async function readMusicFolders(): Promise<string[]> {
  try {
    const saved = JSON.parse(await fs.readFile(settingsPath(), 'utf8'))
    const folders = Array.isArray(saved.folders) ? saved.folders : saved.folder ? [saved.folder] : []
    return [...new Set<string>(folders.slice(0, 32).map((folder: string) => validateAbsolutePath(folder)))]
  } catch { return [] }
}

async function saveMusicFolders(folders: string[]) {
  await fs.writeFile(settingsPath(), JSON.stringify({ folder: folders[0] || null, folders }))
  scans.clear()
  for (const [folder, watcher] of watchers) if (!folders.includes(folder)) { watcher.close(); watchers.delete(folder) }
}

async function loadIndex() {
  if (identities) return
  try { const saved = JSON.parse(await fs.readFile(path.join(app.getPath('userData'), 'local-track-index.json'), 'utf8')); identities = saved.identities || {}; overrides = saved.overrides || {} } catch { identities = {} }
}

function persistIndex() {
  clearTimeout(persistTimer)
  persistTimer = setTimeout(() => {
    const content = JSON.stringify({ identities, overrides })
    writeIndex = writeIndex.catch(() => {}).then(async () => {
      const target = path.join(app.getPath('userData'), 'local-track-index.json')
      await fs.writeFile(target + '.tmp', content)
      await fs.rename(target + '.tmp', target)
    }).catch(() => {})
  }, 400)
}

function watchFolder(folder: string) {
  if (watchers.has(folder)) return
  try {
    let timer: ReturnType<typeof setTimeout> | undefined
    const watcher = watch(folder, { recursive: true, persistent: false }, () => {
      scans.clear(); clearTimeout(timer)
      timer = setTimeout(() => { BrowserWindow.getAllWindows().forEach(window => { if (!window.isDestroyed()) window.webContents.send('local-music:changed') }) }, 500)
    })
    watcher.on('error', () => { watcher.close(); watchers.delete(folder) })
    watcher.on('close', () => clearTimeout(timer))
    watchers.set(folder, watcher)
  } catch { /* Manual refresh remains available on file systems without watchers. */ }
}

function settingsPath() {
  return path.join(app.getPath('userData'), MUSIC_FOLDER_FILE)
}

async function readMusicFolder(): Promise<string | null> {
  return (await readMusicFolders())[0] || null
}

async function saveMusicFolder(folder: string) {
  await saveMusicFolders([folder])
}

async function indexFolder(folder: string, nameSource: LocalNameSource = 'smart'): Promise<LocalMusicLibrary> {
  await loadIndex()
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
      const stat = await fs.stat(realFile)
      const identity = stat.ino ? `${stat.dev}:${stat.ino}` : realFile
      const token = identities![identity] || createHash('sha256').update(filePath).digest('hex')
      identities![identity] = token
      if (audioEntries.size >= MAX_TRACKS * 2) audioEntries.delete(audioEntries.keys().next().value!)
      audioEntries.set(token, { folder, filePath })
      const metadata = await readLocalMetadata(realFile).catch(() => { metadataFailures++; return null })
      const names = localTrackIdentity(filePath, metadata, nameSource)
      const custom = overrides['local-' + token]
      tracks.push({
        id: `local-${token}`,
        fileKey: fileKey(realFile),
        title: custom?.title || names.title,
        artist: custom?.artist || names.artist,
        displayUpdatedAt: custom?.updatedAt,
        metadataWarning: names.metadataWarning,
        album: names.ignoreAlbum ? undefined : metadata?.album || undefined,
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
  persistIndex()
  const warnings = scanWarnings.length ? [`有 ${scanWarnings.length} 个子文件夹无法读取，已跳过这些文件夹。`] : []
  if (metadataFailures) warnings.push(`${metadataFailures} 个文件的音频信息无法读取，已保留文件名；可尝试播放或检查文件是否损坏。`)
  if (files.length >= MAX_TRACKS) warnings.push(`曲库最多显示 ${MAX_TRACKS} 首歌曲，请选择更具体的文件夹。`)
  return {
    folder,
    tracks,
    scanWarnings: warnings,
  }
}

async function getLibrary(nameSource: LocalNameSource = 'smart', downloads?: LocalDownloadInput[]): Promise<LocalMusicLibrary> {
  const folders = await readMusicFolders()
  const library: LocalMusicLibrary = { folder: folders[0] || null, folders, tracks: [], scanWarnings: [] }
  const seen = new Set<string>()
  for (const folder of folders) {
    try {
      const key = nameSource + ':' + folder
      let cached = scans.get(key)
      if (!cached || Date.now() - cached.at > 30000) { cached = { at: Date.now(), result: indexFolder(folder, nameSource) }; scans.set(key, cached) }
      const indexed = await cached.result
      for (const track of indexed.tracks) { if (!seen.has(track.fileKey) && library.tracks.length < MAX_TRACKS) { seen.add(track.fileKey); library.tracks.push(track) } }
      library.scanWarnings.push(...indexed.scanWarnings)
      watchFolder(folder)
    } catch { scans.delete(nameSource + ':' + folder); library.scanWarnings.push(`文件夹暂时不可用：${folder}。请连接磁盘或重新定位；其他音乐仍可播放。`) }
  }
  if (downloads === undefined) return library
  if (!Array.isArray(downloads) || downloads.length > MAX_TRACKS) throw new Error('无效的下载列表')
  const matches: Array<{ id: string; fileKey: string }> = []
  let cursor = 0
  await Promise.all(Array.from({ length: Math.min(4, downloads.length) }, async () => {
    while (cursor < downloads.length) {
      const item = downloads[cursor++]
      if (!item || typeof item.id !== 'string' || item.id.length > 160 || typeof item.filename !== 'string') continue
      try {
        const target = await fs.realpath(await audioFile(item.filename, item.directory))
        const stat = await fs.stat(target)
        if (stat.isFile() && stat.size > 0 && (!item.size || item.size === stat.size)) matches.push({ id: item.id, fileKey: fileKey(target) })
      } catch { /* Unavailable or unauthorized files stay recorded for a later retry. */ }
    }
  }))
  return { ...library, downloads: matches }
}

export async function resolveLocalAudioSource(trackId: string) {
  if (typeof trackId !== 'string' || !/^local-[a-f0-9]{64}$/.test(trackId)) throw new Error('无效的本地歌曲')
  const token = trackId.slice('local-'.length)
  if (!audioEntries.has(token)) await getLibrary()
  const entry = audioEntries.get(token)
  if (!entry) throw new Error('歌曲不存在，请刷新本地音乐')
  const [folder, filePath] = await Promise.all([fs.realpath(entry.folder), fs.realpath(entry.filePath)])
  if (!isWithin(folder, filePath) || !(await fs.lstat(filePath)).isFile()) throw new Error('歌曲超出授权音乐文件夹')
  return { filePath, folder }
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
  configureLocalMetadataCache(path.join(app.getPath('userData'), 'local-metadata-cache.json'))
  ipcMain.handle('local-music:list', async (event, nameSource: LocalNameSource = 'smart', downloads?: LocalDownloadInput[], force = false): Promise<LocalMusicLibrary> => {
    assertTrustedSender(event)
    if (!['smart', 'filename', 'tags'].includes(nameSource)) throw new Error('无效的名称来源')
    if (force) scans.clear()
    return getLibrary(nameSource, downloads)
  })

  ipcMain.handle('local-music:add-folder', async event => {
    assertTrustedSender(event)
    const window = getWindow()
    if (!window) return null
    const result = await dialog.showOpenDialog(window, { title: '添加音乐文件夹', properties: ['openDirectory', 'multiSelections'] })
    if (result.canceled) return null
    const folders = await readMusicFolders()
    for (const selected of result.filePaths) {
      const folder = await fs.realpath(validateAbsolutePath(selected))
      if (folder === path.parse(folder).root || !(await fs.stat(folder)).isDirectory()) throw new Error('请选择具体的音乐文件夹')
      if (!folders.includes(folder)) folders.push(folder)
    }
    if (folders.length > 32) throw new Error('最多添加 32 个音乐文件夹')
    await saveMusicFolders(folders)
    return getLibrary()
  })
  ipcMain.handle('local-music:remove-folder', async (event, folder: string) => {
    assertTrustedSender(event)
    await saveMusicFolders((await readMusicFolders()).filter(item => item !== folder))
    return getLibrary()
  })
  ipcMain.handle('local-music:replace-folder', async (event, previous: string) => {
    assertTrustedSender(event)
    const folders = await readMusicFolders()
    if (!folders.includes(previous)) throw new Error('该文件夹已移除')
    const window = getWindow()
    if (!window) return null
    const result = await dialog.showOpenDialog(window, { title: '重新定位音乐文件夹', defaultPath: previous, properties: ['openDirectory'] })
    if (result.canceled || !result.filePaths[0]) return null
    const folder = await fs.realpath(validateAbsolutePath(result.filePaths[0]))
    if (folder === path.parse(folder).root || !(await fs.stat(folder)).isDirectory()) throw new Error('请选择具体的音乐文件夹')
    await saveMusicFolders([...new Set(folders.map(item => item === previous ? folder : item))])
    return getLibrary()
  })
  ipcMain.handle('local-music:set-display', async (event, id: string, title: string, artist: string) => {
    assertTrustedSender(event)
    await resolveLocalAudioSource(id)
    if (typeof title !== 'string' || !title.trim() || title.length > 500 || typeof artist !== 'string' || artist.length > 500) throw new Error('请输入有效歌名和歌手')
    await loadIndex(); overrides[id] = { title: title.trim(), artist: artist.trim() || '未知艺术家', updatedAt: new Date().toISOString() }; persistIndex(); scans.clear()
    return getLibrary()
  })
  ipcMain.handle('local-music:show-file', async (event, id: string) => {
    assertTrustedSender(event)
    const source = await resolveLocalAudioSource(id)
    shell.showItemInFolder(source.filePath)
  })
  ipcMain.handle('local-music:audio-url', async (event, id: string) => {
    assertTrustedSender(event)
    await resolveLocalAudioSource(id)
    return 'bilimusic-local-audio://local/' + id.slice(6)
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
