import { useEffect, useRef, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { usePlayer, usePlayerProgress } from '@/contexts/PlayerContext'
import { useAppSettings } from '@/hooks/useAppSettings'
import { useLyrics } from '@/hooks/useLyrics'
import type { DesktopLyricCommand, DesktopLyricsStyle } from '@/types/electron.d'
import { useLyricOffset } from '@/utils/lyricPreferences'
import { activeLyricIndex, buildDesktopLyricDisplay } from '@/utils/desktopLyrics'

export interface DesktopLyricsSettings {
  enabled: boolean
  locked: boolean
  style: DesktopLyricsStyle
}

export const DEFAULT_DESKTOP_LYRICS: DesktopLyricsSettings = {
  enabled: false,
  locked: true,
  style: {
    fontSize: 30,
    bold: true,
    color: '#ff375f',
    outline: true,
    outlineWidth: 2,
    outlineColor: 'rgba(0,0,0,.85)',
    showBg: false,
    bgColor: 'rgba(0,0,0,.35)',
    bgRadius: 12,
    shadow: true,
    lineMode: 'double',
    alignment: 'center',
    opacity: 100,
  },
}

const STORAGE_KEY = 'bilimusic_desktop_lyrics'

export function loadDesktopLyricsSettings(): DesktopLyricsSettings {
  try {
    const raw = localStorage.getItem(STORAGE_KEY)
    if (!raw) return DEFAULT_DESKTOP_LYRICS
    const parsed = JSON.parse(raw)
    return {
      enabled: Boolean(parsed.enabled),
      locked: parsed.locked !== false,
      style: { ...DEFAULT_DESKTOP_LYRICS.style, ...(parsed.style || {}) },
    }
  } catch {
    return DEFAULT_DESKTOP_LYRICS
  }
}

export function saveDesktopLyricsSettings(s: DesktopLyricsSettings) {
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(s))
    window.dispatchEvent(new CustomEvent('DESKTOP_LYRICS_CHANGED_EVENT'))
  } catch {
    // ignore quota errors
  }
}

/**
 * 桌面歌词桥：把当前曲目/进度/歌词推送到主进程的桌面歌词窗口。
 * 挂载在 App 顶层，始终活跃（enabled 时）。
 */
export function useDesktopLyricsBridge() {
  const player = usePlayer()
  const navigate = useNavigate()
  const { progress } = usePlayerProgress()
  const { settings } = useAppSettings()
  const track = player.currentTrack
  const offset = useLyricOffset(track?.id || '')
  const [dl, setDl] = useState(loadDesktopLyricsSettings)
  useEffect(() => {
    const sync = () => setDl(loadDesktopLyricsSettings())
    window.addEventListener('DESKTOP_LYRICS_CHANGED_EVENT', sync)
    window.addEventListener('storage', sync)
    return () => {
      window.removeEventListener('DESKTOP_LYRICS_CHANGED_EVENT', sync)
      window.removeEventListener('storage', sync)
    }
  }, [])
  const lyrics = useLyrics(track, dl.enabled && settings.showLyrics !== false)
  const lastSentRef = useRef('')

  useEffect(() => {
    const api = window.electronAPI?.desktopLyrics
    if (!api?.onCommand) return
    return api.onCommand((command: DesktopLyricCommand) => {
      if (command === 'toggle-play') player.togglePlay()
      else if (command === 'prev') player.prev()
      else if (command === 'next') player.next()
      else if (command === 'toggle-lock') {
        const current = loadDesktopLyricsSettings()
        saveDesktopLyricsSettings({ ...current, locked: !current.locked })
      } else if (command === 'close-lyrics') {
        const current = loadDesktopLyricsSettings()
        saveDesktopLyricsSettings({ ...current, enabled: false })
      } else if (command === 'open-settings') {
        navigate('/settings?section=lyrics', { state: { fromDesktopLyrics: Date.now() } })
      }
    })
  }, [player.togglePlay, player.prev, player.next, navigate])

  useEffect(() => {
    const api = window.electronAPI?.desktopLyrics
    if (!api) return
    if (!dl.enabled || !settings.showLyrics) {
      api.setState({ visible: false })
      lastSentRef.current = ''
      return
    }

    const result = lyrics.result
    let line = ''
    let nextLine = ''
    let lineProgress = 1
    if (result?.instrumental) {
      line = '此歌曲为没有填词的纯音乐，请您欣赏'
      if (dl.style.lineMode !== 'single') nextLine = ''
      lineProgress = 1
    } else if (result?.synced && result.lines.length) {
      const idx = activeLyricIndex(result.lines, progress + offset)
      const display = buildDesktopLyricDisplay(result.lines, progress + offset, dl.style.lineMode || 'double')
      line = display.line
      nextLine = display.nextLine
      lineProgress = idx < 0 ? 0 : display.progress
    } else if (result && !result.synced) {
      // 无同步歌词：显示首行文本
      line = result.lines[0]?.text || ''
      if (dl.style.lineMode !== 'single') nextLine = result.lines[1]?.text || ''
    }
    if (!line && track && player.isPlaying) line = `${track.title} · ${track.artist || ''}`

    // 节流：内容+样式+进度都没变就不推送
    const sig = JSON.stringify([line, nextLine, Math.round(lineProgress * 1000), dl.style, dl.locked, player.isPlaying, Boolean(track)])
    if (sig === lastSentRef.current) return
    lastSentRef.current = sig

    api.setState({
      visible: Boolean(track) || !dl.locked,
      line,
      nextLine,
      progress: lineProgress,
      isPlaying: player.isPlaying,
      hasTrack: Boolean(track),
      locked: dl.locked,
      style: dl.style,
    })
  }, [dl.enabled, dl.locked, dl.style, lyrics.result, progress, offset, player.isPlaying, track, settings.showLyrics])
}
