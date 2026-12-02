import { app, BrowserWindow, dialog, ipcMain, protocol, safeStorage, type IpcMainInvokeEvent } from 'electron'
import { createHash, randomUUID } from 'node:crypto'
import fs from 'node:fs/promises'
import { constants, createReadStream, createWriteStream, openAsBlob } from 'node:fs'
import path from 'node:path'
import { Readable, Transform } from 'node:stream'
import { pipeline } from 'node:stream/promises'
import { assertTrustedSender, audioFile, downloadDirectory, grantDirectory } from './security'
import { resolveLocalAudioSource } from './localMusicApi'
import { deleteCloudObject, httpMessage, readCloudObject, readCloudText, validateCloudEndpoint, validateCloudKey, writeCloudObject, type CloudConfig } from './cloudStorage'
import type { CloudAudioEntry, CloudConfigInfo, CloudConfigInput, CloudTextResult, CloudTransferState, CloudUploadItem, CloudWriteCondition } from '../src/types/cloud'
import { audioContentType, audioRange } from './audioRange'
import { writeAudioReceipt } from './audioReceipts'

const configPath = () => path.join(app.getPath('userData'), 'cloud-sync.json')
const AUDIO_EXTENSIONS = new Set(['mp3', 'm4a', 'flac', 'wav', 'aac', 'oga', 'ogg', 'opus'])
let config: CloudConfig | null = null
let configId = randomUUID()
let operations = 0
let configuring = false
let controller: AbortController | null = null
let transfer: CloudTransferState = { running: false, completed: 0, total: 0, current: '', bytes: 0, totalBytes: 0, failed: 0, message: '' }
const emptyInput: CloudConfigInput = { provider: 'webdav', endpoint: '', username: '', password: '', bucket: '', region: 'us-east-1', accessKeyId: '', secretAccessKey: '', folder: '' }
const audioTokens = new Map<string, { entry: CloudAudioEntry; configId: string }>()
const hashes = new Map<string, { fingerprint: string; hash: string }>()

function message(error: unknown) {
  const detail = error && typeof error === 'object' && 'message' in error ? String(error.message) : String(error)
  const name = error && typeof error === 'object' && 'name' in error ? String(error.name) : ''
  return /abort|cancel/i.test(name + detail) ? '传输已取消' : detail
}

function info(): CloudConfigInfo {
  const current = config || emptyInput
  return { provider: current.provider, endpoint: current.endpoint, username: current.username, bucket: current.bucket, region: current.region, accessKeyId: current.accessKeyId, folder: current.folder, configured: Boolean(config), hasSecret: Boolean(current.password || current.secretAccessKey), configId }
}

function encodeSecret(value: string) {
  if (!value) return ''
  if (!safeStorage.isEncryptionAvailable()) throw new Error('系统凭据加密不可用，请启用系统密钥服务或使用同步文件夹')
  return 'enc:' + safeStorage.encryptString(value).toString('base64')
}

function decodeSecret(value: unknown) {
  if (typeof value !== 'string') return ''
  if (value.startsWith('enc:') && safeStorage.isEncryptionAvailable()) return safeStorage.decryptString(Buffer.from(value.slice(4), 'base64'))
  // Only read the legacy fallback; new secrets are never written as base64 plaintext.
  if (value.startsWith('plain:')) return Buffer.from(value.slice(6), 'base64').toString('utf8')
  return ''
}

async function normalize(input: CloudConfigInput): Promise<CloudConfig> {
  if (!input || !['webdav', 's3', 'folder'].includes(input.provider)) throw new Error('请选择云同步方式')
  const next = { ...emptyInput, ...Object.fromEntries(Object.entries(input).filter(([key]) => key in emptyInput).map(([key, value]) => [key, typeof value === 'string' ? value.trim() : value])) } as CloudConfigInput
  for (const value of Object.values(next)) if (typeof value !== 'string' || value.length > 4096 || /[\x00-\x1f]/.test(value)) throw new Error('云同步配置含无效内容')
  // Passwords may intentionally contain leading/trailing spaces.
  next.password = input.password || ''
  next.secretAccessKey = input.secretAccessKey || ''
  if (next.provider === 'folder') {
    if (!next.folder) throw new Error('请先选择网盘客户端的同步文件夹')
    next.folder = await downloadDirectory(next.folder)
    next.endpoint = ''; next.username = ''; next.password = ''; next.accessKeyId = ''; next.secretAccessKey = ''; next.bucket = ''
  } else {
    next.endpoint = validateCloudEndpoint(next.endpoint)
    if (next.provider === 'webdav') {
      if (!next.username || next.username.includes(':')) throw new Error('请填写有效的 WebDAV 账号')
      const sameAccount = config?.provider === 'webdav' && config.endpoint === next.endpoint && config.username === next.username
      next.password = next.password || (sameAccount ? config!.password : '')
      if (!next.password) throw new Error('首次配置或更换地址、账号后，请重新输入应用专用密码')
      next.secretAccessKey = ''; next.accessKeyId = ''; next.bucket = ''; next.folder = ''
    } else {
      if (!/^[a-zA-Z0-9][a-zA-Z0-9._-]{1,62}$/.test(next.bucket) || !next.accessKeyId || !/^[a-z0-9-]+$/.test(next.region)) throw new Error('请填写有效的存储桶、区域和 Access Key ID')
      const sameAccount = config?.provider === 's3' && config.endpoint === next.endpoint && config.accessKeyId === next.accessKeyId && config.bucket === next.bucket
      next.secretAccessKey = next.secretAccessKey || (sameAccount ? config!.secretAccessKey : '')
      if (!next.secretAccessKey) throw new Error('首次配置或更换存储服务后，请重新输入 Secret Access Key')
      next.password = ''; next.username = ''; next.folder = ''
    }
  }
  return Object.freeze(next)
}

async function loadConfig() {
  try {
    const saved = JSON.parse(await fs.readFile(configPath(), 'utf8'))
    config = await normalize({ ...saved, password: decodeSecret(saved.password), secretAccessKey: decodeSecret(saved.secretAccessKey) })
  } catch {
    try {
      const legacy = JSON.parse(await fs.readFile(path.join(app.getPath('userData'), 'webdav.json'), 'utf8'))
      config = await normalize({ ...emptyInput, endpoint: legacy.url, username: legacy.username, password: decodeSecret(legacy.password) })
    } catch { config = null }
  }
}

function snapshot(expected?: string): CloudConfig {
  if (configuring) throw new Error('正在保存云同步配置，请稍后重试')
  if (!config) throw new Error('请先保存云同步配置')
  if (expected && expected !== configId) throw new Error('云同步配置已改变，请重新开始同步')
  return config
}

function publish(event: IpcMainInvokeEvent, patch: Partial<CloudTransferState>) {
  transfer = { ...transfer, ...patch }
  if (!event.sender.isDestroyed()) event.sender.send('cloud:progress', { ...transfer })
}

function parseLibrary(content: string | null): CloudAudioEntry[] {
  if (content === null) return []
  let parsed
  try { parsed = JSON.parse(content) } catch { throw new Error('云端音乐索引损坏，已停止写入，请先检查或备份 library.json') }
  if (parsed?.app !== 'biliMusic' || parsed.type !== 'audio-library' || parsed.version !== 1 || !Array.isArray(parsed.entries) || parsed.entries.length > 10000) throw new Error('云端音乐索引版本或格式不受支持，已停止写入')
  for (const entry of parsed.entries) {
    if (!entry || typeof entry.id !== 'string' || !/^[a-f0-9]{64}$/.test(entry.id) || typeof entry.key !== 'string' || !entry.key.startsWith('audio/' + entry.id + '.') || typeof entry.filename !== 'string'
      || typeof entry.title !== 'string' || typeof entry.artist !== 'string' || !Number.isSafeInteger(entry.size) || entry.size <= 0 || !Number.isFinite(entry.duration) || entry.duration < 0 || typeof entry.uploadedAt !== 'string') throw new Error('云端音乐索引含无效歌曲，已停止写入')
    validateCloudKey(entry.key)
    if (entry.trackIds !== undefined && (!Array.isArray(entry.trackIds) || entry.trackIds.length > 1000 || entry.trackIds.some((id: unknown) => typeof id !== 'string' || !id || id.length > 160))) throw new Error('云端曲目关联无效')
  }
  return parsed.entries
}

async function mergeLibrary(current: CloudConfig, entry: CloudAudioEntry, signal: AbortSignal) {
  for (let attempt = 0; attempt < 4; attempt++) {
    signal.throwIfAborted()
    const remote = await readCloudText(current, 'library.json', signal)
    const entries = parseLibrary(remote.content)
    const previous = entries.find(item => item.id === entry.id)
    const trackIds = [...new Set([...(previous?.trackIds || []), ...(entry.trackIds || [])])]
    const newerMetadata = Boolean(entry.metadataUpdatedAt && entry.metadataUpdatedAt > (previous?.metadataUpdatedAt || ''))
    if (previous && !newerMetadata && trackIds.every(id => previous.trackIds?.includes(id))) return
    const merged = previous ? { ...previous, ...(newerMetadata ? { title: entry.title, artist: entry.artist, album: entry.album, metadataUpdatedAt: entry.metadataUpdatedAt } : {}), trackIds } : entry
    if (!previous && entries.length >= 10000) throw new Error('云端曲库已达到 10000 首上限')
    if (remote.status !== 404 && !remote.etag) throw new Error('服务端未提供 ETag，无法安全更新云端曲库索引')
    const content = JSON.stringify({ app: 'biliMusic', type: 'audio-library', version: 1, entries: [...entries.filter(item => item.id !== entry.id), merged] })
    if (Buffer.byteLength(content) > 8 * 1024 * 1024) throw new Error('云端音乐索引达到 8 MB 上限，请精简曲目信息')
    const response = await writeCloudObject(current, 'library.json', content, remote.status === 404 ? { createOnly: true } : { etag: remote.etag! }, signal)
    await response.body?.cancel()
    if (response.ok) return
    if (response.status !== 412) throw new Error(httpMessage(response.status, '保存云端音乐索引'))
  }
  throw new Error('其他设备正在更新云端曲库，请稍后重试')
}

async function hashFile(filePath: string, signal: AbortSignal) {
  const hash = createHash('sha256')
  for await (const chunk of createReadStream(filePath, { signal })) hash.update(chunk)
  return hash.digest('hex')
}

async function cachedHash(filePath: string, stat: { size: number; mtimeMs: number }, signal: AbortSignal) {
  const fingerprint = `${stat.size}:${stat.mtimeMs}`
  const saved = hashes.get(filePath)
  if (saved?.fingerprint === fingerprint) return saved.hash
  const hash = await hashFile(filePath, signal)
  if (hashes.size > 10000) hashes.clear()
  hashes.set(filePath, { fingerprint, hash })
  return hash
}

async function upload(event: IpcMainInvokeEvent, items: CloudUploadItem[]) {
  const current = snapshot()
  if (controller) throw new Error('云端传输进行中，请等待完成或取消')
  if (!Array.isArray(items) || items.length === 0 || items.length > 10000) throw new Error('请选择 1 至 10000 首歌曲上传')
  const queue = [...new Map(items.map(item => {
    if (!item || !['download', 'library'].includes(item.source) || typeof item.id !== 'string' || item.id.length > 160 || typeof item.title !== 'string' || typeof item.artist !== 'string' || item.title.length > 500 || item.artist.length > 500) throw new Error('上传列表含无效歌曲')
    return [item.source + ':' + item.id, item] as const
  })).values()]
  controller = new AbortController()
  const signal = controller.signal
  operations++
  publish(event, { running: true, completed: 0, total: queue.length, current: '', failed: 0, bytes: 0, totalBytes: 0, errors: [], phase: 'upload', startedAt: Date.now(), currentBytes: 0, currentTotal: 0, message: '正在准备上传原音频…' })
  try {
    // Refuse damaged remote state before any audio is sent.
    const known = new Set(parseLibrary((await readCloudText(current, 'library.json', signal)).content).map(entry => entry.id))
    for (const item of queue) {
      signal.throwIfAborted()
      publish(event, { current: item.title, message: '正在读取音频并校验…' })
      try {
        const filePath = item.source === 'library' ? (await resolveLocalAudioSource(item.id)).filePath : await audioFile(item.filename!, item.directory)
        const stat = await fs.stat(filePath)
        const extension = path.extname(filePath).slice(1).toLowerCase()
        if (!stat.isFile() || !stat.size || !AUDIO_EXTENSIONS.has(extension)) throw new Error('文件不存在、为空或不是支持的音频格式')
        const id = await cachedHash(filePath, stat, signal)
        const after = await fs.stat(filePath)
        if (after.size !== stat.size || after.mtimeMs !== stat.mtimeMs) throw new Error('音频文件正在改变，请等下载或编辑完成后重试')
        const entry: CloudAudioEntry = { id, key: `audio/${id}.${extension}`, filename: path.basename(filePath), title: item.title || path.basename(filePath), artist: item.artist, album: typeof item.album === 'string' ? item.album.slice(0, 500) : undefined, duration: Number.isFinite(item.duration) && item.duration >= 0 ? item.duration : 0, size: stat.size, uploadedAt: new Date().toISOString(), trackIds: [item.id], metadataUpdatedAt: typeof item.metadataUpdatedAt === 'string' && Number.isFinite(Date.parse(item.metadataUpdatedAt)) ? item.metadataUpdatedAt : undefined }
        publish(event, { totalBytes: transfer.totalBytes + stat.size, currentTotal: stat.size, currentBytes: 0, message: known.has(id) ? '音频已存在，正在关联歌单曲目…' : '正在上传原始音频…' })
        const transferredBefore = transfer.bytes
        if (!known.has(id)) {
          const response = await writeCloudObject(current, entry.key, await openAsBlob(filePath), { createOnly: true }, signal, id, bytes => publish(event, { bytes: transferredBefore + bytes, currentBytes: bytes }))
          await response.body?.cancel()
          if (!response.ok && response.status !== 412) throw new Error(httpMessage(response.status, '上传音频'))
          known.add(id)
        }
        await mergeLibrary(current, entry, signal)
        publish(event, { completed: transfer.completed + 1, currentBytes: stat.size, message: '原音频及歌单关联已保存' })
      } catch (error) {
        if (signal.aborted) throw error
        publish(event, { failed: transfer.failed + 1, errors: [...(transfer.errors || []), { id: item.id, title: item.title, message: message(error), item }], message: `${item.title}：${message(error)}` })
      }
    }
    publish(event, { message: transfer.failed ? `上传结束：成功 ${transfer.completed} 首，失败 ${transfer.failed} 首；可重新上传，云端相同音频会自动去重` : `已上传 ${transfer.completed} 首音乐到云端，相同音频已自动去重` })
  } catch (error) { publish(event, { failed: Math.max(1, transfer.failed), message: message(error) }) }
  finally { controller = null; operations--; publish(event, { running: false, current: '' }) }
  return { ...transfer }
}

async function restore(event: IpcMainInvokeEvent, id: string, directory?: string) {
  const current = snapshot()
  if (controller) throw new Error('云端传输进行中')
  if (typeof id !== 'string' || !/^[a-f0-9]{64}$/.test(id)) throw new Error('无效的云端歌曲')
  controller = new AbortController()
  const signal = controller.signal
  operations++
  let temporary = ''
  publish(event, { running: true, completed: 0, total: 1, failed: 0, errors: [], phase: 'download', startedAt: Date.now(), current: '', bytes: 0, totalBytes: 0, currentBytes: 0, currentTotal: 0, message: '正在从云端下载…' })
  try {
    const entry = parseLibrary((await readCloudText(current, 'library.json', signal)).content).find(item => item.id === id)
    if (!entry) throw new Error('云端歌曲不存在，请刷新云端曲库')
    const root = await downloadDirectory(directory)
    temporary = path.join(root, `.cloud-${randomUUID()}.part`)
    const response = await readCloudObject(current, entry.key, signal)
    if (!response.ok || !response.body) { await response.body?.cancel(); throw new Error(httpMessage(response.status, '下载音频')) }
    const hash = createHash('sha256')
    let size = 0
    publish(event, { current: entry.title, totalBytes: entry.size, currentTotal: entry.size })
    let updatedAt = 0
    await pipeline(Readable.fromWeb(response.body as import('node:stream/web').ReadableStream), new Transform({ transform(chunk, _encoding, callback) {
      size += chunk.length
      if (size > entry.size) { callback(new Error('云端文件大小与索引不符，已停止下载')); return }
      hash.update(chunk)
      if (Date.now() - updatedAt > 150) { publish(event, { bytes: size, currentBytes: size }); updatedAt = Date.now() }
      callback(null, chunk)
    } }), createWriteStream(temporary, { flags: 'wx' }), { signal })
    if (size !== entry.size || hash.digest('hex') !== entry.id) throw new Error('云端音频校验失败，未保存到曲库')
    const stem = `${entry.artist || '未知艺术家'} - ${entry.title}`.replace(/[<>:"/\\|?*\x00-\x1f]/g, '_').replace(/[. ]+$/g, '').slice(0, 120) || 'music'
    const filename = `${stem}_${entry.id.slice(0, 10)}.${entry.key.split('.').pop()}`
    const target = path.join(root, filename)
    try { await fs.copyFile(temporary, target, constants.COPYFILE_EXCL) }
    catch (error) {
      if ((error as NodeJS.ErrnoException).code !== 'EEXIST') throw error
      const existing = await fs.lstat(target)
      if (existing.isSymbolicLink() || !existing.isFile() || await hashFile(target, signal) !== entry.id) throw new Error('下载目录中存在同名的其他文件，已保留原文件')
    }
    await writeAudioReceipt(target, size, entry.id)
    publish(event, { completed: 1, bytes: size, message: `已保存到下载目录：${filename}` })
    return { filePath: target, filename, size }
  } catch (error) { publish(event, { failed: 1, message: message(error) }); throw error }
  finally { if (temporary) await fs.rm(temporary, { force: true }).catch(() => {}); controller = null; operations--; publish(event, { running: false, current: '' }) }
}

export async function registerCloudSyncHandlers() {
  await loadConfig()
  protocol.handle('bilimusic-cloud-audio', async request => {
    try {
      const url = new URL(request.url)
      const item = url.hostname === 'audio' ? audioTokens.get(url.pathname.slice(1)) : undefined
      if (!item || item.configId !== configId || !['GET', 'HEAD'].includes(request.method)) return new Response(null, { status: 404 })
      const range = request.headers.get('range')
      const bounds = audioRange(range, item.entry.size)
      if (!bounds) return new Response(null, { status: 416, headers: { 'Content-Range': `bytes */${item.entry.size}` } })
      const headers = { 'Content-Type': audioContentType(item.entry.filename), 'Accept-Ranges': 'bytes', 'Content-Length': String(bounds.end - bounds.start + 1), 'Cache-Control': 'no-store', 'Access-Control-Allow-Origin': 'app://local', ...(range ? { 'Content-Range': `bytes ${bounds.start}-${bounds.end}/${item.entry.size}` } : {}) }
      if (request.method === 'HEAD') return new Response(null, { status: range ? 206 : 200, headers })
      const response = await readCloudObject(snapshot(item.configId), item.entry.key, request.signal, range || undefined)
      if (!response.ok || !response.body) { await response.body?.cancel(); return new Response(null, { status: response.status }) }
      // Some WebDAV servers ignore Range. Slice the response as a stream, without buffering the song.
      const reader = response.body.getReader()
      let offset = response.status === 206 ? bounds.start : 0
      const body = new ReadableStream<Uint8Array>({
        async pull(controller) {
          try {
            for (;;) {
              const { done, value } = await reader.read()
              if (done) { controller.close(); return }
              const from = Math.max(0, bounds.start - offset)
              const to = Math.min(value.length, bounds.end + 1 - offset)
              offset += value.length
              if (to > from) controller.enqueue(value.slice(from, to))
              if (offset > bounds.end) { controller.close(); await reader.cancel(); return }
              if (to > from) return
            }
          } catch (error) { controller.error(error) }
        },
        cancel: reason => reader.cancel(reason),
      })
      return new Response(body, { status: range ? 206 : 200, headers })
    } catch { return new Response(null, { status: 502 }) }
  })
  const handle = (name: string, callback: (event: IpcMainInvokeEvent, ...args: any[]) => unknown) => ipcMain.handle('cloud:' + name, (event, ...args) => { assertTrustedSender(event); return callback(event, ...args) })
  handle('get-config', () => info())
  handle('configure', async (_event, input: CloudConfigInput) => {
    if (operations || configuring) throw new Error('云同步进行中，请完成或取消后再更改配置')
    configuring = true
    try {
      const next = await normalize(input)
      const stored = { ...next, password: encodeSecret(next.password), secretAccessKey: encodeSecret(next.secretAccessKey) }
      const temporary = configPath() + '.tmp'
      await fs.writeFile(temporary, JSON.stringify(stored, null, 2), { mode: 0o600 })
      await fs.rename(temporary, configPath())
      config = next; configId = randomUUID()
      return info()
    } finally { configuring = false }
  })
  handle('clear', async () => {
    if (operations || configuring) throw new Error('请先完成或取消云端传输')
    await fs.rm(configPath(), { force: true })
    await fs.rm(path.join(app.getPath('userData'), 'webdav.json'), { force: true })
    config = null; configId = randomUUID()
  })
  handle('select-folder', async event => {
    const window = BrowserWindow.fromWebContents(event.sender)
    if (!window) return null
    const result = await dialog.showOpenDialog(window, { title: '选择网盘客户端的同步文件夹', properties: ['openDirectory'] })
    return result.canceled || !result.filePaths[0] ? null : grantDirectory(result.filePaths[0])
  })
  handle('test', async () => {
    const current = snapshot()
    operations++
    const key = `.connection-${randomUUID()}.json`
    let created = false
    try {
      const content = JSON.stringify({ test: randomUUID() })
      const written = await writeCloudObject(current, key, content, { createOnly: true })
      await written.body?.cancel()
      if (!written.ok) throw new Error(httpMessage(written.status, '测试写入'))
      created = true
      if ((await readCloudText(current, key)).content !== content) throw new Error('写入成功但读回内容不一致，请检查服务地址')
      await deleteCloudObject(current, key)
      created = false
      return { ok: true, message: current.provider === 'folder' ? '文件夹读写正常；请确认网盘客户端已启动并完成同步' : '连接成功，已验证上传、下载和清理权限' }
    } catch (error) { return { ok: false, message: message(error) } }
    finally { if (created) await deleteCloudObject(current, key).catch(() => {}); operations-- }
  })
  handle('get', async (_event, key: string): Promise<CloudTextResult> => {
    if (key !== 'sync.json') throw new Error('无效的同步文件')
    const current = snapshot()
    const version = configId
    operations++
    try { return { ok: true, ...await readCloudText(current, key), configId: version } }
    catch (error) { return { ok: false, status: 0, etag: null, content: null, message: message(error), configId: version } }
    finally { operations-- }
  })
  handle('put', async (_event, key: string, content: string, condition: CloudWriteCondition = {}): Promise<CloudTextResult> => {
    if (key !== 'sync.json' || typeof content !== 'string' || Buffer.byteLength(content) > 8 * 1024 * 1024) throw new Error('无效或过大的同步内容')
    const current = snapshot(condition.configId)
    if (!condition.createOnly && !condition.etag && !condition.overwrite) throw new Error('缺少安全写入条件，请重新拉取云端数据')
    operations++
    try {
      const response = await writeCloudObject(current, key, content, condition)
      await response.body?.cancel()
      return { ok: response.ok, status: response.status, etag: response.headers.get('etag'), content: null, configId, message: response.ok ? undefined : httpMessage(response.status, '同步歌单') }
    } catch (error) { return { ok: false, status: 0, etag: null, content: null, message: message(error) } }
    finally { operations-- }
  })
  handle('list', async () => {
    const current = snapshot(); operations++
    try { return parseLibrary((await readCloudText(current, 'library.json')).content) }
    finally { operations-- }
  })
  handle('upload', upload)
  handle('audio-url', async (_event, id: string) => {
    if (typeof id !== 'string' || !/^[a-f0-9]{64}$/.test(id)) throw new Error('无效的云端歌曲')
    const entry = parseLibrary((await readCloudText(snapshot(), 'library.json')).content).find(item => item.id === id)
    if (!entry) throw new Error('云端原音频不存在，请在原设备重新同步')
    const token = configId + '-' + id
    if (audioTokens.size >= 2000) audioTokens.delete(audioTokens.keys().next().value!)
    audioTokens.set(token, { entry, configId })
    return 'bilimusic-cloud-audio://audio/' + token
  })
  handle('restore', restore)
  handle('cancel', () => controller?.abort())
  handle('get-transfer', () => ({ ...transfer }))
}
