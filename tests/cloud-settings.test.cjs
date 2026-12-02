const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const { readFileSync, existsSync } = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const vm = require('node:vm')
const { createHash, webcrypto } = require('node:crypto')
const ts = require('typescript')

function loader(mocks = {}, globals = {}) {
  const modules = new Map()
  function load(file) {
    file = path.resolve(file)
    if (modules.has(file)) return modules.get(file)
    const exports = {}
    modules.set(file, exports)
    const source = ts.transpileModule(readFileSync(file, 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true } }).outputText
    vm.runInNewContext(source, {
      exports,
      require: name => {
        if (Object.hasOwn(mocks, name)) return mocks[name]
        if (name.startsWith('.') || name.startsWith('@/')) {
          const dependency = name.startsWith('@/') ? path.resolve('src', name.slice(2) + '.ts') : path.resolve(path.dirname(file), name + '.ts')
          if (existsSync(dependency)) return load(dependency)
        }
        return require(name)
      },
      Buffer, Blob, URL, Headers, Request, Response, ReadableStream, TextDecoder, Uint8Array, AbortController, AbortSignal,
      crypto: webcrypto, CustomEvent, Event, setTimeout, clearTimeout, setInterval, clearInterval, process, console,
      ...globals,
    }, { filename: file })
    return exports
  }
  return load
}

const digest = bytes => createHash('sha256').update(bytes).digest('hex')
const input = (patch = {}) => ({ provider: 'webdav', endpoint: 'https://dav.test/root/', username: 'test-user', password: 'test-password', bucket: '', region: 'us-east-1', accessKeyId: '', secretAccessKey: '', folder: '', ...patch })

async function cloud(t, fetchOverride) {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-cloud-'))
  t.after(() => fs.rm(root, { recursive: true, force: true }))
  const protocols = new Map(), handlers = new Map(), objects = new Map(), requests = [], progress = [], localFiles = new Map()
  const folder = path.join(root, 'OneDrive')
  await fs.mkdir(folder)
  const electron = {
    app: { getPath: () => root },
    BrowserWindow: { fromWebContents: () => ({}) },
    dialog: { showOpenDialog: async () => ({ canceled: false, filePaths: [folder] }) },
    ipcMain: { handle: (name, callback) => handlers.set(name, callback) },
    protocol: { handle: (name, callback) => protocols.set(name, callback) },
    safeStorage: { isEncryptionAvailable: () => true, encryptString: value => Buffer.from('encrypted:' + value), decryptString: value => value.toString().replace(/^encrypted:/, '') },
    net: { fetch: async (url, options = {}) => {
      requests.push({ url, options })
      if (fetchOverride) return fetchOverride(url, options, { objects, requests })
      const key = new URL(url).pathname
      const existing = objects.get(key)
      if (options.method === 'MKCOL') return new Response(null, { status: 201 })
      if (options.method === 'GET') return existing ? new Response(existing, { headers: { etag: '"' + digest(existing) + '"' } }) : new Response(null, { status: 404 })
      if (options.method === 'DELETE') { objects.delete(key); return new Response(null, { status: 204 }) }
      if (options.method === 'PUT') {
        if ((options.headers['If-None-Match'] === '*' && existing) || (options.headers['If-Match'] && options.headers['If-Match'] !== (existing ? '"' + digest(existing) + '"' : ''))) return new Response(null, { status: 412 })
        const body = typeof options.body === 'string' ? Buffer.from(options.body) : Buffer.from(await options.body.arrayBuffer())
        objects.set(key, body)
        return new Response(null, { status: 201, headers: { etag: '"' + digest(body) + '"' } })
      }
      throw new Error('Unexpected request')
    } },
  }
  const load = loader({ electron, './localMusicApi': { resolveLocalAudioSource: async id => {
    if (!localFiles.has(id)) throw new Error('Unknown local song')
    return { filePath: localFiles.get(id), folder: root }
  } } })
  await load('electron/cloudSync.ts').registerCloudSyncHandlers()
  const trusted = { senderFrame: { url: 'app://local/index.html' }, sender: { isDestroyed: () => false, send: (_event, state) => progress.push(state) } }
  const invoke = (name, ...args) => handlers.get('cloud:' + name)(trusted, ...args)
  return { root, folder, protocols, handlers, objects, requests, progress, localFiles, invoke, load }
}

function renderer(api, ids = ['local'], options = {}) {
  const values = new Map()
  const localStorage = { getItem: key => values.get(key) ?? null, setItem: (key, value) => values.set(key, String(value)) }
  const target = new EventTarget()
  const window = { electronAPI: { cloudSync: { getConfig: async () => ({ configured: true, configId: 'one' }), list: async () => [], ...api } }, dispatchEvent: event => target.dispatchEvent(event) }
  let playlists = ids.map(id => ({ id, name: id, tracks: [], coverUrl: '', createdAt: '2026-01-01T00:00:00.000Z', updatedAt: '2026-01-01T00:00:00.000Z' }))
  let playlistTombs = [], favorites = [], favoriteTombs = [], downloads = options.downloads || []
  const storage = {
    loadAppSettings: () => ({ cloudSyncAudio: options.audio || false, localNameSource: 'smart' }),
    loadPlaylists: () => playlists, savePlaylists: value => { playlists = value },
    loadPlaylistTombstones: () => playlistTombs, savePlaylistTombstones: value => { playlistTombs = value },
    loadFavoriteTracks: () => favorites, saveFavoriteTracks: value => { favorites = value },
    loadFavoriteTombstones: () => favoriteTombs, saveFavoriteTombstones: value => { favoriteTombs = value },
  }
  return { sync: loader({ './storage': storage, '@/utils/storage': storage, '@/services/downloadManager': { getDownloadedTracks: () => downloads, saveDownloadedTracks: value => { downloads = value } }, './downloadManager': { getDownloadedTracks: () => downloads, saveDownloadedTracks: value => { downloads = value } } }, { window, localStorage })('src/utils/sync.ts'), storage, getDownloads: () => downloads }
}

const payload = playlists => ({ app: 'biliMusic', type: 'sync', version: 1, playlists, playlistTombstones: [], favorites: [], favoriteTombstones: [] })

test('local names avoid numeric and wholly mismatched tags while preserving explicit tag preference', () => {
  const { localTrackIdentity } = loader()('electron/localTrackIdentity.ts')
  const cases = [['lakeshore', '12'], ['white roses', '6'], ['yours', '3']]
  for (const [name, title] of cases) {
    const identity = localTrackIdentity('Greyson Chance - ' + name + '.flac', { title, artist: 'Greyson Chance' })
    assert.equal(identity.title, name)
    assert.match(identity.metadataWarning, /数字/)
  }
  const wrong = { title: '从前慢', artist: '珊爷' }
  assert.equal(localTrackIdentity('Alan Walker, Alex Skrindo - Sky.flac', wrong).title, 'Sky')
  assert.equal(localTrackIdentity('Alan Walker, Alex Skrindo - Sky.flac', wrong).ignoreAlbum, true)
  assert.equal(localTrackIdentity('Alan Walker, Alex Skrindo - Sky.flac', wrong, 'tags').title, '从前慢')
  assert.equal(localTrackIdentity('Adele - Hello.flac', { title: 'Hello', artist: 'Adele' }).metadataWarning, undefined)
  assert.equal(localTrackIdentity('Taylor Swift - 22.flac', { title: '22', artist: 'Taylor Swift' }).title, '22')
})

test('damaged, unrelated, partial and future sync files never overwrite cloud or local state', async () => {
  for (const content of ['{broken', '<html>login</html>', JSON.stringify({ playlists: [] }), JSON.stringify({ ...payload([]), version: 99 }), JSON.stringify({ ...payload([]), favorites: [null] })]) {
    let puts = 0
    const r = renderer({ get: async () => ({ ok: true, status: 200, content, etag: '"v1"', configId: 'one' }), put: async () => { puts++; return { ok: true } } })
    assert.equal((await r.sync.runSync()).ok, false)
    assert.equal(puts, 0)
    assert.equal(r.storage.loadPlaylists()[0].id, 'local')
  }
})

test('BiliMusic title-first downloads and artist-first cloud restores retain correct local identities', () => {
  const { localTrackIdentity } = loader()('electron/localTrackIdentity.ts')
  const downloaded = localTrackIdentity('Hello - Adele_BV1abc123456.mp3', { title: 'Hello', artist: 'Adele' })
  assert.equal(downloaded.title, 'Hello')
  assert.equal(downloaded.artist, 'Adele')
  assert.equal(downloaded.metadataWarning, undefined)
  const withoutTags = localTrackIdentity('Hello - Adele_BV1abc123456.m4a')
  assert.equal(withoutTags.title, 'Hello')
  assert.equal(withoutTags.artist, 'Adele')
  const restored = localTrackIdentity('Greyson Chance - lakeshore_123456abcd.flac', { title: '12', artist: 'Greyson Chance' })
  assert.equal(restored.title, 'lakeshore')
  assert.equal(restored.artist, 'Greyson Chance')
  assert.equal(localTrackIdentity('22 - Taylor Swift.mp3', { title: '22', artist: 'Taylor Swift' }).title, '22')
})

test('two first-time device syncs use create-only writes and converge without losing either playlist', async () => {
  let cloud, reads = 0, release
  const barrier = new Promise(resolve => { release = resolve })
  const conditions = []
  function api() {
    return {
      get: async () => {
        if (++reads <= 2) {
          if (reads === 2) release()
          await barrier
          return { ok: true, status: 404, etag: null, content: null, configId: 'one' }
        }
        return cloud ? { ok: true, status: 200, etag: '"v1"', content: JSON.stringify(cloud), configId: 'one' } : { ok: true, status: 404, etag: null, content: null, configId: 'one' }
      },
      put: async (_key, content, condition) => {
        conditions.push(condition)
        if (condition.createOnly && cloud) return { ok: false, status: 412 }
        cloud = JSON.parse(content)
        return { ok: true }
      },
    }
  }
  const a = renderer(api(), ['device-a']), b = renderer(api(), ['device-b'])
  assert.equal((await Promise.all([a.sync.runSync(), b.sync.runSync()])).every(result => result.ok), true)
  assert.deepEqual(cloud.playlists.map(item => item.id).sort(), ['device-a', 'device-b'])
  assert.equal(conditions[0].createOnly, true)
  assert.equal(conditions[1].createOnly, true)
})

test('manual overwrite and download share the automatic sync lock; in-flight local edits survive', async () => {
  let release, started
  const gate = new Promise(resolve => { release = resolve })
  const uploading = new Promise(resolve => { started = resolve })
  const r = renderer({
    get: async () => ({ ok: true, status: 404, etag: null, content: null, configId: 'one' }),
    put: async () => { started(); await gate; return { ok: true } },
  })
  const pending = r.sync.runSync()
  await uploading
  assert.equal((await r.sync.forceUpload()).ok, false)
  assert.equal((await r.sync.forceDownload()).ok, false)
  r.storage.savePlaylists([...r.storage.loadPlaylists(), { id: 'new-edit', name: 'New edit', tracks: [], coverUrl: '', updatedAt: '2026-12-02T00:00:00.000Z' }])
  release()
  assert.equal((await pending).ok, true)
  assert.equal(r.storage.loadPlaylists().some(item => item.id === 'new-edit'), true)
})

test('cloud IPC rejects untrusted senders, traversal and old configuration revisions', async t => {
  const c = await cloud(t)
  await c.invoke('configure', input())
  assert.throws(() => c.handlers.get('cloud:get-config')({ senderFrame: { url: 'https://untrusted.test/' } }), /IPC/)
  await assert.rejects(c.invoke('get', '../outside.json'), /无效/)
  const before = await c.invoke('get', 'sync.json')
  await c.invoke('configure', input({ endpoint: 'https://another.test/dav', password: 'another-test-password' }))
  await assert.rejects(c.invoke('put', 'sync.json', '{}', { createOnly: true, configId: before.configId }), /配置已改变/)
  assert.equal(c.requests.filter(request => request.options.method === 'PUT').length, 0)
  await assert.rejects(c.invoke('configure', input({ endpoint: 'https://third.test/', password: '' })), /重新输入/)
})

test('connection checks require real read, write and cleanup permissions rather than HTTP reachability', async t => {
  for (const status of [403, 404, 500]) {
    const c = await cloud(t, async () => new Response(null, { status }))
    await c.invoke('configure', input())
    assert.equal((await c.invoke('test')).ok, false)
  }
  const c = await cloud(t)
  await c.invoke('configure', input())
  assert.equal((await c.invoke('test')).ok, true)
  assert.equal(c.objects.size, 0, 'temporary permission check object is removed')
  const disk = JSON.parse(await fs.readFile(path.join(c.root, 'cloud-sync.json'), 'utf8'))
  assert.ok(disk.password.startsWith('enc:'))
  assert.equal(Object.hasOwn(await c.invoke('get-config'), 'password'), false)
})

test('music uploads preserve bytes, deduplicate by content and restore only verified complete files', async t => {
  const c = await cloud(t)
  await c.invoke('configure', input())
  const directory = path.join(c.root, 'downloads')
  await fs.mkdir(directory)
  const bytes = Buffer.concat([Buffer.from('ID3'), Buffer.alloc(8192, 21)])
  await fs.writeFile(path.join(directory, 'sample.mp3'), bytes)
  const item = { source: 'download', id: 'sample', filename: 'sample.mp3', title: 'Cloud sample', artist: 'Test artist', duration: 10 }
  assert.equal((await c.invoke('upload', [item])).completed, 1)
  assert.equal((await c.invoke('upload', [item])).completed, 1)
  const entries = await c.invoke('list')
  assert.equal(entries.length, 1)
  assert.equal(entries[0].id, digest(bytes))
  assert.equal(c.objects.size, 2, 'one original audio and one manifest')
  const restored = await c.invoke('restore', entries[0].id)
  assert.deepEqual(await fs.readFile(restored.filePath), bytes)
  c.objects.set('/root/bilimusic/' + entries[0].key, Buffer.alloc(bytes.length, 22))
  await assert.rejects(c.invoke('restore', entries[0].id), /校验失败/)
  assert.equal((await fs.readdir(directory)).some(name => name.endsWith('.part')), false)
  assert.equal(c.progress.at(-1).running, false)
})

test('folder provider selects authorized client folders and performs conditional metadata writes', async t => {
  const c = await cloud(t)
  const folder = await c.invoke('select-folder')
  await c.invoke('configure', input({ provider: 'folder', folder, password: '' }))
  assert.equal((await c.invoke('test')).ok, true)
  const first = await c.invoke('put', 'sync.json', '{"first":1}', { createOnly: true })
  assert.equal(first.ok, true)
  assert.equal((await c.invoke('put', 'sync.json', '{"second":2}', { createOnly: true })).status, 412)
  const current = await c.invoke('get', 'sync.json')
  assert.equal(current.content, '{"first":1}')
  assert.equal((await c.invoke('put', 'sync.json', '{"second":2}', { etag: current.etag, configId: current.configId })).ok, true)
  assert.equal(await fs.readFile(path.join(folder, 'bilimusic', 'sync.json'), 'utf8'), '{"second":2}')
  assert.equal((await fs.readdir(path.join(folder, 'bilimusic'))).some(name => /\.lock$|\.part$/.test(name)), false)
})

test('S3 sends SigV4 signed requests with create-only conditions and hashed payloads', async t => {
  const c = await cloud(t)
  await c.invoke('configure', input({ provider: 's3', endpoint: 'https://s3.test', bucket: 'music-bucket', accessKeyId: 'test-access-key', secretAccessKey: 'test-secret-key', password: '' }))
  assert.equal((await c.invoke('put', 'sync.json', '{"data":1}', { createOnly: true })).ok, true)
  const request = c.requests.find(request => request.options.method === 'PUT')
  assert.equal(new URL(request.url).pathname, '/music-bucket/bilimusic/sync.json')
  assert.match(request.options.headers.Authorization, /^AWS4-HMAC-SHA256 Credential=test-access-key\//)
  assert.match(request.options.headers.Authorization, /SignedHeaders=.*if-none-match/)
  assert.equal(request.options.headers['x-amz-content-sha256'], digest('{"data":1}'))
  assert.equal(request.options.headers['If-None-Match'], '*')
  assert.equal(request.options.redirect, 'error')
})

test('cancellation aborts a running upload and configuration cannot redirect an in-flight request', async t => {
  let started, blocking = true
  const reached = new Promise(resolve => { started = resolve })
  const c = await cloud(t, async (_url, options) => {
    if (options.method === 'GET') return new Response(null, { status: 404 })
    if (blocking && options.method === 'MKCOL') {
      started()
      await new Promise((_resolve, reject) => options.signal.addEventListener('abort', () => reject(new DOMException('aborted', 'AbortError')), { once: true }))
    }
    return new Response(null, { status: 201 })
  })
  await c.invoke('configure', input())
  const file = path.join(c.root, 'song.flac')
  await fs.writeFile(file, Buffer.from('test-audio'))
  c.localFiles.set('local-test', file)
  const uploading = c.invoke('upload', [{ source: 'library', id: 'local-test', title: 'Song', artist: 'Artist', duration: 10 }])
  await reached
  await assert.rejects(c.invoke('configure', input({ endpoint: 'https://other.test/' })), /同步进行中/)
  await c.invoke('cancel')
  const result = await uploading
  assert.equal(result.running, false)
  assert.match(result.message, /取消/)
  assert.equal(c.requests.some(request => request.url.includes('other.test')), false)
  blocking = false
  await c.invoke('configure', input({ endpoint: 'https://other.test/' }))
})

test('LRC translations share one timeline and offset tags adjust line times', () => {
  const lyrics = loader({}, { window: {} })('src/services/lyrics.ts')
  const lines = lyrics.parseLrc('[offset:500]\n[00:02.00]Hello\n[00:02.00]你好\n[00:03.00]World')
  assert.equal(lines.length, 2)
  assert.equal(lines[0].time, 1.5)
  assert.equal(lines[0].text, 'Hello')
  assert.equal(lines[0].translation, '你好')
})


test('standard, high quality and lossless select distinct sources and report the actual codec', () => {
  const { selectAudioStream, audioQualityLabel, availableAudioStreams } = loader()('src/utils/audioQuality.ts')
  const low = { id: 30216, bandwidth: 64000, baseUrl: 'low', mimeType: 'audio/mp4', codecs: 'mp4a.40.2' }
  const high = { ...low, id: 30280, bandwidth: 192000, baseUrl: 'high' }
  const flac = { id: 30251, bandwidth: 900000, baseUrl: 'lossless', mimeType: 'audio/flac', codecs: 'fLaC' }
  const audio = availableAudioStreams({ audio: [high, low], flac: { audio: flac } })
  assert.equal(selectAudioStream(audio, '标准').baseUrl, 'low')
  assert.equal(selectAudioStream(audio, '高品质').baseUrl, 'high')
  assert.equal(selectAudioStream(audio, '无损').baseUrl, 'lossless')
  assert.match(audioQualityLabel(high, '无损'), /AAC.*192 kbps.*未提供无损/)
  assert.match(audioQualityLabel(flac, '无损'), /FLAC.*900 kbps/)
  assert.equal(audio[0].baseUrl, 'high', 'selection never mutates the returned sources')
})

test('superseded searches and pages cannot publish results after a new query or cancellation', () => {
  const { latestRequest } = loader()('src/utils/latestRequest.ts')
  const requests = latestRequest()
  const first = requests.next(), page = requests.next(), nextQuery = requests.next()
  assert.equal(requests.current(first), false)
  assert.equal(requests.current(page), false)
  assert.equal(requests.current(nextQuery), true)
  requests.cancel()
  assert.equal(requests.current(nextQuery), false)
})

test('natural song endings respect auto-next independently of queue repeat', () => {
  const { trackEndAction } = loader()('src/utils/playQueue.ts')
  assert.equal(trackEndAction('none', false, 2, 0), 'stop')
  assert.equal(trackEndAction('none', true, 2, 0), 1)
  assert.equal(trackEndAction('none', true, 2, 1), 'stop')
  assert.equal(trackEndAction('all', true, 2, 1), 0)
  assert.equal(trackEndAction('all', false, 2, 1), 'stop')
  assert.equal(trackEndAction('one', false, 2, 1), 'replay')
})

test('full sync uploads originals before publishing path-free playlists; a new device inherits cloud references', async () => {
  const hash = 'a'.repeat(64), events = []
  const entry = { id: hash, key: 'audio/' + hash + '.mp3', filename: 'sample.mp3', title: 'Sample', artist: 'Artist', duration: 10, size: 128, uploadedAt: '2026-12-02T00:00:00.000Z', trackIds: ['sample'] }
  let remote = null, entries = []
  const api = {
    get: async () => ({ ok: true, status: remote ? 200 : 404, etag: remote ? '"v1"' : null, content: remote && JSON.stringify(remote), configId: 'one' }),
    list: async () => entries,
    upload: async items => { events.push('audio'); assert.equal(items[0].filename, 'sample.mp3'); entries = [entry]; return { completed: 1, total: 1, failed: 0, message: 'done' } },
    put: async (_key, text) => { events.push('metadata'); remote = JSON.parse(text); return { ok: true } },
  }
  const track = { id: 'sample', title: 'Sample', artist: 'Artist', bvid: 'BVsample', localAudioUrl: 'bilimusic-audio://local/token', fileKey: 'private-file-key', coverUrl: 'bilimusic-artwork://private-token' }
  const downloaded = { ...track, localFilename: 'sample.mp3', filePath: 'C:/DeviceA/downloads/sample.mp3', downloadedAt: 1 }
  const a = renderer(api, ['playlist-a'], { audio: true, downloads: [downloaded] })
  a.storage.savePlaylists(a.storage.loadPlaylists().map(playlist => ({ ...playlist, tracks: [track] })))
  assert.equal((await a.sync.runSync()).ok, true)
  assert.deepEqual(events, ['audio', 'metadata'])
  const portable = remote.playlists[0].tracks[0]
  assert.equal(portable.cloudId, hash)
  for (const key of ['localAudioUrl', 'fileKey', 'filePath', 'localFilename', 'downloadedAt']) assert.equal(Object.hasOwn(portable, key), false)
  assert.equal(portable.coverUrl, '')
  assert.equal(a.getDownloads()[0].cloudId, hash)
  const b = renderer(api, [])
  assert.equal((await b.sync.forceDownload()).ok, true)
  assert.equal(b.storage.loadPlaylists()[0].tracks[0].cloudId, hash)
  assert.equal(b.getDownloads().length, 0, 'new device need not download the audio to discover its cloud source')
})

test('damaged sync metadata aborts before any original audio is uploaded', async () => {
  let uploaded = 0
  const r = renderer({ get: async () => ({ ok: true, content: '{broken', status: 200, etag: 'v1', configId: 'one' }), upload: async () => { uploaded++; return {} } }, ['local'], { audio: true, downloads: [{ id: 'sample', title: 'Sample', artist: 'Artist', localFilename: 'sample.mp3' }] })
  assert.equal((await r.sync.runSync()).ok, false)
  assert.equal(uploaded, 0)
})

test('a changed connection during cloud-library refresh cannot publish playlist links to a different server', async () => {
  let revision = 'one', puts = 0
  const r = renderer({
    getConfig: async () => ({ configured: true, configId: revision }),
    get: async () => ({ ok: true, status: 404, content: null, etag: null, configId: 'one' }),
    list: async () => { revision = 'two'; return [] },
    put: async () => { puts++; return { ok: true } },
  })
  assert.equal((await r.sync.runSync()).ok, false)
  assert.equal(puts, 0)
})

test('cloud protocol serves byte ranges even when WebDAV ignores Range and invalidates old connection tokens', async t => {
  const c = await cloud(t)
  await c.invoke('configure', input())
  const bytes = Buffer.from('ID3-01234567890123456789')
  await fs.mkdir(path.join(c.root, 'downloads'))
  await fs.writeFile(path.join(c.root, 'downloads', 'range.mp3'), bytes)
  await c.invoke('upload', [{ source: 'download', id: 'range', filename: 'range.mp3', title: 'Range', artist: 'Artist', duration: 10 }])
  const [entry] = await c.invoke('list')
  const url = await c.invoke('audio-url', entry.id)
  const serve = c.protocols.get('bilimusic-cloud-audio')
  const response = await serve(new Request(url, { headers: { Range: 'bytes=5-9' } }))
  assert.equal(response.status, 206)
  assert.equal(response.headers.get('content-range'), 'bytes 5-9/' + bytes.length)
  assert.deepEqual(Buffer.from(await response.arrayBuffer()), bytes.subarray(5, 10))
  const tail = await serve(new Request(url, { headers: { Range: 'bytes=-3' } }))
  assert.deepEqual(Buffer.from(await tail.arrayBuffer()), bytes.subarray(-3))
  assert.equal((await serve(new Request(url, { headers: { Range: 'bytes=999-1000' } }))).status, 416)
  await c.invoke('configure', input({ endpoint: 'https://another.test/' }))
  assert.equal((await serve(new Request(url))).status, 404)
})

test('restoring a cloud original registers it as a downloaded track and emits the local-library refresh event', async () => {
  const hash = 'b'.repeat(64), events = []
  let downloads = []
  const storage = { loadAppSettings: () => ({ downloadDir: 'C:/Downloads' }) }
  const window = { electronAPI: { cloudSync: { restore: async () => ({ filePath: 'C:/Downloads/restored.mp3', filename: 'restored.mp3', size: 128 }) } }, dispatchEvent: event => events.push(event.type) }
  const manager = { getDownloadedTracks: () => downloads, saveDownloadedTracks: value => { downloads = value; window.dispatchEvent(new CustomEvent('bilimusic_downloads_changed')) } }
  const service = loader({ '@/utils/storage': storage, './downloadManager': manager }, { window })('src/services/cloudSync.ts')
  const saved = await service.restoreCloudTrack({ id: hash, key: 'audio/' + hash + '.mp3', filename: 'sample.mp3', title: 'Sample', artist: 'Artist', duration: 10, size: 128, uploadedAt: '2026-12-02T00:00:00.000Z' })
  assert.equal(saved.cloudId, hash)
  assert.equal(downloads[0].localFilename, 'restored.mp3')
  assert.deepEqual(events, ['bilimusic_downloads_changed'])
})
