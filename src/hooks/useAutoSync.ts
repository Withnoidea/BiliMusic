import { useEffect } from 'react'
import { isApplyingSync, isSyncing, runSync, SYNC_STATE_EVENT, WEBDAV_CONFIGURED_EVENT } from '@/utils/sync'
import { FAVORITES_CHANGED_EVENT, PLAYLISTS_CHANGED_EVENT, SETTINGS_CHANGED_EVENT } from '@/utils/storage'
import { clearCloudLibrary, watchCloudTransfers } from '@/services/cloudSync'
import { LYRIC_LIBRARY_EVENT } from '@/utils/lyricLibrary'

const DEBOUNCE = 5000
const PERIODIC = 15 * 60 * 1000

export function useAutoSync(): void {
  useEffect(() => {
    const api = window.electronAPI?.cloudSync
    if (!api) return
    let disposed = false
    let configured = false
    let dirty = false
    let audioDirty = false
    let timer: ReturnType<typeof setTimeout> | undefined
    const sync = async () => {
      if (disposed || !configured || !navigator.onLine) return
      if (isSyncing()) { dirty = true; return }
      dirty = false
      if ((await api.getTransfer().catch(() => ({ running: true }))).running) { dirty = true; schedule(); return }
      const result = await runSync()
      if (!result.ok) { dirty = true; localStorage.setItem('bilimusic_cloud_sync_pending', 'true'); clearTimeout(timer); timer = setTimeout(() => void sync(), 60000) }
      else { audioDirty = false; localStorage.removeItem('bilimusic_cloud_sync_pending') }
    }
    const schedule = () => { clearTimeout(timer); timer = setTimeout(() => void sync(), DEBOUNCE) }
    const onChange = () => {
      if (!configured || isApplyingSync()) return
      dirty = true
      if (!isSyncing()) schedule()
    }
    const onDownload = () => {
      if (!configured) return
      audioDirty = true
      dirty = true
      localStorage.setItem('bilimusic_cloud_sync_pending', 'true')
      schedule()
    }
    const onState = () => { if (dirty && !isSyncing()) schedule() }
    const onConfigured = () => {
      clearCloudLibrary()
      void api.getConfig().then(value => {
        if (disposed) return
        configured = value.configured
        clearTimeout(timer)
        if (configured) { audioDirty = true; schedule() }
      }).catch(() => {})
    }
    const unsubscribe = api.onProgress(state => { if (!state.running && audioDirty) schedule() })
    const unwatch = watchCloudTransfers()
    onConfigured()
    const periodic = setInterval(() => { if (configured) void sync() }, PERIODIC)
    window.addEventListener(PLAYLISTS_CHANGED_EVENT, onChange)
    window.addEventListener(FAVORITES_CHANGED_EVENT, onChange)
    window.addEventListener(SYNC_STATE_EVENT, onState)
    window.addEventListener(WEBDAV_CONFIGURED_EVENT, onConfigured)
    window.addEventListener('bilimusic_downloads_changed', onDownload)
    window.addEventListener(SETTINGS_CHANGED_EVENT, onDownload)
    window.addEventListener(LYRIC_LIBRARY_EVENT, onChange)
    window.addEventListener('online', onDownload)
    return () => {
      disposed = true
      clearTimeout(timer); clearInterval(periodic); unsubscribe(); unwatch()
      window.removeEventListener(PLAYLISTS_CHANGED_EVENT, onChange)
      window.removeEventListener(FAVORITES_CHANGED_EVENT, onChange)
      window.removeEventListener(SYNC_STATE_EVENT, onState)
      window.removeEventListener(WEBDAV_CONFIGURED_EVENT, onConfigured)
      window.removeEventListener('bilimusic_downloads_changed', onDownload)
      window.removeEventListener(SETTINGS_CHANGED_EVENT, onDownload)
      window.removeEventListener(LYRIC_LIBRARY_EVENT, onChange)
      window.removeEventListener('online', onDownload)
    }
  }, [])
}
