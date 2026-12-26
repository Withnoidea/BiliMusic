import { shuffledFrom, reconcileShuffle, trackEndAction } from '@/utils/playQueue'
import { createContext, useContext, useState, useCallback, useMemo, useRef, useEffect, type ReactNode } from 'react'
import type { Track, RepeatMode } from '@/types'
import { extractAudio, getMusicFeed } from '@/services/api'
import { getLocalAudio } from '@/services/downloadManager'
import { createPlaybackPlan, fadeVolume, playbackDiagnostic, waitForMetadata, startPlayback, rememberPosition, savedPosition, type PlaybackStage } from '@/services/playback'
import { addRecentTrack, toggleFavoriteTrack, loadFavoriteTracks } from '@/utils/storage'
import { useAppSettings } from '@/hooks/useAppSettings'
import { reconcileLocalMetadata } from '@/utils/localMetadata'

interface PlayerState {
  currentTrack: Track | null
  isPlaying: boolean
  volume: number
  isMuted: boolean
  repeatMode: RepeatMode
  isShuffled: boolean
  queue: Track[]
  loadingAudio: boolean
  playbackSource: 'local' | 'online' | 'cloud' | null
}

interface PlayerActions {
  play: (track: Track) => void
  pause: () => void
  togglePlay: () => void
  next: () => void
  prev: () => void
  setVolume: (v: number) => void
  setIsMuted: (m: boolean) => void
  setRepeatMode: (m: RepeatMode) => void
  setIsShuffled: (s: boolean) => void
  addToQueue: (track: Track) => void
  addTracksToQueue: (tracks: Track[]) => void
  removeFromQueue: (trackId: string) => void
  removeMultipleFromQueue: (trackIds: string[]) => void
  moveInQueue: (fromIndex: number, toIndex: number) => void
  playNow: (track: Track) => void
  playFromList: (track: Track, list: Track[]) => void
  playNext: (track: Track) => void
  clearQueue: () => void
  toggleLike: (trackId: string) => void
  playAll: (tracks: Track[]) => void
  playFromQueue: (index: number) => void
  showToast: (msg: string) => void
}

interface PlayerProgress {
  progress: number
  duration: number
  setProgress: (p: number) => void
}

type PlayerContext = PlayerState & PlayerActions

interface PersistedPlayerState {
  currentTrack: Track | null
  queue: Track[]
  progress: number
  duration: number
  volume: number
  isMuted: boolean
  repeatMode: RepeatMode
  isShuffled: boolean
  wasPlaying: boolean
  currentIndex: number
}

const PlayerContext = createContext<PlayerContext | null>(null)
const PlayerProgressContext = createContext<PlayerProgress | null>(null)
const PLAYER_STATE_KEY = 'bilimusic_player_state'

function loadPersistedPlayerState(): PersistedPlayerState {
  const fallbackVolume = localStorage.getItem('bilimusic_volume')
  const fallback: PersistedPlayerState = {
    currentTrack: null,
    queue: [],
    progress: 0,
    duration: 0,
    volume: fallbackVolume ? parseInt(fallbackVolume) : 80,
    isMuted: false,
    repeatMode: 'none',
    isShuffled: false,
    wasPlaying: false,
    currentIndex: -1,
  }

  try {
    const raw = localStorage.getItem(PLAYER_STATE_KEY)
    if (!raw) return fallback
    const parsed = JSON.parse(raw) as Partial<PersistedPlayerState>
    const queue = Array.isArray(parsed.queue) ? parsed.queue : []
    return {
      ...fallback,
      ...parsed,
      currentTrack: parsed.currentTrack || null,
      queue,
      progress: Math.max(0, Number(parsed.progress || 0)),
      duration: Math.max(0, Number(parsed.duration || 0)),
      volume: Math.min(100, Math.max(0, Number(parsed.volume ?? fallback.volume))),
      currentIndex: Number.isFinite(parsed.currentIndex) ? Number(parsed.currentIndex) : -1,
      repeatMode: parsed.repeatMode === 'one' || parsed.repeatMode === 'all' ? parsed.repeatMode : 'none',
    }
  } catch {
    return fallback
  }
}

function shouldIgnoreSpaceShortcut(target: EventTarget | null): boolean {
  if (!(target instanceof HTMLElement)) return false
  if (target.isContentEditable) return true
  const tagName = target.tagName.toLowerCase()
  if (['input', 'textarea', 'select', 'button'].includes(tagName)) return true
  const role = target.getAttribute('role')
  return Boolean(role && ['button', 'textbox', 'searchbox', 'slider', 'switch', 'combobox'].includes(role))
}

function getArtworkType(url: string): string | undefined {
  if (/\.webp($|\?)/i.test(url)) return 'image/webp'
  if (/\.png($|\?)/i.test(url)) return 'image/png'
  if (/\.(jpe?g)($|\?)/i.test(url)) return 'image/jpeg'
  return undefined
}

function setMediaSessionAction(action: MediaSessionAction, handler: MediaSessionActionHandler | null): void {
  try {
    navigator.mediaSession.setActionHandler(action, handler)
  } catch {
    // Some Chromium/Electron platform builds expose only part of the action set.
  }
}

function clearMediaSessionActions(actions: MediaSessionAction[]): void {
  actions.forEach(action => setMediaSessionAction(action, null))
}

export function PlayerProvider({ children }: { children: ReactNode }) {
  const { settings } = useAppSettings()
  const [initialState] = useState(loadPersistedPlayerState)
  const restoredRef = useRef(initialState)
  const [loadVersion, setLoadVersion] = useState(0)
  const [currentTrack, setCurrentTrack] = useState<Track | null>(() => restoredRef.current.currentTrack)
  const [isPlaying, setIsPlaying] = useState(() => Boolean(restoredRef.current.currentTrack && restoredRef.current.wasPlaying))
  const [progress, setProgress] = useState(() => restoredRef.current.progress)
  const [metadata, setMetadata] = useState<{ id: string; duration: number } | null>(null)
  const duration = metadata && metadata.id === currentTrack?.id ? metadata.duration : currentTrack?.duration || 0
  const [volume, setVolumeState] = useState(() => restoredRef.current.volume)
  const [isMuted, setIsMuted] = useState(() => restoredRef.current.isMuted)
  const [repeatMode, setRepeatMode] = useState<RepeatMode>(() => restoredRef.current.repeatMode)
  const [isShuffled, setIsShuffled] = useState(() => restoredRef.current.isShuffled)
  const [queue, setQueue] = useState<Track[]>(() => restoredRef.current.queue)
  const [loadingAudio, setLoadingAudio] = useState(false)
  const [toast, setToast] = useState<string | null>(null)

  const audioRef = useRef<HTMLAudioElement | null>(null)
  const shuffledQueueRef = useRef<Track[]>([])
  const currentIndexRef = useRef(restoredRef.current.currentIndex)
  const shouldAutoplayRef = useRef(Boolean(restoredRef.current.currentTrack && restoredRef.current.wasPlaying))
  const toastTimerRef = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  const progressRef = useRef(progress)
  const durationRef = useRef(duration)
  const targetVolumeRef = useRef(volume / 100)
  const seekVersionRef = useRef(0)
  const retryPlaybackRef = useRef<(() => void) | null>(null)
  const [playbackSource, setPlaybackSource] = useState<'local' | 'online' | 'cloud' | null>(null)
  const recommendationRequest = useRef(0)
  useEffect(() => { recommendationRequest.current++ }, [currentTrack?.id])

  useEffect(() => {
    let disposed = false
    const update = (event: Event) => {
      const tracks = (event as CustomEvent<Track[]>).detail
      if (!Array.isArray(tracks)) return
      const refresh = reconcileLocalMetadata(tracks)
      setCurrentTrack(current => {
        if (!current) return current
        const next = refresh(current)
        return JSON.stringify(current) === JSON.stringify(next) ? current : next
      })
      setQueue(current => {
        const next = current.map(refresh)
        return JSON.stringify(current) === JSON.stringify(next) ? current : next
      })
    }
    window.addEventListener('bilimusic:local-library-updated', update)
    void window.electronAPI?.localMusic?.list(settings.localNameSource).then(library => {
      if (!disposed) window.dispatchEvent(new CustomEvent('bilimusic:local-library-updated', { detail: library.tracks }))
    }).catch(() => {})
    return () => { disposed = true; window.removeEventListener('bilimusic:local-library-updated', update) }
  }, [settings.localNameSource])

  const showToast = useCallback((msg: string) => {
    setToast(msg)
    if (toastTimerRef.current) clearTimeout(toastTimerRef.current)
    toastTimerRef.current = setTimeout(() => setToast(null), 2000)
  }, [])

  // 初始化 audio 元素
  useEffect(() => {
    const audio = new Audio()
    audio.volume = volume / 100
    audioRef.current = audio

    const onEnded = () => { /* handled in playTrack */ }
    const onPlaying = () => setIsPlaying(true)
    const onPause = () => setIsPlaying(false)

    audio.addEventListener('ended', onEnded)
    audio.addEventListener('playing', onPlaying)
    audio.addEventListener('pause', onPause)

    return () => {
      audio.removeEventListener('ended', onEnded)
      audio.removeEventListener('playing', onPlaying)
      audio.removeEventListener('pause', onPause)
      audio.pause()
      audio.src = ''
    }
  }, [])

  // volume 同步到 audio
  useEffect(() => {
    if (audioRef.current) {
      targetVolumeRef.current = volume / 100
      void fadeVolume(audioRef.current, volume / 100)
      audioRef.current.muted = isMuted
    }
    localStorage.setItem('bilimusic_volume', String(volume))
  }, [volume, isMuted])

  useEffect(() => {
    progressRef.current = progress
  }, [progress])

  useEffect(() => {
    durationRef.current = duration
  }, [duration])

  const handleTrackEnd = useCallback(() => {
    const displayQueue = isShuffled ? shuffledQueueRef.current : queue
    const index = displayQueue.findIndex(track => track.id === currentTrack?.id)
    const action = trackEndAction(repeatMode, settings.autoPlay, displayQueue.length, index)
    if (action === 'stop') {
      if (settings.autoPlay && settings.recommendAfterQueue && repeatMode === 'none' && index === displayQueue.length - 1) {
        const request = ++recommendationRequest.current
        setLoadingAudio(true)
        void getMusicFeed({ mode: 'discover', seed: Date.now(), seenTrackIds: new Set(displayQueue.map(track => track.id)), limit: 12 }).then(videos => {
          if (request !== recommendationRequest.current) return
          const tracks: Track[] = videos.filter(video => !displayQueue.some(track => track.id === video.bvid)).map(video => ({ id: video.bvid, bvid: video.bvid, aid: video.aid, cid: video.cid, title: video.title, artist: video.ownerName, coverUrl: video.pic, duration: video.duration, album: video.album, videoUrl: `https://www.bilibili.com/video/${video.bvid}`, playCount: video.stat?.view || 0, isLiked: false }))
          if (!tracks.length) throw new Error('暂无新的推荐歌曲')
          setQueue(previous => [...previous, ...tracks])
          shouldAutoplayRef.current = true
          setCurrentTrack(tracks[0]); setProgress(0); setLoadVersion(value => value + 1)
          showToast('已为你续播推荐音乐')
        }).catch(() => { if (request === recommendationRequest.current) { setLoadingAudio(false); setIsPlaying(false); showToast('当前列表已播完，暂时无法获取推荐音乐') } })
        return
      }
      shouldAutoplayRef.current = false
      audioRef.current?.pause()
      setIsPlaying(false)
      return
    }
    if (action === 'replay') {
      const audio = audioRef.current
      if (!audio || !currentTrack) return
      audio.currentTime = 0
      progressRef.current = 0
      setProgress(0)
      shouldAutoplayRef.current = true
      audio.volume = 0
      audio.play().then(() => {
        if (shouldAutoplayRef.current) void fadeVolume(audio, targetVolumeRef.current)
      }).catch(() => retryPlaybackRef.current?.())
      return
    }
    // Loop the existing shuffled order: each track is visited once per cycle.
    currentIndexRef.current = action
    shouldAutoplayRef.current = true
    setLoadVersion(v => v + 1)
    setCurrentTrack(displayQueue[action])
    setProgress(0)
    setIsPlaying(true)
  }, [currentTrack, isShuffled, queue, repeatMode, settings.autoPlay, settings.recommendAfterQueue, showToast])

  // One source lifecycle owns retries, listeners and cancellation, preventing late requests from stealing playback.
  useEffect(() => {
    const audio = audioRef.current
    if (!currentTrack || !audio) return
    const track = currentTrack
    const controller = new AbortController()
    const api = window.electronAPI?.biliApi
    const fallback = track.aid && track.cid ? { aid: track.aid, cid: track.cid } : undefined
    const newPlan = () => createPlaybackPlan(
      () => extractAudio(track.bvid || track.id, fallback, settings.playQuality),
      Boolean(api?.supportsAudioMirrors && api.streamAudio),
    )
    let plan = newPlan()
    let busy = false, attempts = 0, ready = false
    let lastBookmark = 0
    let stalledTimer: ReturnType<typeof setTimeout> | undefined
    const firstRestore = restoredRef.current.currentTrack?.id === track.id
    const initialPosition = firstRestore ? restoredRef.current.progress : savedPosition(track.id)
    let retryPosition = initialPosition
    restoredRef.current.currentTrack = null
    const clearStall = () => { clearTimeout(stalledTimer); stalledTimer = undefined }
    const save = () => { if (ready) rememberPosition(track.id, audio.currentTime, audio.duration) }
    const onTime = () => {
      if (!ready) return
      setProgress(audio.currentTime)
      if (Date.now() - lastBookmark > 5000) { save(); lastBookmark = Date.now() }
      if (audio.readyState >= 3) clearStall()
    }
    const report = (event: { stage: string; reason: string; status?: number }) => {
      void api?.reportPlaybackError?.({ ...event, attempt: attempts }).catch(() => {})
    }
    async function load(position: number, forceOnline = false) {
      if (busy || controller.signal.aborted) return
      busy = true
      ready = false
      attempts++
      retryPosition = position
      let stage: PlaybackStage = 'resolve'
      clearStall()
      setLoadingAudio(true)
      setPlaybackSource(null)
      try {
        await fadeVolume(audio!, 0, audio!.paused ? 1 : 150)
        if (controller.signal.aborted) return
        audio!.pause()
        // A failed lookup must never leave the previous song playable via the retry button.
        audio!.removeAttribute('src')
        audio!.load()
        const local = !forceOnline ? await getLocalAudio(track) || (track.isLocal && /^local-[a-f0-9]{64}$/.test(track.id) ? await window.electronAPI?.localMusic?.audioUrl(track.id).catch(() => null) : null) : null
        const cloudUrl = !local && !forceOnline && track.cloudId ? await window.electronAPI?.cloudSync?.audioUrl(track.cloudId).catch(error => { if (track.isLocal) throw error; return null }) : null
        if (controller.signal.aborted) return
        if (track.isLocal && !local && !cloudUrl) throw new Error('本地音频文件已不可用；请连接保存该歌曲的云端')
        const source = local || cloudUrl ? { audioUrl: local || cloudUrl!, duration: track.duration, coverUrl: track.coverUrl, audioQualityLabel: cloudUrl ? '云端原音频' : track.audioFormat || '本地原音频' } : await plan.next()
        if (controller.signal.aborted) return
        const audioUrl = !local && !cloudUrl && api?.streamAudio
          ? await api.streamAudio(source.audioUrl)
          : Array.isArray(source.audioUrl) ? source.audioUrl[0] : source.audioUrl
        if (controller.signal.aborted) return
        stage = 'metadata'
        audio!.src = audioUrl
        audio!.load()
        await waitForMetadata(audio!, controller.signal)
        if (controller.signal.aborted) return
        const duration = Number.isFinite(audio!.duration) && audio!.duration > 0 ? audio!.duration : source.duration || track.duration
        audio!.currentTime = Math.max(0, Math.min(position, Math.max(0, duration - 0.5)))
        setProgress(audio!.currentTime)
        setMetadata({ id: track.id, duration })
        setPlaybackSource(local ? 'local' : cloudUrl ? 'cloud' : 'online')
        ready = true
        if (shouldAutoplayRef.current) {
          stage = 'start'
          await startPlayback(audio!, controller.signal)
          if (controller.signal.aborted) return
          await fadeVolume(audio!, targetVolumeRef.current)
        }
        if (!controller.signal.aborted) {
          setCurrentTrack(prev => prev?.id === track.id ? { ...prev, coverUrl: source.coverUrl || track.coverUrl, audioQualityLabel: source.audioQualityLabel } : prev)
          addRecentTrack({ ...track, coverUrl: source.coverUrl || track.coverUrl })
        }
      } catch (error) {
        if (controller.signal.aborted) return
        const diagnostic = playbackDiagnostic(stage, error, audio!.error?.code)
        if (stage === 'start' && !shouldAutoplayRef.current && diagnostic.reason === 'aborted') return
        report(diagnostic)
        if (!track.isLocal && plan.hasNext() && diagnostic.reason !== 'not-allowed') {
          busy = false
          await load(position, true)
          return
        }
        ready = false
        audio!.pause()
        audio!.removeAttribute('src')
        audio!.load()
        setPlaybackSource(null)
        setIsPlaying(false)
        showToast(track.isLocal ? '本地音乐无法读取，请检查文件是否存在及格式是否受支持' : navigator.onLine ? '暂时无法播放，点击播放可重新连接' : '当前离线，未找到完整的本地音轨')
      } finally {
        busy = false
        if (!controller.signal.aborted) setLoadingAudio(false)
      }
    }
    const recover = () => {
      if (busy || !ready || controller.signal.aborted) return
      save()
      report(audio.error ? playbackDiagnostic('playback', audio.error, audio.error.code) : { stage: 'playback', reason: 'stalled' })
      if (track.isLocal && !track.cloudId) {
        setLoadingAudio(false); setIsPlaying(false); audio.pause()
        showToast('本地音乐无法读取，请检查文件是否存在及格式是否受支持')
        return
      }
      if (track.isLocal ? attempts >= 3 : !plan.hasNext()) {
        retryPosition = audio.currentTime || progressRef.current
        ready = false
        audio.pause()
        audio.removeAttribute('src')
        audio.load()
        setPlaybackSource(null)
        setLoadingAudio(false)
        setIsPlaying(false)
        showToast('音频连接中断，点击播放重试')
        return
      }
      void load(audio.currentTime || progressRef.current, !track.isLocal)
    }
    const onStall = () => {
      if (!shouldAutoplayRef.current || busy || stalledTimer) return
      stalledTimer = setTimeout(recover, 12000)
    }
    retryPlaybackRef.current = () => {
      if (busy) return
      plan = newPlan()
      attempts = 0
      void load(ready ? audio.currentTime || progressRef.current : retryPosition)
    }
    audio.addEventListener('error', recover)
    audio.addEventListener('stalled', onStall)
    audio.addEventListener('waiting', onStall)
    audio.addEventListener('playing', clearStall)
    audio.addEventListener('timeupdate', onTime)
    audio.addEventListener('pause', save)
    audio.addEventListener('ended', save)
    window.addEventListener('beforeunload', save)
    void load(initialPosition)
    return () => {
      save(); controller.abort(); clearStall(); seekVersionRef.current++
      retryPlaybackRef.current = null
      audio.removeEventListener('error', recover)
      audio.removeEventListener('stalled', onStall)
      audio.removeEventListener('waiting', onStall)
      audio.removeEventListener('playing', clearStall)
      audio.removeEventListener('timeupdate', onTime)
      audio.removeEventListener('pause', save)
      audio.removeEventListener('ended', save)
      window.removeEventListener('beforeunload', save)
    }
  }, [currentTrack?.id, currentTrack?.bvid, loadVersion, settings.playQuality, currentTrack?.cloudId])

  // ended 事件
  useEffect(() => {
    if (!audioRef.current) return
    const handler = () => handleTrackEnd()
    audioRef.current.addEventListener('ended', handler)
    return () => audioRef.current?.removeEventListener('ended', handler)
  }, [handleTrackEnd])

  const play = useCallback((track: Track) => {
    setLoadVersion(v => v + 1)
    shouldAutoplayRef.current = true
    setCurrentTrack(track)
    setProgress(0)
    const displayQueue = isShuffled ? shuffledQueueRef.current : queue
    const idx = displayQueue.findIndex(t => t.id === track.id)
    currentIndexRef.current = idx >= 0 ? idx : 0
  }, [isShuffled, queue])

  const pause = useCallback(() => {
    recommendationRequest.current++
    setLoadingAudio(false)
    shouldAutoplayRef.current = false
    audioRef.current?.pause()
    setIsPlaying(false)
  }, [])

  const togglePlay = useCallback(() => {
    recommendationRequest.current++
    if (!currentTrack) return
    if (isPlaying) {
      shouldAutoplayRef.current = false
      audioRef.current?.pause()
      setIsPlaying(false)
    } else {
      shouldAutoplayRef.current = true
      const audio = audioRef.current
      if (!audio?.src || audio.error) { retryPlaybackRef.current?.(); return }
      audio.volume = 0
      audio.play().then(() => { if (shouldAutoplayRef.current) void fadeVolume(audio, targetVolumeRef.current) }).catch(() => retryPlaybackRef.current?.())
    }
  }, [currentTrack, isPlaying])

  const next = useCallback(() => {
    const displayQueue = isShuffled ? shuffledQueueRef.current : queue
    if (displayQueue.length === 0) return
    setLoadVersion(v => v + 1)
    const nextIdx = currentIndexRef.current + 1 >= displayQueue.length
      ? 0 : currentIndexRef.current + 1
    currentIndexRef.current = nextIdx
    shouldAutoplayRef.current = true
    setCurrentTrack(displayQueue[nextIdx])
    setProgress(0)
    setIsPlaying(true)
  }, [isShuffled, queue])

  const prev = useCallback(() => {
    const displayQueue = isShuffled ? shuffledQueueRef.current : queue
    if (displayQueue.length === 0) return
    setLoadVersion(v => v + 1)
    const prevIdx = currentIndexRef.current - 1 < 0
      ? displayQueue.length - 1 : currentIndexRef.current - 1
    currentIndexRef.current = prevIdx
    shouldAutoplayRef.current = true
    setCurrentTrack(displayQueue[prevIdx])
    setProgress(0)
    setIsPlaying(true)
  }, [isShuffled, queue])

  const handleSetProgress = useCallback((p: number) => {
    const audio = audioRef.current
    if (!audio || !Number.isFinite(p) || audio.readyState < 1) return
    const position = Math.max(0, Math.min(p, durationRef.current || p))
    const version = ++seekVersionRef.current
    setProgress(position)
    void (async () => {
      if (!audio.paused) await fadeVolume(audio, 0)
      if (version !== seekVersionRef.current) return
      audio.currentTime = position
      await fadeVolume(audio, targetVolumeRef.current)
    })()
  }, [])

  const handleSetVolume = useCallback((v: number) => {
    setVolumeState(Math.max(0, Math.min(100, v)))
  }, [])

  const addToQueue = useCallback((track: Track) => {
    const exists = queue.some(t => t.id === track.id)
    setQueue(prev => {
      if (prev.some(t => t.id === track.id)) return prev
      const newQueue = [...prev, track]
      if (!currentTrack) {
        shouldAutoplayRef.current = true
        setCurrentTrack(track)
        currentIndexRef.current = 0
      }
      return newQueue
    })
    showToast(exists ? '已在播放列表中' : '已加入播放列表')
  }, [queue, currentTrack, showToast])

  const addTracksToQueue = useCallback((tracks: Track[]) => {
    setQueue(prev => {
      const existingIds = new Set(prev.map(t => t.id))
      const newTracks = tracks.filter(t => !existingIds.has(t.id))
      const newQueue = [...prev, ...newTracks]
      if (!currentTrack && newQueue.length > 0) {
        shouldAutoplayRef.current = true
        setCurrentTrack(newQueue[0])
        currentIndexRef.current = 0
      }
      return newQueue
    })
  }, [currentTrack])

  // 队列变更后把 currentIndexRef 重新对齐到当前曲目（避免 next/prev 错位）
  const resyncIndex = useCallback((nextQueue: Track[]) => {
    const curId = currentTrack?.id
    if (curId) currentIndexRef.current = nextQueue.findIndex(t => t.id === curId)
  }, [currentTrack])

  const removeFromQueue = useCallback((trackId: string) => {
    setQueue(prev => {
      const next = prev.filter(t => t.id !== trackId)
      resyncIndex(next)
      return next
    })
  }, [resyncIndex])

  const removeMultipleFromQueue = useCallback((trackIds: string[]) => {
    const idSet = new Set(trackIds)
    setQueue(prev => {
      const next = prev.filter(t => !idSet.has(t.id))
      resyncIndex(next)
      return next
    })
  }, [resyncIndex])

  // 调整顺序：把 fromIndex 的曲目移动到 toIndex
  const moveInQueue = useCallback((fromIndex: number, toIndex: number) => {
    setQueue(prev => {
      if (
        fromIndex === toIndex ||
        fromIndex < 0 || fromIndex >= prev.length ||
        toIndex < 0 || toIndex >= prev.length
      ) return prev
      const next = [...prev]
      const [moved] = next.splice(fromIndex, 1)
      next.splice(toIndex, 0, moved)
      resyncIndex(next)
      return next
    })
  }, [resyncIndex])

  // 立即播放：把曲目置于队列首位并播放（点击歌曲的默认行为）
  const playNow = useCallback((track: Track) => {
    setLoadVersion(v => v + 1)
    shouldAutoplayRef.current = true
    setQueue(prev => [track, ...prev.filter(t => t.id !== track.id)])
    setCurrentTrack(track)
    setProgress(0)
    currentIndexRef.current = 0
    setIsPlaying(true)
  }, [])

  // 下一首播放：把曲目插入到当前曲目之后（不在队列则新增；无播放则等同立即播放）
  const playNext = useCallback((track: Track) => {
    if (!currentTrack) { playNow(track); return }
    setQueue(prev => {
      const without = prev.filter(t => t.id !== track.id)
      const curIdx = without.findIndex(t => t.id === currentTrack.id)
      const insertAt = curIdx >= 0 ? curIdx + 1 : without.length
      const next = [...without.slice(0, insertAt), track, ...without.slice(insertAt)]
      resyncIndex(next)
      return next
    })
    showToast('已设为下一首播放')
  }, [currentTrack, resyncIndex, showToast, playNow])

  const clearQueue = useCallback(() => {
    shouldAutoplayRef.current = false
    setQueue([])
    setCurrentTrack(null)
    setMetadata(null)
    setProgress(0)
    setLoadingAudio(false)
    setPlaybackSource(null)
    setIsPlaying(false)
    if (audioRef.current) {
      audioRef.current.pause()
      audioRef.current.src = ''
    }
  }, [])

  const toggleLike = useCallback((trackId: string) => {
    const track = queue.find(t => t.id === trackId) || currentTrack
    if (track) {
      toggleFavoriteTrack(track)
    }
    setCurrentTrack(prev => prev && prev.id === trackId ? { ...prev, isLiked: !prev.isLiked } : prev)
    setQueue(prev => prev.map(t => t.id === trackId ? { ...t, isLiked: !t.isLiked } : t))
  }, [queue, currentTrack])

  const playFromList = useCallback((track: Track, tracks: Track[]) => {
    if (!tracks.some(item => item.id === track.id)) return
    const favIds = new Set(loadFavoriteTracks().map(item => item.id))
    const unique = [...new Map(tracks.map(item => [item.id, item])).values()]
    const synced = unique.map(item => ({ ...item, isLiked: favIds.has(item.id) }))
    const selected = synced.find(item => item.id === track.id)!
    shuffledQueueRef.current = isShuffled ? shuffledFrom(synced, selected.id) : []
    currentIndexRef.current = isShuffled ? 0 : synced.findIndex(item => item.id === selected.id)
    setQueue(synced)
    shouldAutoplayRef.current = true
    setLoadVersion(v => v + 1)
    setCurrentTrack(selected)
    setProgress(0)
    setIsPlaying(true)
  }, [isShuffled])

  const playAll = useCallback((tracks: Track[]) => {
    if (tracks.length) playFromList(tracks[0], tracks)
  }, [playFromList])

  const playFromQueue = useCallback((index: number) => {
    const displayQueue = isShuffled ? shuffledQueueRef.current : queue
    if (index < 0 || index >= queue.length) return
    const selected = queue[index]
    currentIndexRef.current = displayQueue.findIndex(track => track.id === selected.id)
    shouldAutoplayRef.current = true
    setLoadVersion(v => v + 1)
    setCurrentTrack(selected)
    setProgress(0)
    setIsPlaying(true)
  }, [isShuffled, queue])

  // 更新 shuffledQueueRef
  useEffect(() => {
    shuffledQueueRef.current = isShuffled ? reconcileShuffle(shuffledQueueRef.current, queue, currentTrack?.id) : []
  }, [queue, isShuffled])

  useEffect(() => {
    if (!currentTrack) {
      currentIndexRef.current = -1
      return
    }
    const displayQueue = isShuffled ? shuffledQueueRef.current : queue
    const index = displayQueue.findIndex(track => track.id === currentTrack.id)
    currentIndexRef.current = index >= 0 ? index : 0
  }, [currentTrack?.id, isShuffled, queue])

  const persistedStateRef = useRef<PersistedPlayerState | null>(null)
  persistedStateRef.current = { currentTrack, queue, progress, duration, volume, isMuted, repeatMode, isShuffled, wasPlaying: isPlaying, currentIndex: currentIndexRef.current }
  const persistPlayer = useCallback(() => {
    try { localStorage.setItem(PLAYER_STATE_KEY, JSON.stringify(persistedStateRef.current)) } catch { /* storage full */ }
  }, [])
  useEffect(() => {
    persistPlayer()
  }, [currentTrack, queue, isPlaying, volume, isMuted, repeatMode, isShuffled, persistPlayer])
  useEffect(() => {
    const timer = setInterval(persistPlayer, 5000)
    window.addEventListener('beforeunload', persistPlayer)
    return () => { clearInterval(timer); window.removeEventListener('beforeunload', persistPlayer); persistPlayer() }
  }, [persistPlayer])

  useEffect(() => {
    const pushTrayState = () => window.electronAPI?.updateTrayPlayerState?.({
      hasTrack: Boolean(currentTrack),
      title: currentTrack?.title || '未在播放',
      artist: currentTrack?.artist || '搜索并播放音乐',
      coverUrl: currentTrack?.coverUrl || '',
      isPlaying,
      queueLength: queue.length,
      theme: document.documentElement.getAttribute('data-theme') === 'light' ? 'light' : 'dark',
    })
    pushTrayState()
    // 主题切换时重新推送，使托盘面板跟随浅色/深色
    const observer = new MutationObserver(pushTrayState)
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ['data-theme'] })
    return () => observer.disconnect()
  }, [currentTrack?.artist, currentTrack?.coverUrl, currentTrack?.id, currentTrack?.title, isPlaying, queue.length])

  useEffect(() => {
    return window.electronAPI?.onTrayPlayerCommand?.((command) => {
      if (command === 'toggle-play') togglePlay()
      if (command === 'next') next()
      if (command === 'prev') prev()
    })
  }, [next, prev, togglePlay])

  useEffect(() => {
    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.repeat || event.code !== 'Space' || shouldIgnoreSpaceShortcut(event.target)) return
      event.preventDefault()
      togglePlay()
    }
    window.addEventListener('keydown', handleKeyDown)
    return () => window.removeEventListener('keydown', handleKeyDown)
  }, [togglePlay])

  useEffect(() => {
    if (!('mediaSession' in navigator)) return

    setMediaSessionAction('play', () => {
      if (!isPlaying) togglePlay()
    })
    setMediaSessionAction('pause', () => {
      if (isPlaying) togglePlay()
    })
    setMediaSessionAction('stop', pause)
    setMediaSessionAction('nexttrack', next)
    setMediaSessionAction('previoustrack', prev)
    setMediaSessionAction('seekbackward', (details) => {
      const step = details.seekOffset || 10
      handleSetProgress(Math.max(0, progressRef.current - step))
    })
    setMediaSessionAction('seekforward', (details) => {
      const step = details.seekOffset || 10
      const nextProgress = durationRef.current > 0
        ? Math.min(durationRef.current, progressRef.current + step)
        : progressRef.current + step
      handleSetProgress(nextProgress)
    })
    setMediaSessionAction('seekto', (details) => {
      if (typeof details.seekTime === 'number') handleSetProgress(Math.max(0, details.seekTime))
    })

    return () => clearMediaSessionActions([
      'play',
      'pause',
      'stop',
      'nexttrack',
      'previoustrack',
      'seekbackward',
      'seekforward',
      'seekto',
    ])
  }, [handleSetProgress, isPlaying, next, pause, prev, togglePlay])

  useEffect(() => {
    if (!('mediaSession' in navigator) || typeof MediaMetadata === 'undefined') return

    if (!currentTrack) {
      navigator.mediaSession.metadata = null
      navigator.mediaSession.playbackState = 'none'
      return
    }

    const artwork = currentTrack.coverUrl
      ? [{ src: currentTrack.coverUrl, sizes: '512x512', type: getArtworkType(currentTrack.coverUrl) }]
      : undefined

    navigator.mediaSession.metadata = new MediaMetadata({
      title: currentTrack.title || '未命名歌曲',
      artist: currentTrack.artist || 'BiliMusic',
      album: 'BiliMusic',
      artwork,
    })
  }, [currentTrack?.artist, currentTrack?.coverUrl, currentTrack?.id, currentTrack?.title])

  useEffect(() => {
    if (!('mediaSession' in navigator)) return
    navigator.mediaSession.playbackState = currentTrack ? (isPlaying ? 'playing' : 'paused') : 'none'
  }, [currentTrack, isPlaying])

  useEffect(() => {
    if (!('mediaSession' in navigator) || !currentTrack || duration <= 0) return
    try {
      navigator.mediaSession.setPositionState({
        duration,
        playbackRate: 1,
        position: Math.min(Math.max(progress, 0), duration),
      })
    } catch {
      // Invalid transient durations/progress values should not affect playback.
    }
  }, [currentTrack, duration, progress])

  // 稳定的播放器值：进度（高频）不在其中，故进度跳动不会改变此引用，
  // usePlayer() 的消费者（列表行等）不会因每秒 4 次的进度更新而重渲染。
  const value = useMemo<PlayerContext>(() => ({
    currentTrack,
    isPlaying,
    volume,
    isMuted,
    repeatMode,
    isShuffled,
    queue,
    loadingAudio,
    playbackSource,
    play,
    pause,
    togglePlay,
    next,
    prev,
    setVolume: handleSetVolume,
    setIsMuted,
    setRepeatMode,
    setIsShuffled,
    addToQueue,
    addTracksToQueue,
    removeFromQueue,
    removeMultipleFromQueue,
    moveInQueue,
    playNow,
    playFromList,
    playNext,
    clearQueue,
    toggleLike,
    playAll,
    playFromQueue,
    showToast,
  }), [
    currentTrack, isPlaying, volume, isMuted, repeatMode, isShuffled, queue, loadingAudio, playbackSource,
    play, pause, togglePlay, next, prev, handleSetVolume, setIsMuted, setRepeatMode, setIsShuffled,
    addToQueue, addTracksToQueue, removeFromQueue, removeMultipleFromQueue, moveInQueue,
    playNow, playFromList, playNext, clearQueue, toggleLike, playAll, playFromQueue,
  ])

  // 进度高频更新（timeupdate ~4Hz）独立成 context，仅 PlayerBar/NowPlaying 订阅
  const progressValue = useMemo<PlayerProgress>(() => ({
    progress,
    duration,
    setProgress: handleSetProgress,
  }), [progress, duration, handleSetProgress])

  return (
    <PlayerContext.Provider value={value}>
      <PlayerProgressContext.Provider value={progressValue}>
      {children}
      {toast && (
        <div
          style={{
            position: 'fixed',
            left: '50%',
            bottom: 96,
            transform: 'translateX(-50%)',
            zIndex: 80,
            padding: '8px 18px',
            borderRadius: 'var(--radius-full)',
            background: 'var(--glass-bg-heavy)',
            backdropFilter: 'blur(20px)',
            WebkitBackdropFilter: 'blur(20px)',
            border: '1px solid var(--glass-border)',
            boxShadow: 'var(--shadow-lg)',
            color: 'var(--color-foreground)',
            fontSize: 13,
            fontFamily: 'var(--font-body)',
            pointerEvents: 'none',
            whiteSpace: 'nowrap',
          } as React.CSSProperties}
        >
          {toast}
        </div>
      )}
      </PlayerProgressContext.Provider>
    </PlayerContext.Provider>
  )
}

export function usePlayer(): PlayerContext {
  const ctx = useContext(PlayerContext)
  if (!ctx) throw new Error('usePlayer must be used within PlayerProvider')
  return ctx
}

export function usePlayerProgress(): PlayerProgress {
  const ctx = useContext(PlayerProgressContext)
  if (!ctx) throw new Error('usePlayerProgress must be used within PlayerProvider')
  return ctx
}
