import { net } from 'electron'
import { Readable } from 'node:stream'
import { logPlaybackDiagnostic } from './playbackDiagnostics'
import { validateAudioUrl } from './security'

type AudioRequest = {
  stage: 'stream' | 'download'
  signal: AbortSignal
  method?: string
  range?: string | null
}

export class AudioSourceError extends Error {
  constructor(readonly reason: string, readonly status?: number) {
    super(reason === 'truncated' ? '文件未完整下载，请重试' : '音频源请求失败 (' + (status || reason) + ')')
  }
}

export function audioSources(value: string | string[]): string[] {
  const candidates = Array.isArray(value) ? value : [value]
  if (candidates.length > 8) throw new Error('音频源地址过多')
  const urls = new Set<string>()
  for (const candidate of candidates) {
    if (typeof candidate !== 'string') continue
    try { urls.add(validateAudioUrl(candidate)) } catch { /* Other CDNs may still be valid. */ }
  }
  if (!urls.size) throw new Error('不允许的音频源地址')
  return [...urls]
}

const responseHeaders = ['accept-ranges', 'content-length', 'content-range', 'content-type', 'etag', 'last-modified']

// A 206 Content-Length describes the returned segment, not the complete file.
function completeDownload(headers: Record<string, string>): boolean {
  const match = /^bytes 0-(\d+)\/(\d+)$/i.exec(headers['content-range'] || '')
  if (!match) return false
  const size = Number(match[2])
  if (!Number.isSafeInteger(size) || Number(match[1]) + 1 !== size) return false
  if (headers['content-length'] && Number(headers['content-length']) !== size) return false
  headers['content-length'] = String(size)
  return true
}

// Electron net.fetch rejects manual redirects before returning a Response. Use the
// redirect event instead and start a fresh, cookie-free request for each checked URL.
function requestOnce(url: string, options: AudioRequest, timeoutMs: number): Promise<Response | string> {
  const { signal, method = 'GET', range } = options
  return new Promise((resolve, reject) => {
    let request: Electron.ClientRequest
    try {
      request = net.request({
        url, method, redirect: 'manual', credentials: 'omit', useSessionCookies: false,
        headers: { Accept: 'audio/*,*/*;q=0.8', Referer: 'https://www.bilibili.com', ...(range ? { Range: range } : {}) },
      })
    } catch { return reject(new AudioSourceError('network')) }
    let stream: Readable | undefined
    let closed = false
    const timer = setTimeout(() => fail(new AudioSourceError('timeout')), timeoutMs)
    function close() {
      closed = true
      clearTimeout(timer)
      signal.removeEventListener('abort', abort)
    }
    function fail(error: Error) {
      if (closed) return
      close()
      reject(error)
      stream?.destroy(error)
      request.abort()
    }
    function abort() { fail(new Error('音频请求已取消')) }
    const networkFailure = () => fail(new AudioSourceError('network'))
    signal.addEventListener('abort', abort, { once: true })
    // Electron 36 can close the writable request immediately after finish, before
    // Chromium delivers a redirect or response. Only the response owns the body.
    request.on('error', networkFailure)
    request.once('redirect', (status, _method, location) => {
      if (closed) return
      close()
      try {
        if (!location) throw new Error('缺少重定向地址')
        resolve(validateAudioUrl(new URL(location, url).href))
      } catch { reject(new AudioSourceError('redirect-blocked', status)) }
      request.abort()
    })
    request.once('response', incoming => {
      if (closed) return
      const status = incoming.statusCode
      const headers: Record<string, string> = {}
      for (const name of responseHeaders) {
        const value = incoming.headers[name]
        if (value) headers[name] = String(value)
      }
      // Electron's IncomingMessage is a Node readable, but its declarations only
      // expose the event methods. Preserve stream backpressure for long tracks.
      const body = incoming as Electron.IncomingMessage & Readable
      stream = body
      body.on('error', networkFailure)
      incoming.once('aborted', networkFailure)
      if (status !== 200 && status !== 206) return fail(new AudioSourceError('http', status))
      const length = Number(headers['content-length'])
      if (/text\/|json/i.test(headers['content-type'] || '') || ('content-length' in headers && (!Number.isSafeInteger(length) || length <= 0))) {
        return fail(new AudioSourceError('invalid-content', status))
      }
      if (options.stage === 'download' && (status === 206 || headers['content-range']) && !completeDownload(headers)) {
        return fail(new AudioSourceError('truncated', status))
      }
      if (method === 'HEAD') {
        try { resolve(new Response(null, { status, headers })) }
        catch { return fail(new AudioSourceError('invalid-content', status)) }
        close()
        body.resume()
        return
      }
      let started = false
      body.once('close', () => {
        if (closed) return
        if (!started) return networkFailure()
        close()
        if (!body.readableEnded) request.abort()
      })
      // A CDN may send headers but no data. Wait for the first byte while there
      // is still time to switch hosts before the player's metadata timeout.
      body.once('readable', () => {
        if (closed) return
        if (!body.readableLength) return fail(new AudioSourceError('invalid-content', status))
        clearTimeout(timer)
        try {
          // Measure buffered bytes, not chunks, when the media element pauses.
          const readable = Readable.toWeb(body, { strategy: { highWaterMark: 256 * 1024, size: chunk => chunk.byteLength } })
          resolve(new Response(readable as ReadableStream<Uint8Array>, { status, headers }))
          started = true
        } catch { fail(new AudioSourceError('invalid-content', status)) }
      })
    })
    if (signal.aborted) abort()
    else {
      try { request.end() } catch { networkFailure() }
    }
  })
}

async function openSource(url: string, options: AudioRequest, timeoutMs: number) {
  const deadline = Date.now() + timeoutMs
  for (let hop = 0; hop < 5; hop++) {
    const result = await requestOnce(url, options, Math.max(1, deadline - Date.now()))
    if (typeof result !== 'string') return result
    url = result
  }
  throw new AudioSourceError('redirect-limit')
}

export async function withAudioSource<T>(sources: string[], options: AudioRequest, consume: (response: Response) => Promise<T>): Promise<T> {
  const candidates = [...sources]
  const timeoutMs = options.stage === 'stream' ? Math.floor(16000 / candidates.length) : 15000
  for (const [index, url] of candidates.entries()) {
    if (options.signal.aborted) throw new Error('音频请求已取消')
    try {
      const response = await openSource(url, options, timeoutMs)
      const result = await consume(response)
      // Seeks using the same token should start on the working CDN.
      if (index) sources.splice(0, sources.length, url, ...sources.filter(item => item !== url))
      return result
    } catch (error) {
      if (options.signal.aborted) throw new Error('音频请求已取消')
      if (!(error instanceof AudioSourceError)) throw error
      void logPlaybackDiagnostic({ stage: options.stage, reason: error.reason, status: error.status, attempt: index + 1 })
      if (index === candidates.length - 1) throw error
    }
  }
  throw new Error('音频源不可用')
}
