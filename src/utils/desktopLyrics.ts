import type { LyricLine } from '@/services/lyrics'

export interface DesktopLyricDisplay {
  line: string
  nextLine: string
  progress: number
}

export function activeLyricIndex(lines: LyricLine[], time: number): number {
  let lo = 0
  let hi = lines.length - 1
  let res = -1
  while (lo <= hi) {
    const mid = (lo + hi) >> 1
    if (lines[mid].time <= time) {
      res = mid
      lo = mid + 1
    } else {
      hi = mid - 1
    }
  }
  return res
}

/**
 * 桌面歌词当前行 / 副行（优先译文，否则下一句）与卡拉 OK 进度。
 * 进度用于 QQ 音乐风格逐字渐变：0 = 刚开始，1 = 该行结束。
 */
export function buildDesktopLyricDisplay(lines: LyricLine[], time: number, lineMode: 'single' | 'double' = 'double'): DesktopLyricDisplay {
  if (!lines.length) return { line: '', nextLine: '', progress: 0 }
  const index = activeLyricIndex(lines, time)
  if (index < 0) return { line: '', nextLine: '', progress: 0 }
  const current = lines[index]
  const next = lines[index + 1]
  const secondary = current.translation || next?.text || ''
  const span = next ? next.time - current.time : 0
  const progress = next && span > 0 ? Math.min(1, Math.max(0, (time - current.time) / span)) : 1
  return {
    line: current.text,
    nextLine: lineMode === 'single' ? '' : secondary,
    progress,
  }
}
