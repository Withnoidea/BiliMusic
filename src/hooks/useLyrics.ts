import { useState, useEffect, useCallback, useRef } from 'react'
import type { Track } from '@/types'
import {
  getLyricForTrack,
  searchLyricCandidates,
  chooseLyricCandidate,
  clearLyricCache,
  type LyricResult,
  type LyricCandidate,
} from '@/services/lyrics'

export type LyricStatus = 'idle' | 'loading' | 'ok' | 'unsynced' | 'instrumental' | 'empty' | 'error'

export function useLyrics(track: Track | null, enabled: boolean) {
  const [status, setStatus] = useState<LyricStatus>('idle')
  const [result, setResult] = useState<LyricResult | null>(null)
  const [error, setError] = useState('')
  const requestRef = useRef(0)

  const load = useCallback(async (currentTrack: Track) => {
    const request = ++requestRef.current
    setStatus('loading')
    setResult(null)
    setError('')
    try {
      const response = await getLyricForTrack(currentTrack)
      if (request !== requestRef.current) return
      if (!response || (!response.lines.length && !response.instrumental)) {
        setStatus('empty')
        return
      }
      setResult(response)
      setStatus(response.instrumental ? 'instrumental' : response.synced ? 'ok' : 'unsynced')
    } catch (loadError) {
      if (request !== requestRef.current) return
      setError(loadError instanceof Error ? loadError.message : '歌词暂时无法加载，请稍后重试')
      setStatus('error')
    }
  }, [])

  useEffect(() => {
    if (!enabled || !track) {
      requestRef.current++
      setStatus('idle')
      setResult(null)
      setError('')
      return
    }
    void load(track)
    return () => { requestRef.current++ }
  }, [enabled, track, load])

  const search = useCallback((query: string): Promise<LyricCandidate[]> => searchLyricCandidates(query), [])

  const choose = useCallback(async (record: LyricCandidate) => {
    if (!track) return false
    const request = ++requestRef.current
    setStatus('loading')
    setError('')
    try {
      const response = await chooseLyricCandidate(track.id, record)
      if (request !== requestRef.current) return false
      setResult(response)
      setStatus(!response ? 'empty' : response.instrumental ? 'instrumental' : response.synced ? 'ok' : 'unsynced')
      return Boolean(response)
    } catch (loadError) {
      if (request !== requestRef.current) return false
      setResult(null)
      setError(loadError instanceof Error ? loadError.message : '歌词暂时无法加载，请稍后重试')
      setStatus('error')
      return false
    }
  }, [track])

  const retry = useCallback(() => {
    if (!track) return
    clearLyricCache(track.id)
    void load(track)
  }, [track, load])

  return { status, result, error, search, choose, retry }
}
