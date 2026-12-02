import type { Playlist, Tombstone, Track } from '@/types'
import type { CloudApi } from '@/types/cloud'
import { getCloudEntries, refreshCloudLibrary, syncAudioLibrary } from '@/services/cloudSync'
import { getDownloadedTracks } from '@/services/downloadManager'
import { hydrateTrack, portableTrack } from './cloudTracks'
import { applyLyricPreferences, exportLyricPreferences, mergeLyricPreferences, validateLyricPreferences, type LyricPreferences } from './lyricLibrary'
import {
  loadAppSettings,
  loadFavoriteTombstones,
  loadFavoriteTracks,
  loadPlaylistTombstones,
  loadPlaylists,
  saveFavoriteTombstones,
  saveFavoriteTracks,
  savePlaylistTombstones,
  savePlaylists,
} from './storage'

const SYNC_FILE = 'sync.json'
const DEVICE_ID_KEY = 'bilimusic_device_id'
const LAST_SYNC_KEY = 'bilimusic_last_sync'
const EPOCH = '1970-01-01T00:00:00.000Z'

export const SYNC_STATE_EVENT = 'bilimusic:sync-state'
export const WEBDAV_CONFIGURED_EVENT = 'bilimusic:webdav-configured'

export interface SyncPayload {
  lyricPreferences?: LyricPreferences
  app: 'biliMusic'
  type: 'sync'
  version: 1
  deviceId: string
  syncedAt: string
  playlists: Playlist[]
  playlistTombstones: Tombstone[]
  favorites: Track[]
  favoriteTombstones: Tombstone[]
}

export interface SyncResult {
  ok: boolean
  message: string
}

function getDeviceId(): string {
  let id = localStorage.getItem(DEVICE_ID_KEY)
  if (!id) {
    id = typeof crypto !== 'undefined' && 'randomUUID' in crypto ? crypto.randomUUID() : `dev_${Date.now()}`
    localStorage.setItem(DEVICE_ID_KEY, id)
  }
  return id
}

export function getLastSync(): string {
  return localStorage.getItem(LAST_SYNC_KEY) || ''
}
function setLastSync(at: string): void {
  localStorage.setItem(LAST_SYNC_KEY, at)
  window.dispatchEvent(new CustomEvent(SYNC_STATE_EVENT))
}

// 墓碑合并：同 id 取较晚的 deletedAt
function mergeTombstones(a: Tombstone[], b: Tombstone[]): Tombstone[] {
  const map = new Map<string, string>()
  for (const t of [...a, ...b]) {
    const prev = map.get(t.id)
    if (!prev || t.deletedAt > prev) map.set(t.id, t.deletedAt)
  }
  return [...map.entries()].map(([id, deletedAt]) => ({ id, deletedAt }))
}

// 通用双向合并：按 id 取版本时间戳较新者；墓碑晚于版本则删除胜出；存活项的墓碑被剪除。
// ISO 8601 字符串可直接字典序比较时间先后。
function mergeItems<T>(
  local: T[],
  remote: T[],
  localTombs: Tombstone[],
  remoteTombs: Tombstone[],
  getId: (t: T) => string,
  getVersion: (t: T) => string,
): { items: T[]; tombstones: Tombstone[] } {
  const tombs = mergeTombstones(localTombs, remoteTombs)
  const tombById = new Map(tombs.map((t) => [t.id, t.deletedAt]))

  const byId = new Map<string, T>()
  for (const item of [...local, ...remote]) {
    const id = getId(item)
    const existing = byId.get(id)
    if (!existing || getVersion(item) > getVersion(existing)) byId.set(id, item)
  }

  const items: T[] = []
  const survivingIds = new Set<string>()
  for (const item of byId.values()) {
    const id = getId(item)
    const deletedAt = tombById.get(id)
    if (deletedAt && deletedAt >= getVersion(item)) continue // 删除胜出
    items.push(item)
    survivingIds.add(id)
  }
  const tombstones = tombs.filter((t) => !survivingIds.has(t.id)) // 已被更新版本取代的墓碑剪除
  return { items, tombstones }
}

function parsePayload(content: string | null): SyncPayload | null {
  if (content === null) return null
  const fail = () => { throw new Error('云端同步文件损坏或版本不兼容，已停止同步；请先备份并检查 sync.json') }
  let parsed
  try { parsed = JSON.parse(content) } catch { return fail() }
  const date = (value: unknown) => typeof value === 'string' && /^\d{4}-\d{2}-\d{2}T/.test(value) && Number.isFinite(Date.parse(value))
  const track = (value: unknown) => {
    if (!value || typeof value !== 'object') return false
    const item = value as Track
    return typeof item.id === 'string' && Boolean(item.id) && typeof item.title === 'string' && typeof item.artist === 'string' && (!item.likedAt || date(item.likedAt))
  }
  const tombstone = (value: Tombstone) => value && typeof value.id === 'string' && Boolean(value.id) && date(value.deletedAt)
  if (parsed?.app !== 'biliMusic' || parsed.type !== 'sync' || parsed.version !== 1
    || !Array.isArray(parsed.playlists) || !Array.isArray(parsed.favorites) || !Array.isArray(parsed.playlistTombstones) || !Array.isArray(parsed.favoriteTombstones)
    || !parsed.playlists.every((item: Playlist) => item && typeof item.id === 'string' && typeof item.name === 'string' && date(item.updatedAt) && Array.isArray(item.tracks) && item.tracks.every(track))
    || !parsed.favorites.every(track) || !parsed.playlistTombstones.every(tombstone) || !parsed.favoriteTombstones.every(tombstone)) return fail()
  if (parsed.lyricPreferences !== undefined && !validateLyricPreferences(parsed.lyricPreferences)) return fail()
  return parsed as SyncPayload
}

function buildPayload(
  playlists: Playlist[],
  playlistTombstones: Tombstone[],
  favorites: Track[],
  favoriteTombstones: Tombstone[],
): SyncPayload {
  return {
    app: 'biliMusic',
    type: 'sync',
    version: 1,
    deviceId: getDeviceId(),
    syncedAt: new Date().toISOString(),
    playlists: playlists.map(playlist => ({ ...playlist, tracks: playlist.tracks.map(track => portableTrack(track, getCloudEntries())) })),
    playlistTombstones,
    favorites: favorites.map(track => portableTrack(track, getCloudEntries())),
    favoriteTombstones,
    lyricPreferences: exportLyricPreferences(),
  }
}

let syncing = false
let applying = false

async function exclusive(task: (api: CloudApi) => Promise<SyncResult>): Promise<SyncResult> {
  const api = window.electronAPI?.cloudSync
  if (!api) return { ok: false, message: '请更新桌面客户端以使用云同步' }
  if (syncing) return { ok: false, message: '同步进行中，请等待完成' }
  syncing = true
  window.dispatchEvent(new CustomEvent(SYNC_STATE_EVENT))
  try { return await task(api) }
  catch (error) { return { ok: false, message: error instanceof Error ? error.message : String(error) } }
  finally { syncing = false; window.dispatchEvent(new CustomEvent(SYNC_STATE_EVENT)) }
}

function applyData(playlists: Playlist[], playlistTombstones: Tombstone[], favorites: Track[], favoriteTombstones: Tombstone[], preferences?: LyricPreferences) {
  applying = true
  try {
    const current = [...getDownloadedTracks(), ...loadPlaylists().flatMap(playlist => playlist.tracks), ...loadFavoriteTracks()]
    const hydrate = (track: Track) => hydrateTrack(portableTrack(track, getCloudEntries()), current)
    savePlaylists(playlists.map(playlist => ({ ...playlist, tracks: playlist.tracks.map(hydrate) })))
    savePlaylistTombstones(playlistTombstones)
    saveFavoriteTracks(favorites.map(hydrate))
    saveFavoriteTombstones(favoriteTombstones)
    if (preferences) applyLyricPreferences(preferences)
  } finally { applying = false }
}

// 双向同步：拉远端 → 与本地合并 → 写本地 → 推回远端（ETag 乐观并发，412 冲突重拉重并）
export async function runSync(options: { uploadAudio?: boolean } = {}): Promise<SyncResult> {
  return exclusive(async api => {
    const connection = await api.getConfig()
    const preflight = await api.get(SYNC_FILE)
    if (!preflight.ok) return { ok: false, message: preflight.message || '拉取远端失败' }
    parsePayload(preflight.content)
    if (preflight.configId !== connection.configId) throw new Error('云同步配置已改变，请重新同步')
    const audio = options.uploadAudio === false ? (await refreshCloudLibrary(api), { failed: 0, message: '' }) : await syncAudioLibrary(api)
    if ((await api.getConfig()).configId !== connection.configId) throw new Error('云同步配置已改变，请重新同步')
    for (let attempt = 0; attempt < 3; attempt++) {
      const remoteRes = await api.get(SYNC_FILE)
      if (remoteRes.configId !== connection.configId) throw new Error('云同步配置已改变，请重新同步')
      if (!remoteRes.ok) return { ok: false, message: remoteRes.message || '拉取远端失败' }
      if (remoteRes.status !== 404 && !remoteRes.etag) return { ok: false, message: '服务端未提供 ETag，无法安全合并；请检查云服务配置' }
      const remote = parsePayload(remoteRes.content)

      const pl = mergeItems(
        loadPlaylists(),
        remote?.playlists ?? [],
        loadPlaylistTombstones(),
        remote?.playlistTombstones ?? [],
        (p) => p.id,
        (p) => p.updatedAt,
      )
      const fav = mergeItems(
        loadFavoriteTracks(),
        remote?.favorites ?? [],
        loadFavoriteTombstones(),
        remote?.favoriteTombstones ?? [],
        (t) => t.id,
        (t) => t.likedAt || EPOCH,
      )

      const payload = buildPayload(pl.items, pl.tombstones, fav.items, fav.tombstones)
      payload.lyricPreferences = mergeLyricPreferences(exportLyricPreferences(), remote?.lyricPreferences || {})
      const putRes = await api.put(SYNC_FILE, JSON.stringify(payload), {
        ...(remoteRes.status === 404 ? { createOnly: true } : { etag: remoteRes.etag! }),
        configId: remoteRes.configId,
      })
      if (putRes.ok) {
        const latestPl = mergeItems(loadPlaylists(), pl.items, loadPlaylistTombstones(), pl.tombstones, p => p.id, p => p.updatedAt)
        const latestFav = mergeItems(loadFavoriteTracks(), fav.items, loadFavoriteTombstones(), fav.tombstones, t => t.id, t => t.likedAt || EPOCH)
        applyData(latestPl.items, latestPl.tombstones, latestFav.items, latestFav.tombstones, payload.lyricPreferences)
        setLastSync(payload.syncedAt)
        return { ok: audio.failed === 0, message: audio.failed ? `歌单已同步，${audio.failed} 首原音频尚未上传：${audio.message}` : loadAppSettings().cloudSyncAudio ? '歌单、收藏及已下载原音频已同步；其他设备连接同一云端即可播放' : '歌单与收藏已同步（原音频同步未开启）' }
      }
      if (putRes.status !== 412) return { ok: false, message: putRes.message || '上传失败' }
      // 412：远端被他端并发改动 → 重新拉取再合并
    }
    return { ok: false, message: '远端持续变更，请稍后重试' }
  })
}

// 强制上传：本地覆盖远端（首台设备初始化 / 以本地为准）
export async function forceUpload(): Promise<SyncResult> {
  return exclusive(async api => {
    const connection = await api.getConfig()
    const audio = await syncAudioLibrary(api)
    if ((await api.getConfig()).configId !== connection.configId) throw new Error('云同步配置已改变，请重新同步')
    if (audio.failed) return { ok: false, message: `原音频尚未全部上传，未覆盖歌单：${audio.message}` }
    const current = await api.getConfig()
    const payload = buildPayload(
      loadPlaylists(),
      loadPlaylistTombstones(),
      loadFavoriteTracks(),
      loadFavoriteTombstones(),
    )
    const res = await api.put(SYNC_FILE, JSON.stringify(payload), { overwrite: true, configId: current.configId })
    if (!res.ok) return { ok: false, message: res.message || '上传失败' }
    setLastSync(payload.syncedAt)
    return { ok: true, message: '已上传到云端' }
  })
}

// 强制下载：远端覆盖本地（新设备 / 以云端为准）
export async function forceDownload(): Promise<SyncResult> {
  return exclusive(async api => {
    const connection = await api.getConfig()
    await refreshCloudLibrary(api)
    const res = await api.get(SYNC_FILE)
    if (!res.ok) return { ok: false, message: res.message || '拉取失败' }
    const remote = parsePayload(res.content)
    if (!remote) return { ok: false, message: '云端暂无同步数据' }
    if (connection.configId !== res.configId || (await api.getConfig()).configId !== res.configId) return { ok: false, message: '云同步配置已改变，请重新下载' }
    applyData(remote.playlists, remote.playlistTombstones, remote.favorites, remote.favoriteTombstones, remote.lyricPreferences)
    setLastSync(new Date().toISOString())
    return { ok: true, message: '已从云端覆盖本地' }
  })
}

export function isSyncing(): boolean {
  return syncing
}

export function isApplyingSync(): boolean { return applying }
