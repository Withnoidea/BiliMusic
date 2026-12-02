import fs from 'node:fs/promises'
import path from 'node:path'
import { parseFile } from 'music-metadata'
import { isWithin } from './security'

export interface LocalAudioMetadata {
  title: string
  artist: string
  album: string
  duration: number
  audioFormat: string
  hasArtwork: boolean
  embeddedLyrics: string
}

const metadataCache = new Map<string, { fingerprint: string; result: Promise<LocalAudioMetadata> }>()
const artworkCache = new Map<string, { fingerprint: string; data: Uint8Array; contentType: string }>()
const MAX_LYRIC_BYTES = 512 * 1024
let diskFile = ''
let diskLoaded: Promise<void> | undefined
const diskEntries = new Map<string, { fingerprint: string; metadata: LocalAudioMetadata }>()
let diskTimer: ReturnType<typeof setTimeout> | undefined
let diskWriting = Promise.resolve()

export function configureLocalMetadataCache(file: string) {
  if (diskFile === file) return
  diskFile = file; diskLoaded = undefined; diskEntries.clear(); metadataCache.clear()
}

async function loadDiskCache() {
  if (!diskFile) return
  if (!diskLoaded) diskLoaded = (async () => {
    try {
      if ((await fs.stat(diskFile)).size > 16 * 1024 * 1024) return
      const saved = JSON.parse(await fs.readFile(diskFile, 'utf8'))
      if (saved.version !== 1 || !Array.isArray(saved.entries)) return
      for (const [file, entry] of saved.entries.slice(-10000)) {
        const value = entry?.metadata
        if (typeof file !== 'string' || typeof entry.fingerprint !== 'string' || !value || !['title', 'artist', 'album', 'audioFormat', 'embeddedLyrics'].every(key => typeof value[key] === 'string') || !Number.isFinite(value.duration) || value.duration < 0 || typeof value.hasArtwork !== 'boolean') continue
        diskEntries.set(file, entry)
      }
    } catch { /* A missing or stale cache always falls back to the original audio. */ }
  })()
  await diskLoaded
}

function persistMetadata() {
  if (!diskFile) return
  clearTimeout(diskTimer)
  diskTimer = setTimeout(() => {
    const file = diskFile
    const entries = [...diskEntries].slice(-10000)
    let content = JSON.stringify({ version: 1, entries })
    while (Buffer.byteLength(content) > 16 * 1024 * 1024 && entries.length) { entries.splice(0, Math.max(1, Math.floor(entries.length / 4))); content = JSON.stringify({ version: 1, entries }) }
    diskWriting = diskWriting.catch(() => {}).then(async () => { await fs.writeFile(file + '.tmp', content); await fs.rename(file + '.tmp', file) }).catch(() => {})
  }, 500)
  diskTimer.unref?.()
}

function timestamp(milliseconds: number) {
  const seconds = Math.max(0, milliseconds / 1000)
  return `[${String(Math.floor(seconds / 60)).padStart(2, '0')}:${(seconds % 60).toFixed(2).padStart(5, '0')}]`
}

export async function readLocalMetadata(filePath: string): Promise<LocalAudioMetadata> {
  await loadDiskCache()
  const stat = await fs.stat(filePath)
  const fingerprint = `${stat.size}:${stat.mtimeMs}`
  const cached = metadataCache.get(filePath)
  if (cached?.fingerprint === fingerprint) return cached.result
  const persisted = diskEntries.get(filePath)
  if (persisted?.fingerprint === fingerprint) { const result = Promise.resolve(persisted.metadata); metadataCache.set(filePath, { fingerprint, result }); return result }

  const result = parseFile(filePath, { duration: true }).then(({ common, format, native }) => {
    const lyricTags = common.lyrics || []
    const nativeLyrics = Object.values(native || {}).flat().find(tag => /^(?:TXXX:)?(?:USLT|LYRICS|UNSYNCEDLYRICS|LYRICS_UNSYNCED)$/i.test(tag.id) && typeof tag.value === 'string')?.value
    const synchronized = lyricTags.find(tag => tag.timeStampFormat === 2 && tag.syncText?.some(line => Number.isFinite(line.timestamp)))
    const embeddedLyrics = synchronized
      ? synchronized.syncText.filter(line => Number.isFinite(line.timestamp)).map(line => `${timestamp(line.timestamp!)}${line.text}`).join('\n')
      : lyricTags.map(tag => tag.text || tag.syncText?.map(line => line.text).join('\n') || '').find(text => text.trim()) || (typeof nativeLyrics === 'string' ? nativeLyrics : '')
    return {
      title: common.title?.trim() || '',
      artist: common.artist?.trim() || common.artists?.join(' / ') || '',
      album: common.album?.trim() || '',
      duration: Number.isFinite(format.duration) && format.duration! > 0 ? format.duration! : 0,
      audioFormat: path.extname(filePath).slice(1).toUpperCase(),
      hasArtwork: Boolean(common.picture?.some(picture => /^image\/(?:jpeg|jpg|png|webp|gif)$/.test(picture.format))),
      embeddedLyrics: embeddedLyrics.slice(0, MAX_LYRIC_BYTES),
    }
  })
  if (metadataCache.size >= 10000) metadataCache.delete(metadataCache.keys().next().value!)
  metadataCache.set(filePath, { fingerprint, result })
  try {
    const metadata = await result
    diskEntries.set(filePath, { fingerprint, metadata })
    if (diskEntries.size > 10000) diskEntries.delete(diskEntries.keys().next().value!)
    persistMetadata()
    return metadata
  } catch (error) {
    if (metadataCache.get(filePath)?.result === result) metadataCache.delete(filePath)
    throw error
  }
}

export async function readLocalArtwork(filePath: string) {
  const stat = await fs.stat(filePath)
  const fingerprint = `${stat.size}:${stat.mtimeMs}`
  const cached = artworkCache.get(filePath)
  if (cached?.fingerprint === fingerprint) return cached
  const metadata = await parseFile(filePath)
  const picture = metadata.common.picture?.find(item => /^image\/(?:jpeg|jpg|png|webp|gif)$/.test(item.format) && item.data.length <= 2 * 1024 * 1024)
  if (!picture) return null
  const artwork = { fingerprint, data: picture.data, contentType: picture.format === 'image/jpg' ? 'image/jpeg' : picture.format }
  if (artworkCache.size >= 32) artworkCache.delete(artworkCache.keys().next().value!)
  artworkCache.set(filePath, artwork)
  return artwork
}

function decodeLyrics(buffer: Uint8Array) {
  if (buffer[0] === 0xff && buffer[1] === 0xfe) return new TextDecoder('utf-16le').decode(buffer)
  if (buffer[0] === 0xfe && buffer[1] === 0xff) return new TextDecoder('utf-16be').decode(buffer)
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(buffer)
  } catch {
    return new TextDecoder('gb18030').decode(buffer)
  }
}

export async function readLocalLyrics(folder: string, filePath: string): Promise<{ content: string; source: 'local' | 'embedded' } | null> {
  const [realFolder, realFile] = await Promise.all([fs.realpath(folder), fs.realpath(filePath)])
  if (!isWithin(realFolder, realFile) || !(await fs.stat(realFile)).isFile()) return null
  const basename = path.basename(realFile, path.extname(realFile))
  for (const extension of ['.lrc', '.LRC']) {
    try {
      const sidecar = await fs.realpath(path.join(path.dirname(realFile), basename + extension))
      const stat = await fs.stat(sidecar)
      if (!isWithin(realFolder, sidecar) || !stat.isFile() || stat.size > MAX_LYRIC_BYTES) continue
      const buffer = await fs.readFile(sidecar)
      if (buffer.length > MAX_LYRIC_BYTES) continue
      const content = decodeLyrics(buffer).trim()
      if (content) return { content, source: 'local' }
    } catch {
      continue
    }
  }
  try {
    const metadata = await readLocalMetadata(realFile)
    return metadata.embeddedLyrics ? { content: metadata.embeddedLyrics, source: 'embedded' } : null
  } catch {
    return null
  }
}
