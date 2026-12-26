// Run with: electron scripts/smoke-audio-transport.cjs
// Verify real Chromium redirects, response streams, and custom protocol requests offline.
const { app, protocol, net, session } = require('electron')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require('typescript')
const output = path.resolve(__dirname, '../artifacts/qa-audio-transport')
fs.mkdirSync(output, { recursive: true })
app.setPath('userData', fs.mkdtempSync(path.join(output, 'profile-')))
protocol.registerSchemesAsPrivileged(['bilimusic-stream', 'bilimusic-audio'].map(scheme => ({
  scheme, privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true },
})))

const handlers = new Map()
const ipcMain = { handle: (name, handler) => handlers.set(name, handler) }
const event = { senderFrame: { url: 'app://local/index.html' }, sender: { isDestroyed: () => false, send() {} } }
const invoke = (method, ...args) => handlers.get('bili:' + method)(event, ...args)
const fetch = net.fetch.bind(net)

function load(name) {
  const filename = path.resolve(__dirname, '../electron', name + '.ts')
  const { outputText } = ts.transpileModule(fs.readFileSync(filename, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true },
  })
  const exports = {}
  const localRequire = id => id === 'electron' ? { app, protocol, ipcMain, net: { request: net.request } }
    : id.startsWith('.') ? load(id) : require(id)
  vm.compileFunction(outputText, ['exports', 'require'], { filename })(exports, localRequire)
  return exports
}

app.whenReady().then(async () => {
  const { origin, attempts, requests, silent } = await require('./fixtures/audio-cdn.cjs')()
  await session.defaultSession.cookies.set({ url: origin, name: 'fixture', value: 'private' })
  load('downloads').registerDownloadHandlers()
  const host = 'https://test.bilivideo.com'
  const sources = [host + '/blocked', host + '/unavailable', host + '/redirect']
  const token = await invoke('streamAudio', sources)
  const response = await fetch(token, { headers: { Range: 'bytes=8-47' } })
  if (response.status !== 206) console.error(attempts, requests)
  assert.equal(response.status, 206)
  assert.equal(response.headers.get('content-range'), 'bytes 8-47/' + silent.length)
  assert.deepEqual(Buffer.from(await response.arrayBuffer()), silent.subarray(8, 48))
  assert.deepEqual(requests.map(r => r.path), ['/blocked', '/unavailable', '/redirect', '/silent.m4a'])
  assert.ok(requests.every(r => r.range === 'bytes=8-47'))

  const seek = await fetch(token, { headers: { Range: 'bytes=64-' } })
  assert.deepEqual(Buffer.from(await seek.arrayBuffer()), silent.subarray(64))
  assert.deepEqual(requests.slice(4).map(r => r.path), ['/redirect', '/silent.m4a'])
  const blocked = await fetch(await invoke('streamAudio', host + '/blocked'))
  assert.equal(blocked.status, 502)
  const saved = await invoke('downloadAudio', sources, 'test.m4a')
  assert.deepEqual(fs.readFileSync(saved.filePath), silent)
  assert.deepEqual(requests.slice(-4).map(r => r.path), ['/blocked', '/unavailable', '/redirect', '/silent.m4a'])
  assert.ok(requests.every(r => !r.cookie))
  assert.ok(requests.every(r => r.referer === origin + '/' && r.accept.includes('audio/')))
  assert.ok(!attempts.includes('untrusted.invalid'))
  console.log('AUDIO TRANSPORT PASS', process.versions.electron, requests.length, 'local requests')
}).then(() => app.exit(0)).catch(error => { console.error(error); app.exit(1) })
