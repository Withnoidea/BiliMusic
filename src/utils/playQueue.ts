import type { Track, RepeatMode } from '@/types'

export type PlayMode = 'sequence' | 'loop' | 'one' | 'shuffle'

export const PLAY_MODE_LABELS: Record<PlayMode, string> = {
  sequence: '顺序播放',
  loop: '列表循环',
  one: '单曲循环',
  shuffle: '随机播放',
}

const PLAY_MODE_CYCLE: PlayMode[] = ['sequence', 'loop', 'one', 'shuffle']

export function currentPlayMode(repeatMode: RepeatMode, isShuffled: boolean): PlayMode {
  if (isShuffled) return 'shuffle'
  if (repeatMode === 'one') return 'one'
  if (repeatMode === 'all') return 'loop'
  return 'sequence'
}

/** One button cycles through every playback mode without losing repeat support. */
export function nextPlayMode(repeatMode: RepeatMode, isShuffled: boolean): { repeatMode: RepeatMode; isShuffled: boolean } {
  const mode = currentPlayMode(repeatMode, isShuffled)
  const next = PLAY_MODE_CYCLE[(PLAY_MODE_CYCLE.indexOf(mode) + 1) % PLAY_MODE_CYCLE.length]
  if (next === 'shuffle') return { repeatMode: 'all', isShuffled: true }
  if (next === 'loop') return { repeatMode: 'all', isShuffled: false }
  if (next === 'one') return { repeatMode: 'one', isShuffled: false }
  return { repeatMode: 'none', isShuffled: false }
}

export function shuffleArray<T>(items: T[], random = Math.random): T[] {
  const result = [...items]
  for (let i = result.length - 1; i > 0; i--) {
    const j = Math.floor(random() * (i + 1))
    ;[result[i], result[j]] = [result[j], result[i]]
  }
  return result
}

/** Keep the selected song first so a complete shuffle cycle visits every song once. */
export function shuffledFrom(tracks: Track[], currentId?: string): Track[] {
  const current = tracks.find(track => track.id === currentId)
  const rest = shuffleArray(tracks.filter(track => track.id !== currentId))
  return current ? [current, ...rest] : rest
}

/** Metadata/like changes must not shuffle tracks already visited in this cycle. */
export function reconcileShuffle(previous: Track[], tracks: Track[], currentId?: string): Track[] {
  if (!previous.length) return shuffledFrom(tracks, currentId)
  const byId = new Map(tracks.map(track => [track.id, track]))
  const kept = previous.flatMap(track => byId.has(track.id) ? [byId.get(track.id)!] : [])
  const seen = new Set(kept.map(track => track.id))
  return [...kept, ...shuffleArray(tracks.filter(track => !seen.has(track.id)))]
}

/** Natural end differs from the user explicitly pressing Next. */
export function trackEndAction(mode: 'none' | 'all' | 'one', autoPlay: boolean, length: number, index: number): 'stop' | 'replay' | number {
  if (mode === 'one') return 'replay'
  if (!autoPlay || length === 0) return 'stop'
  const next = index + 1
  if (next < length) return Math.max(0, next)
  return mode === 'all' ? 0 : 'stop'
}
