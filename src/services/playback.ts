import type { TrackSource } from './bilibiliApi'

interface PlaybackSource {
  audioUrl: string | string[]
  audioQualityLabel?: string
  duration: number
  coverUrl: string
}

// Keep mirrors of one representation together. A bitrate change requires a new
// media element source, never a byte range spliced into the previous stream.
export function createPlaybackPlan(resolve: () => Promise<TrackSource>, supportsMirrors: boolean) {
  const choices: PlaybackSource[] = []
  const attempted = new Set<string>()
  let resolutions = 0
  return {
    hasNext: () => choices.length > 0 || resolutions < 2,
    async next(): Promise<PlaybackSource> {
      if (!choices.length && resolutions < 2) {
        resolutions++
        const source = await resolve()
        const primary = { audioUrls: source.audioUrls || [source.audioUrl], audioQualityLabel: source.audioQualityLabel }
        for (const group of [primary, ...source.audioAlternatives || []]) {
          const urls = [...new Set(group.audioUrls)].filter(url => url && !attempted.has(url))
          if (!urls.length) continue
          urls.forEach(url => attempted.add(url))
          const { duration, coverUrl } = source
          const options = supportsMirrors ? [urls] : urls
          for (const audioUrl of options) choices.push({ audioUrl, duration, coverUrl, audioQualityLabel: group.audioQualityLabel })
        }
      }
      const next = choices.shift()
      if (!next) throw new Error('没有可用的备用音源')
      return next
    },
  }
}

export type PlaybackStage = 'resolve' | 'metadata' | 'start' | 'playback'

export function playbackDiagnostic(stage: PlaybackStage, error: unknown, mediaCode?: number) {
  const { name, message, code } = error instanceof Error ? error as Error & { code?: number } : { name: '', message: '', code: undefined }
  const httpStatus = message.match(/B站请求失败 \((\d{3})\)/)?.[1]
  if (name === 'NotAllowedError') return { stage, reason: 'not-allowed' }
  if (name === 'TimeoutError' || /timeout|timed out|超时/i.test(message)) return { stage, reason: 'timeout' }
  if (httpStatus) return { stage, reason: 'http', status: Number(httpStatus) }
  if (name === 'AbortError') return { stage, reason: 'aborted' }
  if (stage === 'resolve') {
    if (typeof code === 'number') return { stage, reason: 'api', status: code }
    return { stage, reason: /network|net::|fetch/i.test(message) ? 'network' : 'unavailable' }
  }
  const reason = ['unknown', 'aborted', 'network', 'decode', 'unsupported'][mediaCode || 0] || 'unknown'
  return { stage, reason }
}

const BOOKMARKS_KEY = 'bilimusic_audio_bookmarks'
type Bookmark = { position: number; updatedAt: number }
function bookmarks(): Record<string, Bookmark> {
  try { return JSON.parse(localStorage.getItem(BOOKMARKS_KEY) || '{}') } catch { return {} }
}
export function savedPosition(id: string): number { return Math.max(0, Number(bookmarks()[id]?.position) || 0) }
export function rememberPosition(id: string, position: number, duration: number) {
  if (!Number.isFinite(duration) || duration <= 15 * 60 || !Number.isFinite(position)) return
  const data = bookmarks()
  if (position >= duration - 10 || position < 3) delete data[id]
  else data[id] = { position, updatedAt: Date.now() }
  const recent = Object.entries(data).sort((a, b) => b[1].updatedAt - a[1].updatedAt).slice(0, 200)
  try { localStorage.setItem(BOOKMARKS_KEY, JSON.stringify(Object.fromEntries(recent))) } catch { /* storage full */ }
}
const fades = new WeakMap<HTMLAudioElement, () => void>()
export function fadeVolume(audio: HTMLAudioElement, target: number, milliseconds = 150): Promise<void> {
  fades.get(audio)?.()
  return new Promise(resolve => {
    const start = audio.volume, started = performance.now()
    let timer: ReturnType<typeof setTimeout>
    const finish = () => { clearTimeout(timer); fades.delete(audio); resolve() }
    fades.set(audio, finish)
    const tick = () => {
      const fraction = Math.min(1, (performance.now() - started) / milliseconds)
      const curve = fraction * fraction * (3 - 2 * fraction)
      audio.volume = Math.max(0, Math.min(1, start + (target - start) * curve))
      if (fraction < 1) timer = setTimeout(tick, 10)
      else finish()
    }
    tick()
  })
}
export function waitForMetadata(audio: HTMLAudioElement, signal: AbortSignal): Promise<void> {
  return new Promise((resolve, reject) => {
    const clean = () => { clearTimeout(timer); audio.removeEventListener('loadedmetadata', ready); audio.removeEventListener('error', failed); signal.removeEventListener('abort', aborted) }
    const ready = () => { clean(); resolve() }
    const failed = () => { clean(); reject(new Error('音频加载失败')) }
    const aborted = () => { clean(); reject(new DOMException('Cancelled', 'AbortError')) }
    const timer = setTimeout(() => { clean(); reject(new Error('音频加载超时')) }, 20000)
    audio.addEventListener('loadedmetadata', ready)
    audio.addEventListener('error', failed)
    signal.addEventListener('abort', aborted, { once: true })
    if (signal.aborted) aborted()
    else if (audio.readyState >= 1) ready()
  })
}

// play() can remain pending after metadata arrives if the CDN stalls before the first frame.
// Bound that phase as well, so the source lifecycle can refresh rather than spin forever.
export function startPlayback(audio: HTMLAudioElement, signal: AbortSignal, timeoutMs = 12000): Promise<void> {
  return new Promise((resolve, reject) => {
    const clean = () => { clearTimeout(timer); signal.removeEventListener('abort', aborted) }
    const failed = (error: unknown) => { clean(); reject(error) }
    const aborted = () => failed(new DOMException('Cancelled', 'AbortError'))
    const timer = setTimeout(() => failed(new Error('音频连接超时')), timeoutMs)
    signal.addEventListener('abort', aborted, { once: true })
    if (signal.aborted) { aborted(); return }
    try { audio.play().then(() => { clean(); resolve() }, failed) } catch (error) { failed(error) }
  })
}
