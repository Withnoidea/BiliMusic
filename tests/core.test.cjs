const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const path = require('node:path')
const os = require('node:os')
const vm = require('node:vm')
const ts = require('typescript')
const { readFileSync } = require('node:fs')
const electronRequest = require('./fixtures/electronRequest.cjs')
function load(file, mocks = {}) {
  const source = ts.transpileModule(readFileSync(path.resolve(file), 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true } }).outputText
  const exports = {}
  const context = { exports, require: name => mocks[name] || (name.startsWith('@/') ? load(path.resolve('src', name.slice(2) + '.ts'), mocks) : name.startsWith('.') ? load(path.resolve(path.dirname(file), name + '.ts'), mocks) : require(name)), console, Buffer, URL, Headers, Response, AbortController, AbortSignal, DOMException, performance, setTimeout, clearTimeout, setInterval, clearInterval, process, ...mocks.globals }
  vm.runInNewContext(source, context, { filename: file })
  return exports
}
const trusted = { senderFrame: { url: 'app://local/index.html' }, sender: { isDestroyed: () => false, send() {} } }

test('path boundaries, trusted IPC and CDN allowlist', async () => {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-security-'))
  const security = load('electron/security.ts', { electron: { app: { getPath: () => root } } })
  assert.doesNotThrow(() => security.assertTrustedSender(trusted))
  assert.throws(() => security.assertTrustedSender({ senderFrame: { url: 'https://evil.example' } }))
  for (const name of ['../bad.m4a', 'a\\b.m4a', 'c:evil.m4a', 'CON.m4a', 'song.exe', 'bad\0.m4a']) assert.throws(() => security.validateAudioFilename(name))
  for (const url of ['http://evil.example/a', 'https://a.bilivideo.com.evil.test/a', 'https://127.0.0.1/a', 'file:///secret', 'https://user:pass@a.bilivideo.com/a']) assert.throws(() => security.validateAudioUrl(url))
  assert.equal(security.validateAudioUrl('https://cn-test.bilivideo.com/audio'), 'https://cn-test.bilivideo.com/audio')
  assert.equal(security.validateAudioUrl('http://upos-sz-mirrorali.bilivideo.com/audio'), 'https://upos-sz-mirrorali.bilivideo.com/audio')
  assert.equal(security.validateAudioUrl('https://bilivideo.com/audio'), 'https://bilivideo.com/audio')
  assert.equal(security.validateAudioUrl('https://xy211x154x242x12xy.mcdn.bilivideo.cn:8082/audio'), 'https://xy211x154x242x12xy.mcdn.bilivideo.cn:8082/audio')
  assert.equal(security.validateAudioUrl('https://xy211x154x242x12xy.mcdn.bilivideo.cn:4483/audio'), 'https://xy211x154x242x12xy.mcdn.bilivideo.cn:4483/audio')
  assert.throws(() => security.validateAudioUrl('https://upos-sz-mirrorali.bilivideo.com:9999/audio'))
  const defaultDir = await security.downloadDirectory()
  const custom = path.join(root, 'custom')
  await fs.mkdir(custom)
  await assert.rejects(security.downloadDirectory(custom))
  await security.grantDirectory(custom)
  assert.equal(await security.downloadDirectory(custom), await fs.realpath(custom))
  assert.equal(security.isWithin(defaultDir, path.join(defaultDir, 'a')), true)
  assert.equal(security.isWithin(defaultDir, defaultDir + '-other'), false)
  assert.equal(security.isWithin(defaultDir, path.join(defaultDir, '..', 'secret')), false)
  // Cleanup only the mkdtemp-created test directory.
  assert.ok(root.startsWith(path.join(os.tmpdir(), 'bilimusic-security-')))
  await fs.rm(root, { recursive: true })
})

test('streaming download, range playback, integrity checks and bounded concurrency', async () => {
  const root = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-download-'))
  const handlers = new Map(), protocols = new Map(), progress = []
  const body = Buffer.concat([Buffer.from([0,0,0,24]), Buffer.from('ftypM4A '), Buffer.alloc(4096, 7)])
  let network = 0, peak = 0, calls = 0
  let startSlowRequest
  const slowRequestStarted = new Promise(resolve => { startSlowRequest = resolve })
  const requests = []
  const electron = { app: { getPath: () => root }, ipcMain: { handle: (name, callback) => handlers.set(name, callback) }, protocol: { handle: (name, callback) => protocols.set(name, callback) }, net: { request: electronRequest(async (url, options = {}) => {
    requests.push({ url, options })
    calls++
    if (url.includes('/segment')) return new Response(body, { status: 206, headers: {
      'content-range': 'bytes 0-' + (body.length - 1) + '/' + (body.length + 100), 'content-length': String(body.length),
    } })
    if (url.includes('/full-range')) return new Response(body, { status: 206, headers: {
      'content-range': 'bytes 0-' + (body.length - 1) + '/' + body.length, 'content-type': 'audio/mp4',
    } })
    if (url.includes('/redirect')) return new Response(null, { status: 302, headers: { location: 'https://evil.example/private' } })
    if (url.includes('/slow')) {
      startSlowRequest()
      return new Promise((_resolve, reject) => options.signal.addEventListener('abort', () => reject(new DOMException('aborted', 'AbortError')), { once: true }))
    }
    network++; peak = Math.max(peak, network)
    await new Promise(resolve => setTimeout(resolve, 20))
    network--
    return new Response(body, { headers: { 'content-length': String(url.includes('/truncated') ? body.length + 2 : body.length), 'content-type': 'audio/mp4' } })
  }) } }
  const security = load('electron/security.ts', { electron })
  load('electron/downloads.ts', { electron, './security': security, './transcode': load('electron/transcode.ts', { electron }) }).registerDownloadHandlers()
  const event = { ...trusted, sender: { isDestroyed: () => false, send: (_name, data) => progress.push(data) } }
  const invoke = (name, ...args) => handlers.get('bili:' + name)(event, ...args)
  const result = await invoke('downloadAudio', 'http://test.bilivideo.com/a', 'track.m4a')
  assert.equal(requests[0].url, 'https://test.bilivideo.com/a')
  assert.equal(result.size, body.length)
  assert.equal(progress.at(-1).percent, 100)
  const local = await invoke('localAudio', 'track.m4a', undefined, body.length)
  assert.ok(local.startsWith('bilimusic-audio://local/'))
  const beforePlayback = calls
  const response = await protocols.get('bilimusic-audio')(new Request(local, { headers: { range: 'bytes=20-29' } }))
  assert.equal(response.status, 206)
  assert.equal(response.headers.get('content-range'), `bytes 20-29/${body.length}`)
  assert.deepEqual(Buffer.from(await response.arrayBuffer()), body.subarray(20, 30))
  assert.equal(calls, beforePlayback, 'local playback must make no network request')
  const streamUrl = await invoke('streamAudio', 'http://test.bilivideo.com/stream')
  assert.ok(streamUrl.startsWith('bilimusic-stream://remote/'))
  const streamed = await protocols.get('bilimusic-stream')(new Request(streamUrl, { headers: { range: 'bytes=10-19' } }))
  assert.equal(streamed.status, 200)
  assert.equal(requests.at(-1).url, 'https://test.bilivideo.com/stream')
  assert.equal(requests.at(-1).options.headers.Referer, 'https://www.bilibili.com')
  assert.equal(requests.at(-1).options.headers.Range, 'bytes=10-19')
  assert.deepEqual(Buffer.from(await streamed.arrayBuffer()), body)
  const rejectedUrl = await invoke('streamAudio', 'https://test.bilivideo.com/redirect')
  const rejectedStream = await protocols.get('bilimusic-stream')(new Request(rejectedUrl))
  assert.equal(rejectedStream.status, 502, 'stream redirects cannot escape the trusted CDN allowlist')
  const invalid = await protocols.get('bilimusic-audio')(new Request(local, { headers: { range: 'bytes=999999-' } }))
  assert.equal(invalid.status, 416)
  await fs.writeFile(result.filePath, Buffer.alloc(body.length, 8))
  assert.equal(await invoke('localAudio', 'track.m4a'), null, 'same-size corruption must be rejected')
  await assert.rejects(invoke('downloadAudio', 'https://test.bilivideo.com/truncated', 'partial.m4a'))
  await assert.rejects(invoke('downloadAudio', 'https://test.bilivideo.com/segment', 'segment.m4a'), /未完整/)
  assert.equal((await fs.readdir(path.dirname(result.filePath))).some(name => name.endsWith('.part')), false)
  await assert.rejects(invoke('downloadAudio', 'https://test.bilivideo.com/redirect', 'redirect.m4a'))
  const recovered = await invoke('downloadAudio', ['https://test.bilivideo.com/truncated', 'https://test.bilivideo.com/full-range'], 'recovered.m4a')
  assert.deepEqual(await fs.readFile(recovered.filePath), body, 'a fresh download replaces the truncated partial file')
  const cancelled = invoke('downloadAudio', ['https://test.bilivideo.com/slow', 'https://test.bilivideo.com/a'], 'cancelled.m4a')
  await slowRequestStarted
  assert.equal(await invoke('cancelDownloadAudio', 'cancelled.m4a'), true)
  await assert.rejects(cancelled, /取消/)
  assert.ok(requests.at(-1).url.endsWith('/slow'), 'cancelling stops the entire group of candidates')
  assert.equal(await invoke('cancelDownloadAudio', 'cancelled.m4a'), false)
  assert.equal((await fs.readdir(path.dirname(result.filePath))).some(name => name.includes('cancelled.m4a') || name.endsWith('.part')), false)
  await Promise.all([1,2,3,4,5].map(i => invoke('downloadAudio', 'https://test.bilivideo.com/a', `queue-${i}.m4a`)))
  assert.ok(peak <= 2)
  assert.equal(await invoke('localAudio', 'missing.m4a'), null)
  assert.ok(root.startsWith(path.join(os.tmpdir(), 'bilimusic-download-')))
  await fs.rm(root, { recursive: true })
})

test('audio redirects and CDN failover preserve ranges without sharing credentials or disclosing signed URLs', async () => {
  const handlers = new Map(), protocols = new Map(), requests = [], diagnostics = []
  const host = 'https://test.bilivideo.com'
  const electron = {
    ipcMain: { handle: (name, fn) => handlers.set(name, fn) },
    protocol: { handle: (name, fn) => protocols.set(name, fn) },
    net: { request: electronRequest(async (url, options) => {
      const uri = new URL(url)
      requests.push(options)
      if (uri.pathname === '/blocked') return new Response(null, { status: 302, headers: { location: 'https://untrusted.example/private' } })
      if (uri.pathname === '/offline') throw new Error('network error: ' + url)
      if (uri.pathname === '/forbidden') return new Response('blocked', { status: 403 })
      if (uri.pathname === '/html') return new Response('invalid')
      if (uri.pathname === '/loop') return new Response(null, { status: 301, headers: { location: '/loop' } })
      if (uri.pathname === '/redirect') return new Response(null, { status: 302, headers: { location: 'http://backup.bilivideo.cn/audio' } })
      return new Response(options.method === 'HEAD' ? null : Buffer.from([1, 2]), { status: 206, headers: {
        'content-type': 'audio/mp4', 'content-range': 'bytes 1-2/100', 'content-length': '2', 'set-cookie': 'private', 'x-private': 'hidden',
      } })
    }) },
  }
  load('electron/downloads.ts', { electron, './playbackDiagnostics': { logPlaybackDiagnostic: e => diagnostics.push(e) } }).registerDownloadHandlers()
  const stream = value => handlers.get('bili:streamAudio')(trusted, value)
  const read = (url, method = 'GET') => protocols.get('bilimusic-stream')(new Request(url, { method, headers: { range: 'bytes=1-2' } }))
  await assert.rejects(stream([]))
  await assert.rejects(stream(Array(9).fill(host)))
  await assert.rejects(stream(['https://evil.example/no']))
  const url = await stream(['https://untrusted.example/ignored', host + '/blocked', host + '/blocked', host + '/offline?credential=secret', host + '/forbidden', host + '/html', host + '/redirect'])
  const response = await read(url)
  assert.equal(response.status, 206)
  assert.equal(response.headers.get('content-range'), 'bytes 1-2/100')
  assert.equal(response.headers.get('set-cookie'), null)
  assert.equal(response.headers.get('x-private'), null)
  assert.deepEqual([...new Uint8Array(await response.arrayBuffer())], [1, 2])
  assert.deepEqual(requests.map(req => req.url), [host + '/blocked', host + '/offline?credential=secret', host + '/forbidden', host + '/html', host + '/redirect', 'https://backup.bilivideo.cn/audio'])
  for (const options of requests) {
    assert.equal(options.credentials, 'omit')
    assert.equal(options.useSessionCookies, false)
    assert.equal(options.redirect, 'manual')
    assert.equal(options.headers.Range, 'bytes=1-2')
    assert.equal(options.headers.Referer, 'https://www.bilibili.com')
  }
  assert.deepEqual(diagnostics.map(e => [e.reason, e.status, e.attempt]), [['redirect-blocked', 302, 1], ['network', undefined, 2], ['http', 403, 3], ['invalid-content', 200, 4]])
  assert.doesNotMatch(JSON.stringify(diagnostics), /secret|bilivideo|private/)
  const head = await read(url, 'HEAD')
  assert.equal(head.status, 206)
  assert.equal(head.body, null)
  assert.equal(requests.at(-1).method, 'HEAD')
  assert.equal(requests.length, 8, 'later requests begin with the last working CDN')
  assert.equal((await read(await stream(host + '/loop'))).status, 502)
  assert.equal(diagnostics.at(-1).reason, 'redirect-limit')
  assert.equal(requests.length, 13)
})

test('Electron closing the writable request before a redirect or response still allows playback and downloads', async () => {
  const host = 'https://test.bilivideo.com'
  const route = electronRequest(async url => url === host + '/redirect'
    ? new Response(null, { status: 302, headers: { location: host + '/audio' } })
    : new Response(new Uint8Array([1, 2, 3])))
  const request = options => {
    const req = route(options)
    const end = req.end
    req.end = () => {
      req.emit('finish')
      req.emit('close')
      return end()
    }
    return req
  }
  const { withAudioSource } = load('electron/audioTransport.ts', {
    electron: { net: { request } }, './playbackDiagnostics': { logPlaybackDiagnostic() {} },
  })
  for (const stage of ['stream', 'download']) {
    const options = { stage, signal: new AbortController().signal }
    const result = await withAudioSource([host + '/redirect'], options, res => res.arrayBuffer())
    assert.deepEqual([...new Uint8Array(result)], [1, 2, 3])
  }
})

test('empty, stalled and interrupted sources release their requests and fall through before playback starts', async () => {
  const diagnostics = [], aborted = []
  const electron = { net: { request: electronRequest(async (url, options) => {
    options.signal.addEventListener('abort', () => aborted.push(url))
    if (url === 'empty') return new Response(null)
    if (url === 'stalled') return new Response(new ReadableStream({ start() {} }))
    if (url === 'interrupted') return new Response(new ReadableStream({ start(controller) { controller.error(new Error('interrupted')) } }))
    if (url === 'abort') return new Response(new ReadableStream({ start(controller) { controller.enqueue(new Uint8Array([1])) } }))
    return new Response(new Uint8Array([1, 2]))
  }) } }
  const { withAudioSource } = load('electron/audioTransport.ts', {
    electron, './playbackDiagnostics': { logPlaybackDiagnostic: e => diagnostics.push(e) },
    globals: { setTimeout: fn => setTimeout(fn, 30) },
  })
  const controller = new AbortController()
  const options = { stage: 'stream', signal: controller.signal }
  const result = await withAudioSource(['empty', 'stalled', 'interrupted', 'working'], options, async res => res.arrayBuffer())
  assert.deepEqual([...new Uint8Array(result)], [1, 2])
  assert.deepEqual(diagnostics.map(e => e.reason), ['invalid-content', 'timeout', 'network'])
  assert.deepEqual(aborted, ['empty', 'stalled', 'interrupted'])
  const pending = await withAudioSource(['abort'], options, async res => res)
  const reader = pending.body.getReader()
  await reader.read()
  const read = reader.read()
  controller.abort()
  await assert.rejects(read)
  assert.equal(aborted.at(-1), 'abort')
})

test('login IPC strips credentials and rejects arbitrary endpoints', async () => {
  const handlers = new Map()
  const auth = { cookies: { get: async () => [{ name: 'SESSDATA', value: 'secret-session' }, { name: 'bili_jct', value: 'secret-csrf' }, { name: 'DedeUserID', value: '123' }] }, fetch: async () => new Response(JSON.stringify({ code: 0, data: { isLogin: true, mid: 123, uname: 'Listener', face: 'https://example/avatar', dangerous: 'not-public', wbi_img: {} } })) }
  const security = load('electron/security.ts', { electron: {} })
  const electron = { ipcMain: { handle: (name, callback) => handlers.set(name, callback) }, session: { fromPartition: () => auth } }
  load('electron/biliApi.ts', { electron, './security': security, './downloads': { registerDownloadHandlers() {} } }).registerBiliApiHandlers()
  const status = await handlers.get('bili:getLoginStatus')(trusted)
  assert.equal(JSON.stringify(status), JSON.stringify({ isLogin: true, isLoggedIn: true, uid: '123', uname: 'Listener', face: 'https://example/avatar' }))
  assert.equal(handlers.has('bili:getCookies'), false)
  const nav = await handlers.get('bili:request')(trusted, '/x/web-interface/nav')
  assert.equal(nav.data.dangerous, undefined)
  await assert.rejects(handlers.get('bili:request')(trusted, 'https://evil.test/x/web-interface/nav'))
  assert.throws(() => handlers.get('bili:getLoginStatus')({ senderFrame: { url: 'https://evil.test' } }))
})

test('long audio bookmarks and smooth, cancellable volume envelope', async () => {
  const store = new Map()
  const localStorage = { getItem: key => store.get(key) || null, setItem: (key, value) => store.set(key, value) }
  const playback = load('src/services/playback.ts', { globals: { localStorage } })
  playback.rememberPosition('short', 60, 800)
  assert.equal(playback.savedPosition('short'), 0)
  playback.rememberPosition('long', 432, 1800)
  assert.equal(playback.savedPosition('long'), 432)
  playback.rememberPosition('long', 1795, 1800)
  assert.equal(playback.savedPosition('long'), 0)
  const audio = { volume: 1 }
  const fade = playback.fadeVolume(audio, 0, 150)
  await new Promise(resolve => setTimeout(resolve, 60))
  assert.ok(audio.volume > 0 && audio.volume < 1)
  await playback.fadeVolume(audio, .8, 50)
  await fade
  assert.equal(audio.volume, .8)
})


test('pending playback times out or cancels so CDN refresh cannot hang', async () => {
  const playback = load('src/services/playback.ts')
  const controller = new AbortController()
  const pending = { play: () => new Promise(() => {}) }
  await assert.rejects(playback.startPlayback(pending, controller.signal, 15), /超时/)
  const request = playback.startPlayback(pending, controller.signal)
  controller.abort()
  await assert.rejects(request, { name: 'AbortError' })
  let called = false
  await assert.rejects(playback.startPlayback({ play: () => { called = true; return Promise.resolve() } }, controller.signal), { name: 'AbortError' })
  assert.equal(called, false)
  await playback.startPlayback({ play: () => Promise.resolve() }, new AbortController().signal)
})


test('QR headers persist full cookie values to both stores, survive init, flush, verify nav and logout', async () => {
  const handlers = new Map()
  function store() {
    const values = new Map()
    return { values, flushes: 0, get: async () => [...values.values()],
      set: async cookie => { values.set(cookie.name, cookie) },
      remove: async (_url, name) => values.delete(name),
      async flushStore() { this.flushes++ } }
  }
  const primary = store(), isolated = store()
  let navMode = 'valid'
  let headers = ['SESSDATA=encoded%2Fsecret==; Domain=.bilibili.com; Path=/; HttpOnly; Secure; Max-Age=86400',
    'bili_jct=csrf-value; Expires=Wed, 01 Jan 2031 00:00:00 GMT; Path=/', 'DedeUserID=123; Path=/', 'DedeUserID__ckMd5=checksum; Path=/']
  const auth = { cookies: isolated, fetch: async input => {
    if (input.includes('/poll')) return new Response(JSON.stringify({ code: 0, data: { code: 0, url: '' } }), { headers: headers.map(value => ['set-cookie', value]) })
    if (navMode === 'network') throw new Error('offline')
    if (navMode === 'expired') return Response.json({ code: -101 })
    return Response.json({ code: 0, data: { isLogin: true, mid: 123, uname: 'Listener', face: 'avatar' } })
  } }
  const electron = { ipcMain: { handle: (name, callback) => handlers.set(name, callback) }, session: { defaultSession: { cookies: primary }, fromPartition: () => auth } }
  const api = load('electron/biliApi.ts', { electron, './security': { assertTrustedSender() {} }, './downloads': { registerDownloadHandlers() {} } })
  api.registerBiliApiHandlers()
  const invoke = (name, ...args) => handlers.get('bili:' + name)(trusted, ...args)
  assert.equal((await invoke('qrPoll', 'test')).status, 0)
  for (const cookies of [primary, isolated]) {
    assert.equal(cookies.values.get('SESSDATA').value, 'encoded%2Fsecret==')
    assert.ok(cookies.values.get('SESSDATA').expirationDate > Date.now() / 1000)
    assert.equal(cookies.values.get('bili_jct').expirationDate, Date.parse('2031-01-01') / 1000)
    assert.equal(cookies.values.get('DedeUserID__ckMd5').value, 'checksum')
    assert.equal(cookies.flushes, 1)
  }
  await api.initializeBiliAuth()
  assert.equal(primary.values.get('SESSDATA').value, isolated.values.get('SESSDATA').value)
  assert.equal((await invoke('getLoginStatus')).uname, 'Listener')
  navMode = 'network'
  assert.equal((await invoke('getLoginStatus')).isLogin, true)
  navMode = 'expired'
  assert.equal((await invoke('getLoginStatus')).isLogin, false)
  assert.equal(api.parseSetCookie('SESSDATA=bad; Domain=evil.test'), null)
  await invoke('logout')
  assert.equal(primary.values.size, 0)
  assert.equal(isolated.values.size, 0)
  headers = ['SESSDATA=partial; Path=/']
  const incomplete = await invoke('qrPoll', 'partial')
  assert.equal(incomplete.confirmed, true)
  assert.equal(incomplete.retryable, true)
  assert.equal(incomplete.status, -2)
})

test('duration conversion and video-detail fallback avoid fabricated durations', async () => {
  const duration = load('src/utils/duration.ts')
  assert.equal(duration.parseDuration('03:45'), 225)
  assert.equal(duration.parseDuration('1:02:03'), 3723)
  assert.equal(duration.parseDuration(196), 196)
  assert.equal(duration.parseDuration(undefined, 'bad', 0, '04:01'), 241)
  assert.equal(duration.parseDuration(NaN, Infinity, '-10'), 0)
  let details = 0, active = 0, peak = 0
  const renderer = {
    getMusicComprehensiveRank: async () => [
      { bvid: 'metadata', related_archive: { bvid: 'BV1', duration: '03:45' } },
      ...Array.from({ length: 7 }, (_, i) => ({ bvid: 'BV' + (i + 2) })),
    ],
    getVideoDetail: async () => { details++; active++; peak = Math.max(peak, active); await new Promise(r => setTimeout(r, 5)); active--; return { pages: [{ duration: 189 }] } },
  }
  const api = load('src/services/api.ts', { '@/services/bilibiliApi': renderer, '@/utils/duration': duration })
  const songs = await api.getMusicCenterRank()
  assert.equal(songs[0].duration, 225)
  assert.ok(songs.slice(1).every(song => song.duration === 189))
  assert.equal(details, 7)
  assert.ok(peak <= 4)
  await api.getMusicCenterRank()
  assert.equal(details, 7, 'detail durations are cached')
})

test('shuffle visits all songs once and preserves history across metadata updates', () => {
  const { shuffleArray, shuffledFrom, reconcileShuffle } = load('src/utils/playQueue.ts')
  const tracks = Array.from({ length: 30 }, (_, id) => ({ id: String(id), title: String(id) }))
  for (let cycle = 0; cycle < 50; cycle++) {
    const order = shuffledFrom(tracks, '17')
    assert.equal(order[0].id, '17')
    assert.equal(new Set(order.map(t => t.id)).size, tracks.length)
    const updated = reconcileShuffle(order, tracks.map(t => ({ ...t, isLiked: true })), '17')
    assert.equal(updated.map(t => t.id).join(','), order.map(t => t.id).join(','))
    assert.ok(updated.every(t => t.isLiked))
    const next = reconcileShuffle(updated, [...tracks.slice(1), { id: 'new' }], '17')
    assert.equal(next.at(-1).id, 'new')
    assert.ok(next.every(t => t.id !== '0'))
  }
  assert.equal(shuffleArray([1,2,3,4], () => 0).join(','), '2,3,4,1')
  assert.equal(tracks[0].id, '0', 'input remains ordered')
})

test('single play-mode button cycles sequence, list loop, single loop and shuffle', () => {
  const { currentPlayMode, nextPlayMode, PLAY_MODE_LABELS } = load('src/utils/playQueue.ts')
  let state = { repeatMode: 'none', isShuffled: false }
  const visited = []
  for (let i = 0; i < 4; i++) {
    visited.push(currentPlayMode(state.repeatMode, state.isShuffled))
    state = nextPlayMode(state.repeatMode, state.isShuffled)
  }
  assert.deepEqual(visited, ['sequence', 'loop', 'one', 'shuffle'])
  assert.equal(JSON.stringify(state), JSON.stringify({ repeatMode: 'none', isShuffled: false }))
  assert.equal(JSON.stringify(nextPlayMode('all', true)), JSON.stringify({ repeatMode: 'none', isShuffled: false }))
  assert.equal(JSON.stringify(nextPlayMode('one', true)), JSON.stringify({ repeatMode: 'none', isShuffled: false }))
  assert.deepEqual(visited.map(mode => PLAY_MODE_LABELS[mode]), ['顺序播放', '列表循环', '单曲循环', '随机播放'])
})

test('lyric bounds reach all four edges and remain visible on small/negative-origin screens', () => {
  const { clampLyricBounds } = load('electron/lyricGeometry.ts')
  for (const area of [{ x: 0, y: 0, width: 1920, height: 1040 }, { x: -800, y: -400, width: 800, height: 600 }]) {
    const left = clampLyricBounds(-9999, -9999, 900, 100, area)
    assert.equal(left.x - area.x, 4)
    assert.equal(left.y - area.y, 4)
    const right = clampLyricBounds(9999, 9999, 900, 100, area)
    assert.equal(area.x + area.width - right.x - right.width, 4)
    assert.equal(area.y + area.height - right.y - right.height, 4)
  }
})
