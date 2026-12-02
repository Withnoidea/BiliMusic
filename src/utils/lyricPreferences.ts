import { useEffect, useState } from 'react'
import { getLyricPreference, saveLyricPreference } from './lyricLibrary'

export const LYRIC_PREFERENCES_EVENT = 'bilimusic:lyric-preferences'
const KEY = 'bilimusic_lyric_offsets'

export function getLyricOffset(id: string, cloudId?: string): number {
  const preference = getLyricPreference({ id, cloudId })
  if (preference) return preference.offset
  try {
    const value = JSON.parse(localStorage.getItem(KEY) || '{}')[id]
    return typeof value === 'number' && Number.isFinite(value) ? Math.min(30, Math.max(-30, value)) : 0
  } catch { return 0 }
}

export function setLyricOffset(id: string, seconds: number, cloudId?: string) {
  let offsets: Record<string, number> = {}
  try { offsets = JSON.parse(localStorage.getItem(KEY) || '{}') } catch { /* reset damaged preferences */ }
  if (!offsets || typeof offsets !== 'object' || Array.isArray(offsets)) offsets = {}
  offsets[id] = Math.min(30, Math.max(-30, Math.round(seconds * 2) / 2))
  try { localStorage.setItem(KEY, JSON.stringify(offsets)) } catch { /* quota must not interrupt playback */ }
  window.dispatchEvent(new CustomEvent(LYRIC_PREFERENCES_EVENT))
  saveLyricPreference({ id, cloudId }, { offset: offsets[id] })
}

export function useLyricOffset(id: string, cloudId?: string) {
  const [offset, setOffset] = useState(() => getLyricOffset(id, cloudId))
  useEffect(() => {
    const update = () => setOffset(getLyricOffset(id, cloudId))
    update()
    window.addEventListener(LYRIC_PREFERENCES_EVENT, update)
    return () => window.removeEventListener(LYRIC_PREFERENCES_EVENT, update)
  }, [id, cloudId])
  return offset
}
