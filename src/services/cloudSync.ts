import { useSyncExternalStore } from 'react'
import { getDownloadedTracks, saveDownloadedTracks } from './downloadManager'
import { loadAppSettings, loadFavoriteTracks, loadPlaylists } from '@/utils/storage'
import { cloudEntryFor, cloudTrack } from '@/utils/cloudTracks'
import type { Track } from '@/types'
import type { CloudApi, CloudAudioEntry, CloudTransferState, CloudUploadItem } from '@/types/cloud'

export const CLOUD_LIBRARY_EVENT = 'bilimusic:cloud-library'
const listeners = new Set<() => void>()
let entries: CloudAudioEntry[] = []
let transfer: CloudTransferState = { running: false, completed: 0, total: 0, current: '', bytes: 0, totalBytes: 0, failed: 0, message: '' }
const subscribe = (listener: () => void) => { listeners.add(listener); return () => { listeners.delete(listener) } }
const notify = () => { listeners.forEach(listener => listener()); window.dispatchEvent(new CustomEvent(CLOUD_LIBRARY_EVENT)) }
export const getCloudEntries = () => entries
export const useCloudLibrary = () => useSyncExternalStore(subscribe, getCloudEntries)
export const useCloudTransfer = () => useSyncExternalStore(subscribe, () => transfer)
export function watchCloudTransfers() {
  const api = window.electronAPI?.cloudSync
  if (!api) return () => {}
  void api.getTransfer().then(value => { transfer = value; notify() }).catch(() => {})
  return api.onProgress(value => { transfer = value; notify() })
}
export function clearCloudLibrary() { entries = []; notify() }

export async function refreshCloudLibrary(api = window.electronAPI?.cloudSync) {
  if (!api) throw new Error('请更新桌面客户端后使用云同步')
  const info = await api.getConfig()
  const result = info.configured ? await api.list() : []
  if ((await api.getConfig()).configId !== info.configId) throw new Error('云端连接已改变，请重新读取')
  entries = result
  notify()
  return entries
}

/** Upload original files before publishing the portable playlist references. */
export async function syncAudioLibrary(api: CloudApi) {
  let failed = 0
  let detail = ''
  if (loadAppSettings().cloudSyncAudio) {
    const downloaded = downloadedUploadItems()
    const referenced = [...loadPlaylists().flatMap(playlist => playlist.tracks), ...loadFavoriteTracks()]
    const localIds = new Set(referenced.filter(track => track.isLocal).map(track => track.id))
    const local = localIds.size ? (await localUploadItems(loadAppSettings().localNameSource)).filter(item => localIds.has(item.id)) : []
    const items = [...new Map([...downloaded, ...local].map(item => [item.source + ':' + item.id, item])).values()]
    if (items.length) {
      const state = await api.upload(items)
      failed = state.failed + Math.max(0, state.total - state.completed - state.failed)
      detail = state.message
    }
  }
  await refreshCloudLibrary(api)
  const saved = getDownloadedTracks()
  const next = saved.map(track => {
    const entry = cloudEntryFor({ id: track.id }, entries)
    return entry ? { ...track, cloudId: entry.id, cloudFilename: entry.filename, cloudSize: entry.size } : track
  })
  if (JSON.stringify(saved) !== JSON.stringify(next)) saveDownloadedTracks(next)
  return { failed, message: detail }
}

export async function restoreCloudTrack(entry: CloudAudioEntry, original?: Track) {
  const api = window.electronAPI?.cloudSync
  if (!api) throw new Error('云同步不可用')
  const saved = await api.restore(entry.id, loadAppSettings().downloadDir || undefined)
  const track = { ...(original || cloudTrack(entry)), cloudId: entry.id, cloudFilename: entry.filename, cloudSize: entry.size,
    localAudioUrl: undefined, filePath: saved.filePath, fileSize: saved.size, localFilename: saved.filename, downloadedAt: Date.now() }
  saveDownloadedTracks([track, ...getDownloadedTracks().filter(item => item.id !== track.id && item.cloudId !== entry.id)])
  return track
}

export function downloadedUploadItems(): CloudUploadItem[] {
  return getDownloadedTracks().map(track => ({
    source: 'download', id: track.id, filename: track.localFilename,
    directory: track.filePath?.replace(/[/\\][^/\\]+$/, ''),
    title: track.title, artist: track.artist, album: track.album, duration: track.duration, metadataUpdatedAt: track.displayUpdatedAt,
  }))
}

export async function localUploadItems(nameSource: 'smart' | 'filename' | 'tags'): Promise<CloudUploadItem[]> {
  const library = await window.electronAPI?.localMusic?.list(nameSource)
  return (library?.tracks || []).map(track => ({ source: 'library', id: track.id, title: track.title, artist: track.artist, album: track.album, duration: track.duration, metadataUpdatedAt: track.displayUpdatedAt }))
}
