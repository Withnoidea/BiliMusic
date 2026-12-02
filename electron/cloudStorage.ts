import { net } from 'electron'
import { createHash, createHmac, randomUUID } from 'node:crypto'
import fs from 'node:fs/promises'
import { createReadStream, createWriteStream } from 'node:fs'
import path from 'node:path'
import { Readable, Transform } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import { isWithin } from './security'
import { audioRange } from './audioRange'
import type { CloudConfigInput, CloudWriteCondition } from '../src/types/cloud'

export type CloudConfig = Readonly<CloudConfigInput>
const MAX_JSON_BYTES = 8 * 1024 * 1024
const sha256 = (value: string | Uint8Array) => createHash('sha256').update(value).digest('hex')
const encode = (value: string) => encodeURIComponent(value).replace(/[!'()*]/g, char => '%' + char.charCodeAt(0).toString(16).toUpperCase())

export function validateCloudKey(key: string) {
  if (typeof key !== 'string' || !/^(?:sync\.json|library\.json|audio\/[a-f0-9]{64}\.(?:mp3|m4a|flac|wav|aac|oga|ogg|opus)|\.connection-[a-f0-9-]+\.json)$/.test(key)) {
    throw new Error('无效的云端文件路径')
  }
  return key
}

export function validateCloudEndpoint(value: string) {
  const url = new URL(value)
  if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password || url.search || url.hash || value.length > 2048) {
    throw new Error('请输入不含账号、查询参数的 HTTP(S) 服务地址')
  }
  return url.href.replace(/\/+$/, '')
}

export function signS3(config: CloudConfig, url: URL, method: string, input: Record<string, string>, hash: string, now = new Date()) {
  const date = now.toISOString().replace(/[:-]|\.\d{3}/g, '')
  const day = date.slice(0, 8)
  const region = config.region || 'us-east-1'
  const scope = `${day}/${region}/s3/aws4_request`
  const headers: Record<string, string> = { ...input, 'x-amz-content-sha256': hash, 'x-amz-date': date }
  const canonicalHeaders = Object.fromEntries(Object.entries({ ...headers, host: url.host }).map(([key, value]) => [key.toLowerCase(), value.trim().replace(/\s+/g, ' ')]))
  const names = Object.keys(canonicalHeaders).sort()
  const canonical = [method, url.pathname, '', names.map(name => `${name}:${canonicalHeaders[name]}\n`).join(''), names.join(';'), hash].join('\n')
  const toSign = ['AWS4-HMAC-SHA256', date, scope, sha256(canonical)].join('\n')
  const hmac = (key: string | Buffer, value: string) => createHmac('sha256', key).update(value).digest()
  const signingKey = hmac(hmac(hmac(hmac('AWS4' + config.secretAccessKey, day), region), 's3'), 'aws4_request')
  headers.Authorization = `AWS4-HMAC-SHA256 Credential=${config.accessKeyId}/${scope}, SignedHeaders=${names.join(';')}, Signature=${createHmac('sha256', signingKey).update(toSign).digest('hex')}`
  return headers
}

function remoteUrl(config: CloudConfig, key: string) {
  const parts = config.provider === 's3' ? [config.bucket, 'bilimusic', ...key.split('/')] : ['bilimusic', ...key.split('/')]
  return new URL(config.endpoint.replace(/\/+$/, '') + '/' + parts.map(encode).join('/'))
}

// ClientRequest exposes bytes sent by Chromium, rather than bytes read from disk.
function uploadBlob(url: URL, headers: Record<string, string>, body: Blob, signal: AbortSignal, onProgress: (bytes: number) => void): Promise<Response> {
  return new Promise((resolve, reject) => {
    const request = net.request({ url: url.href, method: 'PUT', headers, redirect: 'error', credentials: 'omit' })
    request.chunkedEncoding = true
    const reader = body.stream().getReader()
    const progress = setInterval(() => { const value = request.getUploadProgress(); if (value.active && value.started) onProgress(Math.min(body.size, value.current)) }, 150)
    let settled = false
    const cleanup = () => { clearInterval(progress); signal.removeEventListener('abort', abort) }
    const fail = (error: unknown) => { if (settled) return; settled = true; cleanup(); void reader.cancel().catch(() => {}); request.abort(); reject(error) }
    const abort = () => fail(signal.reason || new Error('传输已取消'))
    request.on('error', fail)
    request.on('abort', () => fail(new Error('传输已取消')))
    request.on('response', response => {
      response.on('error', fail)
      // PUT responses are not used as content; drain them without buffering.
      response.on('data', () => {})
      response.on('end', () => {
        if (settled) return
        settled = true; cleanup()
        if (response.statusCode >= 200 && response.statusCode < 300) onProgress(body.size)
        resolve(new Response(null, { status: response.statusCode, headers: Object.fromEntries(Object.entries(response.headers).map(([key, value]) => [key, Array.isArray(value) ? value.join(', ') : value])) }))
      })
    })
    signal.addEventListener('abort', abort, { once: true })
    if (signal.aborted) { abort(); return }
    void (async () => {
      try {
        for (;;) {
          signal.throwIfAborted()
          const { done, value } = await reader.read()
          if (done) break
          await new Promise<void>(resolve => request.write(Buffer.from(value), undefined, resolve))
        }
        request.end()
      } catch (error) { fail(error) }
    })()
  })
}

async function request(config: CloudConfig, key: string, method: string, options: { body?: string | Blob; hash?: string; headers?: Record<string, string>; signal?: AbortSignal; onProgress?: (bytes: number) => void } = {}) {
  const url = remoteUrl(config, key)
  let headers = options.headers || {}
  if (config.provider === 's3') headers = signS3(config, url, method, headers, options.hash || sha256(typeof options.body === 'string' ? options.body : ''))
  else headers = { ...headers, Authorization: 'Basic ' + Buffer.from(`${config.username}:${config.password}`).toString('base64') }
  const timeout = AbortSignal.timeout(key.startsWith('audio/') || options.body instanceof Blob ? 15 * 60 * 1000 : 60000)
  const signal = options.signal ? AbortSignal.any([options.signal, timeout]) : timeout
  if (options.body instanceof Blob && options.onProgress && typeof net.request === 'function') return uploadBlob(url, headers, options.body, signal, options.onProgress)
  return net.fetch(url.href, {
    method, headers, body: options.body, redirect: 'error', credentials: 'omit', cache: 'no-store',
    signal,
  })
}

async function folderPath(config: CloudConfig, key: string, create = false) {
  const base = await fs.realpath(config.folder)
  const root = path.join(base, 'bilimusic')
  if (create) await fs.mkdir(root, { recursive: true })
  const realRoot = await fs.realpath(root)
  if (!isWithin(base, realRoot)) throw new Error('云同步目录不能链接到其他位置')
  const target = path.join(realRoot, ...key.split('/'))
  if (create) await fs.mkdir(path.dirname(target), { recursive: true })
  if (!isWithin(realRoot, await fs.realpath(path.dirname(target)))) throw new Error('文件超出云同步目录')
  const existing = await fs.lstat(target).catch(error => { if (error.code === 'ENOENT') return null; throw error })
  if (existing && (!existing.isFile() || existing.isSymbolicLink())) throw new Error('不能覆盖链接或非普通文件')
  return target
}

export async function readCloudObject(config: CloudConfig, key: string, signal?: AbortSignal, range?: string): Promise<Response> {
  validateCloudKey(key)
  if (config.provider !== 'folder') return request(config, key, 'GET', { signal, headers: range ? { Range: range } : undefined })
  try {
    signal?.throwIfAborted()
    const target = await folderPath(config, key)
    const stat = await fs.stat(target)
    if (!key.startsWith('audio/')) {
      if (stat.size > MAX_JSON_BYTES) throw new Error('云端同步文件过大，请检查文件内容')
      const content = await fs.readFile(target)
      return new Response(content, { headers: { etag: `"${sha256(content)}"` } })
    }
    const bounds = audioRange(range || null, stat.size)
    if (!bounds) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${stat.size}` } })
    return new Response(Readable.toWeb(createReadStream(target, { signal, ...bounds })) as ReadableStream, { status: range ? 206 : 200, headers: { 'content-length': String(bounds.end - bounds.start + 1), ...(range ? { 'content-range': `bytes ${bounds.start}-${bounds.end}/${stat.size}` } : {}) } })
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code === 'ENOENT') return new Response(null, { status: 404 })
    throw error
  }
}

async function ensureWebdavCollection(config: CloudConfig, key: string, signal?: AbortSignal) {
  if (config.provider !== 'webdav') return
  const parents = key.startsWith('audio/') ? ['', 'audio'] : ['']
  for (const parent of parents) {
    const response = await request(config, parent ? parent + '/' : '', 'MKCOL', { signal })
    await response.body?.cancel()
    if (![200, 201, 204, 405].includes(response.status)) throw new Error(httpMessage(response.status, '创建云端目录'))
  }
}

export async function writeCloudObject(config: CloudConfig, key: string, body: string | Blob, condition: CloudWriteCondition = {}, signal?: AbortSignal, hash?: string, onProgress?: (bytes: number) => void): Promise<Response> {
  validateCloudKey(key)
  if (config.provider !== 'folder') {
    await ensureWebdavCollection(config, key, signal)
    const headers: Record<string, string> = { 'Content-Type': typeof body === 'string' ? 'application/json; charset=utf-8' : 'application/octet-stream' }
    if (condition.createOnly) headers['If-None-Match'] = '*'
    else if (condition.etag) headers['If-Match'] = condition.etag
    return request(config, key, 'PUT', { body, hash, headers, signal, onProgress })
  }
  signal?.throwIfAborted()
  const target = await folderPath(config, key, true)
  const lock = await fs.open(target + '.lock', 'wx').catch(error => { if (error.code === 'EEXIST') return null; throw error })
  if (!lock) return new Response(null, { status: 412 })
  const temporary = target + '.' + randomUUID() + '.part'
  try {
    const exists = await fs.stat(target).catch(error => { if (error.code === 'ENOENT') return null; throw error })
    if (condition.createOnly && exists) return new Response(null, { status: 412 })
    if (condition.etag) {
      if (!exists || exists.size > MAX_JSON_BYTES || `"${sha256(await fs.readFile(target))}"` !== condition.etag) return new Response(null, { status: 412 })
    }
    if (typeof body === 'string') await fs.writeFile(temporary, body, { flag: 'wx', signal })
    else {
      let bytes = 0
      await pipeline(Readable.fromWeb(body.stream() as import('node:stream/web').ReadableStream), new Transform({ transform(chunk, _encoding, callback) { bytes += chunk.length; onProgress?.(bytes); callback(null, chunk) } }), createWriteStream(temporary, { flags: 'wx' }), { signal })
    }
    signal?.throwIfAborted()
    await fs.rename(temporary, target)
    return new Response(null, { status: 201, headers: { etag: `"${hash || sha256(typeof body === 'string' ? body : await fs.readFile(target))}"` } })
  } finally {
    await fs.rm(temporary, { force: true }).catch(() => {})
    await lock.close()
    await fs.rm(target + '.lock', { force: true })
  }
}

export async function readCloudText(config: CloudConfig, key: string, signal?: AbortSignal) {
  const response = await readCloudObject(config, key, signal)
  if (response.status === 404) return { status: 404, content: null, etag: null }
  if (!response.ok) { await response.body?.cancel(); throw new Error(httpMessage(response.status, '读取云端文件')) }
  const chunks: Uint8Array[] = []
  let size = 0
  const reader = response.body?.getReader()
  if (reader) {
    try {
      for (;;) {
        signal?.throwIfAborted()
        const { done, value } = await reader.read()
        if (done) break
        size += value.byteLength
        if (size > MAX_JSON_BYTES) throw new Error('云端同步文件超过 8 MB，已停止读取')
        chunks.push(value)
      }
    } finally { await reader.cancel().catch(() => {}) }
  }
  return { status: response.status, content: Buffer.concat(chunks).toString('utf8'), etag: response.headers.get('etag') }
}

export async function deleteCloudObject(config: CloudConfig, key: string, signal?: AbortSignal) {
  validateCloudKey(key)
  if (config.provider === 'folder') { await fs.rm(await folderPath(config, key), { force: true }); return }
  const response = await request(config, key, 'DELETE', { signal })
  await response.body?.cancel()
  if (!response.ok && response.status !== 404) throw new Error(httpMessage(response.status, '清理测试文件'))
}

export function httpMessage(status: number, action: string) {
  if (status === 401 || status === 403) return `${action}失败：账号、密钥或读写权限不正确（HTTP ${status}）`
  if (status === 404 || status === 409) return `${action}失败：请检查服务地址、存储桶和目录（HTTP ${status}）`
  if (status === 412) return '云端文件已变化，请重新合并后重试'
  if (status === 429) return '云端请求过于频繁，请稍后重试'
  return `${action}失败（HTTP ${status}），请检查服务状态后重试`
}
