import { useCallback, useEffect, useState, useSyncExternalStore } from 'react'
import type { Track } from '@/types'
import type { ArtworkResult } from '@/types/musicCatalog'

interface ArtworkState { result: ArtworkResult | null; pending: boolean; retryAt: number }
const EMPTY: ArtworkState = { result: null, pending: false, retryAt: 0 }
const states = new Map<string, ArtworkState>()
const listeners = new Set<() => void>()
const subscribe = (listener: () => void) => { listeners.add(listener); return () => { listeners.delete(listener) } }
const emit = () => { for (const listener of listeners) listener() }

function resolve(track: Track, key: string) {
  const current = states.get(key)
  if (current?.pending || current?.result || (current && Date.now() < current.retryAt) || !window.electronAPI?.musicCatalog?.artwork) return
  states.set(key, { ...EMPTY, pending: true }); emit()
  void window.electronAPI.musicCatalog.artwork({ title: track.title, artist: track.artist, album: track.album, duration: track.duration || 0 })
    .then(result => { states.set(key, { result, pending: false, retryAt: Date.now() + 60 * 1000 }) })
    .catch(() => { states.set(key, { ...EMPTY, retryAt: Date.now() + 60 * 1000 }) })
    .finally(() => { if (states.size > 400) for (const [id, value] of states) { if (!value.pending && id !== key) { states.delete(id); break } }; emit() })
}

export function useTrackArtwork(track: Track | null, enabled = true) {
  const key = JSON.stringify([track?.title, track?.artist, track?.album, Math.round(track?.duration || 0)])
  const [failedUrl, setFailedUrl] = useState('')
  const snapshot = useCallback(() => states.get(key) || EMPTY, [key])
  const state = useSyncExternalStore(subscribe, snapshot, snapshot)
  const embedded = track?.coverUrl && track.coverUrl !== failedUrl ? track.coverUrl : ''
  useEffect(() => {
    if (!enabled || !track?.isLocal || embedded) return
    resolve(track, key)
    const retry = () => { const value = states.get(key); if (!value?.result) { states.delete(key); resolve(track, key) } }
    window.addEventListener('online', retry)
    return () => window.removeEventListener('online', retry)
  }, [enabled, key, track, embedded])
  const url = embedded || (state.result?.dataUrl !== failedUrl ? state.result?.dataUrl : '') || ''
  return { url, pending: state.pending, source: embedded ? '' : state.result?.source === 'qq' ? 'QQ音乐' : state.result?.source === 'netease' ? '网易云音乐' : '', onError: () => setFailedUrl(url) }
}
