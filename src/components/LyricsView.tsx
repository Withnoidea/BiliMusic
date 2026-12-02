import { useCallback, useEffect, useLayoutEffect, useRef, useState, type CSSProperties } from 'react'
import { useReducedMotion } from 'framer-motion'
import { useAppSettings } from '@/hooks/useAppSettings'
import type { LyricLine } from '@/services/lyrics'

interface LyricsViewProps {
  lines: LyricLine[]
  currentTime: number
  synced: boolean
  onSeek: (time: number) => void
}

function activeIndexFor(lines: LyricLine[], time: number) {
  let low = 0
  let high = lines.length - 1
  let result = -1
  while (low <= high) {
    const middle = (low + high) >> 1
    if (lines[middle].time <= time) { result = middle; low = middle + 1 }
    else high = middle - 1
  }
  return result
}

export default function LyricsView({ lines, currentTime, synced, onSeek }: LyricsViewProps) {
  const { settings } = useAppSettings()
  const reducedMotion = useReducedMotion()
  const viewport = useRef<HTMLDivElement>(null)
  const lineRefs = useRef<(HTMLButtonElement | null)[]>([])
  const manual = useRef(false)
  const resumeTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  const [browsing, setBrowsing] = useState(false)
  const active = synced ? activeIndexFor(lines, currentTime) : -1
  const position = Math.max(active, 0)
  const scrollToCurrent = useCallback(() => {
    const container = viewport.current
    const line = lineRefs.current[position]
    if (!container || !line || !synced) return
    container.scrollTo({ top: Math.max(0, line.offsetTop + line.offsetHeight / 2 - container.clientHeight / 2), behavior: reducedMotion ? 'instant' : 'smooth' })
  }, [position, synced, reducedMotion])
  const resume = useCallback(() => {
    clearTimeout(resumeTimer.current)
    manual.current = false
    setBrowsing(false)
    scrollToCurrent()
  }, [scrollToCurrent])
  useLayoutEffect(() => { if (!manual.current) scrollToCurrent() }, [scrollToCurrent, lines, settings.lyricFontSize, settings.lyricAlignment, settings.lyricTranslation])
  useEffect(() => {
    const resize = new ResizeObserver(() => { if (!manual.current) scrollToCurrent() })
    if (viewport.current) resize.observe(viewport.current)
    return () => resize.disconnect()
  }, [scrollToCurrent])
  useEffect(() => () => clearTimeout(resumeTimer.current), [])
  const browse = () => {
    manual.current = true
    setBrowsing(true)
    clearTimeout(resumeTimer.current)
    resumeTimer.current = setTimeout(resume, 4000)
  }
  return <div className='lyrics-reader' style={{ '--lyric-font-size': settings.lyricFontSize + 'px', textAlign: settings.lyricAlignment } as CSSProperties}>
    <div ref={viewport} tabIndex={0} role='region' aria-label='歌曲歌词，可滚动浏览' className={`lyrics-scroll ${browsing ? 'is-scrolling' : ''}`} onWheel={browse} onTouchMove={browse} onKeyDown={event => { if (['ArrowDown', 'ArrowUp', 'PageDown', 'PageUp', 'Home', 'End'].includes(event.key)) browse() }}>
      <div className={`lyrics-reader__lines ${synced ? '' : 'is-unsynced'}`}>
        {lines.map((line, index) => {
          const distance = Math.abs(index - position)
          const body = <><span>{line.text}</span>{settings.lyricTranslation && line.translation && <small>{line.translation}</small>}</>
          return synced ? <button type='button' key={line.time + ':' + index} ref={element => { lineRefs.current[index] = element }} className={`lyrics-reader__line ${index === active ? 'is-active' : ''} ${distance <= 1 ? 'is-near' : ''}`} aria-current={index === active ? 'true' : undefined} aria-label={`跳转到 ${Math.floor(line.time / 60)}分${Math.floor(line.time % 60)}秒：${line.text}`} style={{ filter: settings.lyricBlur && distance > 1 ? 'blur(.7px)' : undefined }} onClick={() => { onSeek(line.time); resume() }}>{body}</button>
            : <p className='lyrics-reader__line' key={index}>{body}</p>
        })}
      </div>
    </div>
    {browsing && synced && <button className='lyrics-reader__resume' type='button' onClick={resume}>回到当前歌词</button>}
  </div>
}
