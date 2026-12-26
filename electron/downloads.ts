import { ipcMain, protocol } from 'electron'
import fs from 'node:fs/promises'
import { createReadStream } from 'node:fs'
import { Readable } from 'node:stream'
import { createHash, randomUUID } from 'node:crypto'
import path from 'node:path'
import { assertTrustedSender, audioFile, downloadDirectory } from './security'
import { audioSources, AudioSourceError, withAudioSource } from './audioTransport'

import { transcodeMp3, validateMetadata, type AudioMetadata } from './transcode'
import { audioContentType } from './audioRange'
import { audioReceiptPath as receiptPath, writeAudioReceipt } from './audioReceipts'

const activeFiles = new Set<string>()
const activeDownloads = new Map<string, AbortController>()
const tokens = new Map<string, { filename: string; directory: string; size: number }>()
const streamTokens = new Map<string, string[]>()
let active = 0
const waiting: (() => void)[] = []
async function acquire() { if (active >= 2) await new Promise<void>(resolve => waiting.push(resolve)); else active++ }
function release() { const next = waiting.shift(); if (next) next(); else active-- }
const digest = async (file: string) => {
  const hash = createHash('sha256')
  for await (const chunk of createReadStream(file)) hash.update(chunk)
  return hash.digest('hex')
}

export function registerDownloadHandlers() {
  ipcMain.handle('bili:getDownloadDir', async (event, custom?: string) => { assertTrustedSender(event); return downloadDirectory(custom) })
  ipcMain.handle('bili:cancelDownloadAudio', async (event, filename: string, custom?: string) => {
    assertTrustedSender(event)
    const file = await audioFile(filename, custom)
    const controller = activeDownloads.get(file)
    if (!controller) return false
    controller.abort()
    return true
  })
  ipcMain.handle('bili:streamAudio', async (event, value: string | string[]) => {
    assertTrustedSender(event)
    const sources = audioSources(value)
    const token = randomUUID()
    if (streamTokens.size >= 64) streamTokens.delete(streamTokens.keys().next().value!)
    streamTokens.set(token, sources)
    return 'bilimusic-stream://remote/' + token
  })
  ipcMain.handle('bili:downloadAudio', async (event, url: string | string[], filename: string, custom?: string, metadata?: AudioMetadata) => {
    assertTrustedSender(event)
    const tags = validateMetadata(metadata)
    const sources = audioSources(url)
    const file = await audioFile(filename, custom)
    if (activeFiles.has(file)) throw new Error('该音频正在下载')
    activeFiles.add(file)
    const controller = new AbortController()
    activeDownloads.set(file, controller)
    await acquire()
    const temporary = file + '.' + randomUUID() + '.part'
    const converted = temporary + '.mp3'
    try {
      const { received, total } = await withAudioSource(sources, { stage: 'download', signal: controller.signal }, async response => {
        const reader = response.body!.getReader()
        const total = Number(response.headers.get('content-length') || 0)
        let received = 0, lastReport = 0, timedOut = false
        let handle: Awaited<ReturnType<typeof fs.open>> | undefined
        try {
          handle = await fs.open(temporary, 'wx')
          while (true) {
            const timeout = setTimeout(() => { timedOut = true; void reader.cancel().catch(() => {}) }, 30000)
            const { value, done } = await reader.read().catch(() => { throw new AudioSourceError('network') }).finally(() => clearTimeout(timeout))
            if (controller.signal.aborted) throw new Error('下载已取消')
            if (timedOut) throw new AudioSourceError('timeout')
            if (done) break
            await handle.writeFile(value)
            received += value.length
            if (Date.now() - lastReport > 120) {
              if (!event.sender.isDestroyed()) event.sender.send('bili:downloadProgress', { filename, received, total, phase: 'downloading', percent: total ? Math.min(89, received / total * 90) : null })
              lastReport = Date.now()
            }
          }
          if (!received || (total && received !== total)) throw new AudioSourceError('truncated')
          await handle.sync()
          await handle.close()
          return { received, total }
        } catch (error) {
          await reader.cancel().catch(() => {})
          if (handle) {
            await handle.close().catch(() => {})
            await fs.unlink(temporary).catch(() => {})
          }
          throw error
        }
      })
      if (controller.signal.aborted) throw new Error('下载已取消')
      let output = temporary
      if (filename.endsWith('.mp3')) {
        if (!event.sender.isDestroyed()) event.sender.send('bili:downloadProgress', { filename, received, total, percent: 90, phase: 'transcoding' })
        await transcodeMp3(temporary, converted, tags, controller.signal)
        output = converted
      }
      if (controller.signal.aborted) throw new Error('下载已取消')
      // Receipts and renderer records describe the exported file, not the CDN stream.
      const size = (await fs.stat(output)).size
      const sha256 = await digest(output)
      // Recheck the parent/target before commit (directory may have changed mid-transfer).
      if (await audioFile(filename, custom) !== file) throw new Error('下载目录已改变，请重试')
      await fs.rename(output, file)
      await writeAudioReceipt(file, size, sha256)
      if (!event.sender.isDestroyed()) event.sender.send('bili:downloadProgress', { filename, received: size, total: size, percent: 100, phase: 'completed' })
      return { filePath: file, size }
    } finally {
      controller.abort()
      await fs.unlink(temporary).catch(() => {})
      await fs.unlink(converted).catch(() => {})
      activeFiles.delete(file)
      activeDownloads.delete(file)
      release()
    }
  })
  ipcMain.handle('bili:deleteDownloadedFile', async (event, filename: string, custom?: string) => {
    assertTrustedSender(event)
    const file = await audioFile(filename, custom)
    await fs.unlink(file).catch((error: NodeJS.ErrnoException) => { if (error.code !== 'ENOENT') throw error })
    await fs.unlink(receiptPath(file)).catch(() => {})
    for (const [token, entry] of tokens) if (entry.filename === filename && entry.directory === path.dirname(file)) tokens.delete(token)
    return { success: true }
  })
  ipcMain.handle('bili:checkDownloadedFiles', async (event, filenames: string[], custom?: string) => {
    assertTrustedSender(event)
    if (!Array.isArray(filenames) || filenames.length > 5000) throw new Error('文件列表无效')
    const result: Record<string, { exists: boolean; size?: number }> = {}
    for (const filename of filenames) {
      try { const stat = await fs.stat(await audioFile(filename, custom)); result[filename] = { exists: stat.isFile() && stat.size > 0, size: stat.size } }
      catch { result[filename] = { exists: false } }
    }
    return result
  })
  ipcMain.handle('bili:localAudio', async (event, filename: string, custom?: string, expectedSize?: number) => {
    assertTrustedSender(event)
    try {
      const file = await audioFile(filename, custom)
      const stat = await fs.stat(file)
      if (!stat.size || !stat.isFile()) return null
      const receipt = JSON.parse(await fs.readFile(receiptPath(file), 'utf8').catch(() => 'null'))
      if (receipt) {
        if (receipt.size !== stat.size || receipt.sha256 !== await digest(file)) return null
      } else {
        // Legacy downloads have no hash: require their recorded size and MP4 container header.
        if (!expectedSize || stat.size !== expectedSize) return null
        const handle = await fs.open(file, 'r')
        const header = Buffer.alloc(12)
        try { await handle.read(header, 0, 12, 0) } finally { await handle.close() }
        const valid = filename.endsWith('.mp3')
          ? header.toString('ascii', 0, 3) === 'ID3' || (header[0] === 0xff && (header[1] & 0xe0) === 0xe0)
          : header.toString('ascii', 4, 8) === 'ftyp'
        if (!valid) return null
      }
      const token = randomUUID()
      if (tokens.size >= 64) tokens.delete(tokens.keys().next().value!)
      tokens.set(token, { filename, directory: path.dirname(file), size: stat.size })
      return `bilimusic-audio://local/${token}`
    } catch { return null }
  })
  protocol.handle('bilimusic-stream', async request => {
    const url = new URL(request.url)
    const sources = url.hostname === 'remote' ? streamTokens.get(url.pathname.slice(1)) : undefined
    if (!sources || !['GET', 'HEAD'].includes(request.method)) return new Response(null, { status: 404 })
    const range = request.headers.get('range')
    if (range && !/^bytes=(?:\d+-\d*|-\d+)$/.test(range)) return new Response(null, { status: 416 })
    try {
      return await withAudioSource(sources, { stage: 'stream', signal: request.signal, method: request.method, range }, async response => response)
    } catch {
      return new Response(null, { status: 502 })
    }
  })
  protocol.handle('bilimusic-audio', async request => {
    const url = new URL(request.url)
    const entry = url.hostname === 'local' ? tokens.get(url.pathname.slice(1)) : undefined
    if (!entry || !['GET', 'HEAD'].includes(request.method)) return new Response(null, { status: 404 })
    try {
      const file = await audioFile(entry.filename, entry.directory)
      const stat = await fs.stat(file)
      if (stat.size !== entry.size) return new Response(null, { status: 410 })
      const range = request.headers.get('range')
      let start = 0, end = stat.size - 1
      if (range) {
        const match = /^bytes=(\d*)-(\d*)$/.exec(range)
        if (!match || (!match[1] && !match[2])) return new Response(null, { status: 416 })
        if (!match[1]) start = Math.max(0, stat.size - Number(match[2]))
        else { start = Number(match[1]); if (match[2]) end = Math.min(end, Number(match[2])) }
        if (start > end || start >= stat.size) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${stat.size}` } })
      }
      const headers: Record<string, string> = { 'Content-Type': audioContentType(entry.filename), 'Accept-Ranges': 'bytes', 'Content-Length': String(end - start + 1), 'Cache-Control': 'no-store' }
      if (range) headers['Content-Range'] = `bytes ${start}-${end}/${stat.size}`
      const body = request.method === 'HEAD' ? null : Readable.toWeb(createReadStream(file, { start, end })) as ReadableStream<Uint8Array>
      return new Response(body, { status: range ? 206 : 200, headers })
    } catch { return new Response(null, { status: 404 }) }
  })
}
