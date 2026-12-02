import type { Track } from '@/types'
import type { LyricResult } from '@/services/lyrics'

export const LYRIC_LIBRARY_EVENT = 'bilimusic:lyric-library'
const KEY = 'bilimusic_lyric_choices_v1'
export interface LyricPreference { updatedAt: string; offset: number; result?: LyricResult | null }
export type LyricPreferences = Record<string, LyricPreference>
const safeKey = (key: string) => key.length > 0 && key.length <= 160 && !['__proto__', 'constructor', 'prototype'].includes(key)
const read = (key: string) => { try { const value = JSON.parse(localStorage.getItem(key) || '{}'); return value && typeof value === 'object' && !Array.isArray(value) ? value : {} } catch { return {} } }

export function validateLyricPreferences(value: unknown): value is LyricPreferences {
  if (!value || typeof value !== 'object' || Array.isArray(value) || Object.keys(value).length > 600) return false
  return Object.entries(value).every(([key, entry]) => {
    if (!safeKey(key) || !entry || typeof entry.updatedAt !== 'string' || !Number.isFinite(Date.parse(entry.updatedAt)) || !Number.isFinite(entry.offset) || Math.abs(entry.offset) > 30) return false
    const result = entry.result
    return result == null || (typeof result === 'object' && typeof result.synced === 'boolean' && typeof result.instrumental === 'boolean' && typeof result.trackName === 'string' && typeof result.artistName === 'string' && typeof result.sourceId === 'string'
      && Array.isArray(result.lines) && result.lines.length <= 2000 && result.lines.every((line: { time: unknown; text: unknown; translation?: unknown }) => typeof line.time === 'number' && Number.isFinite(line.time) && line.time >= 0 && typeof line.text === 'string' && line.text.length <= 2000 && (line.translation === undefined || typeof line.translation === 'string')) && JSON.stringify(result).length <= 65536)
  })
}

export function mergeLyricPreferences(local: LyricPreferences, remote: LyricPreferences): LyricPreferences {
  const records = new Map(Object.entries(local))
  for (const [id, entry] of Object.entries(remote)) if (!records.has(id) || entry.updatedAt > records.get(id)!.updatedAt) records.set(id, entry)
  const selected: Array<[string, LyricPreference]> = []
  let length = 0
  for (const item of [...records].sort((a, b) => b[1].updatedAt.localeCompare(a[1].updatedAt)).slice(0, 600)) {
    length += JSON.stringify(item).length
    if (length <= 512000) selected.push(item)
  }
  return Object.fromEntries(selected)
}

export function exportLyricPreferences(): LyricPreferences {
  const saved = read(KEY)
  const choices: LyricPreferences = validateLyricPreferences(saved) ? saved : {}
  const offsets = read('bilimusic_lyric_offsets')
  const cache = read('bilimusic_lyrics_v3')
  for (const id of new Set([...Object.keys(offsets), ...Object.keys(cache)])) {
    if (!safeKey(id) || choices[id]) continue
    const timestamp = Number(cache[id]?.ts)
    const entry = { updatedAt: new Date(Number.isFinite(timestamp) && Math.abs(timestamp) < 8.64e15 ? timestamp : 0).toISOString(), offset: typeof offsets[id] === 'number' && Number.isFinite(offsets[id]) ? Math.min(30, Math.max(-30, offsets[id])) : 0,
      ...(cache[id]?.status === 'ok' && cache[id].manual ? { result: cache[id].result } : {}) }
    if (validateLyricPreferences({ [id]: entry })) choices[id] = entry
  }
  return mergeLyricPreferences(choices, {})
}

export function getLyricPreference(track: Pick<Track, 'id' | 'cloudId'>): LyricPreference | undefined {
  const saved = read(KEY)
  const candidates = [saved[track.id], track.cloudId ? saved[track.cloudId] : null].filter((item): item is LyricPreference => validateLyricPreferences({ [track.id]: item }))
  return candidates.sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))[0]
}

export function applyLyricPreferences(value: LyricPreferences) {
  const merged = mergeLyricPreferences(exportLyricPreferences(), value)
  if (JSON.stringify(read(KEY)) === JSON.stringify(merged)) return
  localStorage.setItem(KEY, JSON.stringify(merged))
  const offsets = read('bilimusic_lyric_offsets')
  Object.entries(merged).forEach(([id, entry]) => { offsets[id] = entry.offset })
  localStorage.setItem('bilimusic_lyric_offsets', JSON.stringify(offsets))
  window.dispatchEvent(new CustomEvent(LYRIC_LIBRARY_EVENT))
  window.dispatchEvent(new CustomEvent('bilimusic:lyric-preferences'))
}

export function saveLyricPreference(track: Pick<Track, 'id' | 'cloudId'>, patch: Partial<Pick<LyricPreference, 'offset' | 'result'>>) {
  const entry: LyricPreference = { offset: 0, ...getLyricPreference(track), ...patch, updatedAt: new Date().toISOString() }
  const value = { [track.id]: entry, ...(track.cloudId ? { [track.cloudId]: entry } : {}) }
  if (!validateLyricPreferences(value)) throw new Error('歌词内容过长或格式不受支持')
  applyLyricPreferences(value)
}
