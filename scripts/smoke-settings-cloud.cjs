// Real Electron + real local HTTP transfers. Isolated profiles and generated audio only.
const { app, BrowserWindow, dialog, net, session } = require('electron')
const fs = require('node:fs')
const originalFs = require('original-fs')
const path = require('node:path')
const http = require('node:http')
const { createHash, createHmac } = require('node:crypto')
const { spawnSync } = require('node:child_process')
const { pathToFileURL } = require('node:url')
const assert = require('node:assert/strict')

const root = path.resolve(__dirname, '..')
const packaged = process.argv.includes('--packaged')
const inspect = process.argv.includes('--inspect-ui')
if (inspect) process.argv.push('--debug')
const releaseDir = process.argv.find(arg => arg.startsWith('--release-dir='))?.slice('--release-dir='.length) || 'release'
const output = path.resolve(root, process.argv.find(arg => arg.startsWith('--output-dir='))?.slice('--output-dir='.length) || path.join('artifacts', packaged ? 'qa-settings-cloud-packaged' : 'qa-settings-cloud'))
fs.mkdirSync(output, { recursive: true })
const profile = fs.mkdtempSync(path.join(output, 'profile-'))
const userData = path.join(profile, 'bilimusic')
const musicFolder = path.join(profile, "Singer's local music")
const syncFolder = path.join(profile, 'OneDrive')
fs.mkdirSync(userData); fs.mkdirSync(musicFolder); fs.mkdirSync(syncFolder)
app.setPath('appData', profile)
app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required')
const archive = path.join(root, releaseDir, 'win-unpacked/resources/app.asar')
app.getVersion = () => JSON.parse(fs.readFileSync(packaged ? path.join(archive, 'package.json') : path.join(root, 'package.json'), 'utf8')).version
fs.writeFileSync(path.join(userData, 'local-music-folder.json'), JSON.stringify({ folder: musicFolder }))
dialog.showOpenDialog = async () => ({ canceled: false, filePaths: [syncFolder] })
const failures = [], requests = [], objects = new Map()
const sha = value => createHash('sha256').update(value).digest('hex')
const secret = 'local-smoke-secret'
let verifyFailure = ''

function verifyS3(req, body) {
  const auth = req.headers.authorization || ''
  const match = auth.match(/^AWS4-HMAC-SHA256 Credential=([^/]+)\/([^,]+), SignedHeaders=([^,]+), Signature=([a-f0-9]+)$/)
  assert.ok(match, 'S3 signature present')
  assert.equal(req.headers['x-amz-content-sha256'], sha(body), 'signed payload matches the actual received bytes')
  const [day, region] = match[2].split('/')
  const headerNames = match[3].split(';')
  const canonical = [req.method, new URL(req.url, 'http://local.test').pathname, '', headerNames.map(name => name + ':' + String(req.headers[name]).trim().replace(/\s+/g, ' ') + '\n').join(''), match[3], sha(body)].join('\n')
  const hmac = (key, text) => createHmac('sha256', key).update(text).digest()
  const key = hmac(hmac(hmac(hmac('AWS4' + secret, day), region), 's3'), 'aws4_request')
  const signature = createHmac('sha256', key).update(['AWS4-HMAC-SHA256', req.headers['x-amz-date'], match[2], sha(canonical)].join('\n')).digest('hex')
  assert.equal(match[4], signature, 'server independently verifies canonical signature')
}

const server = http.createServer(async (req, res) => {
  try {
    const chunks = []
    for await (const chunk of req) chunks.push(chunk)
    const bytes = Buffer.concat(chunks)
    requests.push({ method: req.method, path: req.url, bytes: bytes.length, signed: req.headers.authorization?.startsWith('AWS4') || false })
    const key = new URL(req.url, 'http://local.test').pathname
    const s3 = key.startsWith('/music-bucket/')
    if (s3) verifyS3(req, bytes)
    else assert.equal(req.headers.authorization, 'Basic ' + Buffer.from('local-user:local-smoke-password').toString('base64'))
    if (req.method === 'MKCOL') { res.writeHead(201); res.end(); return }
    const existing = objects.get(key)
    if (req.method === 'GET') {
      if (!existing) { res.writeHead(404); res.end(); return }
      res.writeHead(200, { 'Content-Length': existing.length, ETag: '"' + sha(existing) + '"' }); res.end(existing); return
    }
    if (req.method === 'DELETE') { objects.delete(key); res.writeHead(204); res.end(); return }
    if (req.method === 'PUT') {
      if ((req.headers['if-none-match'] === '*' && existing) || (req.headers['if-match'] && req.headers['if-match'] !== (existing ? '"' + sha(existing) + '"' : ''))) { res.writeHead(412); res.end(); return }
      objects.set(key, bytes); res.writeHead(201, { ETag: '"' + sha(bytes) + '"' }); res.end(); return
    }
    res.writeHead(405); res.end()
  } catch (error) { verifyFailure = error.stack; res.writeHead(500); res.end('Local test verification failed') }
})
const listening = new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
const originalFetch = net.fetch.bind(net)
net.fetch = async (input, options) => {
  const address = String(input)
  const catalog = require('./fixtures/music-catalog.cjs')(address)
  if (catalog) return catalog
  if (address.startsWith('https://www.oiapi.net/')) return Response.json({ code: 1, data: { items: [] } })
  if (address.startsWith('https://lrclib.net/')) return Response.json([])
  if (address.startsWith('https://github.com/') || address.startsWith('https://api.github.com/')) return new Response(null, { status: 404 })
  return originalFetch(input, options)
}
app.whenReady().then(() => { session.fromPartition('persist:bili-auth').fetch = async () => Response.json({ code: 0, data: { isLogin: false, list: [], result: [], archives: [], numPages: 0 } }) })
app.on('browser-window-created', (_event, window) => {
  window.webContents.on('console-message', event => { if (event.level === 'error' && !event.message.includes('Error invoking')) failures.push(event.message) })
})
const sleep = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds))
async function waitFor(callback, label, timeout = 20000) {
  const deadline = Date.now() + timeout
  while (Date.now() < deadline) { if (await callback()) return; await sleep(80) }
  throw new Error('Timed out: ' + label)
}

async function run() {
  const fixtures = [
    { filename: 'Greyson Chance - lakeshore.flac', title: '12', artist: 'Greyson Chance' },
    { filename: 'Alan Walker, Alex Skrindo - Sky.flac', title: '从前慢', artist: '珊爷' },
    { filename: 'Adele - Hello.mp3', title: 'Hello', artist: 'Adele' },
  ]
  for (const fixture of fixtures) {
    const result = spawnSync(require('ffmpeg-static'), ['-y', '-hide_banner', '-loglevel', 'error', '-i', path.join(root, 'tests/fixtures/silence.m4a'), '-metadata', 'title=' + fixture.title, '-metadata', 'artist=' + fixture.artist, path.join(musicFolder, fixture.filename)], { encoding: 'utf8', windowsHide: true })
    assert.equal(result.status, 0, result.stderr)
  }
  fs.writeFileSync(path.join(musicFolder, 'Alan Walker, Alex Skrindo - Sky.lrc'), '[00:00.00]天空寄来的旋律\n[00:00.00]A melody from the sky\n[00:08.00]沿着光，慢慢前行')
  await listening
  const endpoint = 'http://127.0.0.1:' + server.address().port
  await import(pathToFileURL(packaged ? path.join(archive, 'dist-electron/main.js') : path.join(root, 'dist-electron/main.js')).href)
  await app.whenReady()
  await waitFor(() => BrowserWindow.getAllWindows().some(window => window.webContents.getURL().startsWith('app://local/')), 'main window')
  const window = BrowserWindow.getAllWindows().find(window => window.webContents.getURL().startsWith('app://local/'))
  const js = code => window.webContents.executeJavaScript(code, true)
  const screenshot = async name => { await sleep(450); fs.writeFileSync(path.join(output, name + '.png'), (await window.webContents.capturePage()).toPNG()) }
  await waitFor(() => js(`Boolean(window.electronAPI?.cloudSync && document.querySelector('a[href="#/settings"]'))`), 'cloud bridge')
  window.setSize(1280, 900)
  const library = await js('window.electronAPI.localMusic.list()')
  assert.equal(library.tracks.find(track => track.lyricSearchQuery.includes('Sky')).title, 'Sky')
  assert.equal(library.tracks.find(track => track.lyricSearchQuery.includes('lakeshore')).title, 'lakeshore')
  const namedWithTags = await js('window.electronAPI.localMusic.list("tags")')
  assert.equal(namedWithTags.tracks.some(track => track.title === '从前慢'), true)
  await js('location.hash = "/settings"')
  await waitFor(() => js('!!document.querySelector(".settings-format-note")'), 'settings refactor')
  const section = async id => {
    const labels = { appearance: '外观与播放', downloads: '下载与本地音乐', lyrics: '歌词', cloud: '云同步' }
    await js(`[...document.querySelectorAll('.settings-nav button')].find(button => button.textContent.trim() === ${JSON.stringify(labels[id])}).click()`)
    await sleep(100)
  }
  const checkLayout = async () => {
    const result = await js(`(() => {
      const note = document.querySelector('.settings-format-note')
      const text = note.querySelector('p')
      const panel = note.closest('.settings-panel')
      const a = note.getBoundingClientRect(), b = panel.getBoundingClientRect()
      return { fontSize: parseFloat(getComputedStyle(text).fontSize), font: getComputedStyle(text).fontFamily, noteInside: a.left >= b.left && a.right <= b.right, panelsFit: [...document.querySelectorAll('.settings-panel')].every(item => item.scrollWidth <= item.clientWidth + 1), overflowing: [...document.querySelectorAll('.settings-panel')].filter(item => item.scrollWidth > item.clientWidth + 1).map(item => ({ section: item.closest('section').id, width: item.clientWidth, scroll: item.scrollWidth })), viewportFits: document.documentElement.scrollWidth <= innerWidth }
    })()`)
    assert.ok(result.fontSize >= 12, JSON.stringify(result))
    assert.ok(result.noteInside && result.panelsFit && result.viewportFits, JSON.stringify(result))
    return result
  }
  await section('appearance')
  await screenshot('settings-wide-light')
  await section('downloads')
  const wide = await checkLayout()
  await screenshot('download-format-note')
  await section('appearance')
  await js(`[...document.querySelectorAll('button')].find(button => button.textContent.trim() === '深色').click()`)
  await screenshot('settings-wide-dark')
  await section('lyrics')
  await screenshot('lyric-settings-dark')
  window.setSize(680, 820)
  await sleep(200)
  await section('downloads')
  const narrow = await checkLayout()
  await section('downloads')
  await screenshot('settings-680-dark')
  await section('appearance')
  await js(`[...document.querySelectorAll('button')].find(button => button.textContent.trim() === '浅色').click()`)
  await section('downloads')
  await screenshot('settings-680-light')
  window.setSize(1280, 900)

  const baseConfig = { provider: 'webdav', endpoint: endpoint + '/dav', username: 'local-user', password: 'local-smoke-password', bucket: '', region: 'us-east-1', accessKeyId: '', secretAccessKey: '', folder: '' }
  await js('window.electronAPI.cloudSync.configure(' + JSON.stringify(baseConfig) + ')')
  assert.equal((await js('window.electronAPI.cloudSync.test()')).ok, true)
  const items = library.tracks.map(track => ({ source: 'library', id: track.id, title: track.title, artist: track.artist, album: track.album, duration: track.duration }))
  const uploaded = await js('window.electronAPI.cloudSync.upload(' + JSON.stringify(items) + ')')
  assert.equal(uploaded.completed, 3, uploaded.message)
  assert.equal(uploaded.failed, 0, uploaded.message)
  const remote = await js('window.electronAPI.cloudSync.list()')
  assert.equal(remote.length, 3)
  for (const fixture of fixtures) {
    const bytes = fs.readFileSync(path.join(musicFolder, fixture.filename))
    const entry = remote.find(item => item.id === sha(bytes))
    assert.ok(entry, fixture.filename)
    assert.deepEqual(objects.get('/dav/bilimusic/' + entry.key), bytes)
  }
  assert.equal((await js('window.electronAPI.cloudSync.upload(' + JSON.stringify(items) + ')')).completed, 3)
  assert.equal((await js('window.electronAPI.cloudSync.list()')).length, 3)
  const restored = await js('window.electronAPI.cloudSync.restore(' + JSON.stringify(remote[0].id) + ')')
  assert.equal(sha(fs.readFileSync(restored.filePath)), remote[0].id)
  const prior = await js('window.electronAPI.cloudSync.get("sync.json")')
  assert.equal((await js('window.electronAPI.cloudSync.put("sync.json", "{}", {createOnly:true, configId:' + JSON.stringify(prior.configId) + '})')).ok, true)
  assert.equal((await js('window.electronAPI.cloudSync.put("sync.json", "{}", {createOnly:true})')).status, 412)

  await js('location.hash="/recent"')
  await sleep(100)
  await js('location.hash="/settings"')
  await waitFor(() => js('!!document.querySelector(".cloud-providers")'), 'saved cloud settings')
  await section('cloud')
  await screenshot('cloud-webdav')
  await js('document.querySelector(".cloud-advanced-transfer").open = true')
  await js(`[...document.querySelectorAll('.cloud-subsection__heading button')].find(button => button.textContent.includes('刷新曲库')).click()`)
  await waitFor(() => js('document.querySelectorAll(".cloud-library > div").length === 3'), 'cloud library UI')
  await js('document.querySelector(".cloud-library").scrollIntoView({block:"center"})')
  await screenshot('cloud-library')

  await js('window.electronAPI.cloudSync.configure(' + JSON.stringify({ ...baseConfig, provider: 's3', endpoint, username: '', password: '', bucket: 'music-bucket', accessKeyId: 'local-smoke-access-key', secretAccessKey: secret }) + ')')
  const s3 = await js('window.electronAPI.cloudSync.test()')
  assert.equal(s3.ok, true, s3.message + ' ' + verifyFailure)
  assert.equal((await js('window.electronAPI.cloudSync.upload(' + JSON.stringify([items[0]]) + ')')).completed, 1)
  assert.equal((await js('window.electronAPI.cloudSync.list()')).length, 1)
  const authorized = await js('window.electronAPI.cloudSync.selectFolder()')
  await js('window.electronAPI.cloudSync.configure(' + JSON.stringify({ ...baseConfig, provider: 'folder', endpoint: '', password: '', folder: authorized }) + ')')
  assert.equal((await js('window.electronAPI.cloudSync.test()')).ok, true)
  assert.equal((await js('window.electronAPI.cloudSync.upload(' + JSON.stringify([items[1]]) + ')')).completed, 1)
  const folderEntries = await js('window.electronAPI.cloudSync.list()')
  assert.equal(sha(fs.readFileSync(path.join(syncFolder, 'bilimusic', folderEntries[0].key))), folderEntries[0].id)

  await js('location.hash="/local-music"')
  await waitFor(() => js('document.querySelectorAll(".local-library .am-track-row").length === 3'), 'local library corrected names')
  await screenshot('local-corrected-metadata')
  const report = { passed: true, packaged, releaseDir, appVersion: app.getVersion(), testedAt: new Date().toISOString(), testedAsarSha256: packaged ? sha(originalFs.readFileSync(archive)) : null, wide, narrow, checks: ['numeric and conflicting tags use filename; tag preference remains available', 'download format note typography, containment and responsive controls', '1280 and 680 pixel light/dark settings', 'WebDAV real Basic-auth binary PUT, GET and delete permission probe', 'original FLAC/MP3 bytes and SHA256 content deduplication', 'verified restore without overwriting original files', 'create-only precondition returns 412', 'S3 actual HTTP SigV4 independently verified by local server', 'S3 original binary upload and library manifest', 'authorized cloud client folder writes and exact original bytes', 'cloud library and metadata status rendered'], requestCount: requests.length, errors: failures }
  assert.equal(verifyFailure, '')
  assert.deepEqual(failures, [])
  fs.writeFileSync(path.join(output, 'smoke-result.json'), JSON.stringify(report, null, 2))
  console.log(JSON.stringify(report, null, 2))
  if (inspect) { await js('location.hash="/settings"'); console.log('Inspection CDP: 17689'); return }
  server.close()
  app.exit(0)
}
run().catch(async error => {
  fs.writeFileSync(path.join(output, 'smoke-error.txt'), error.stack + '\n' + failures.join('\n') + '\n' + verifyFailure)
  const window = BrowserWindow.getAllWindows().find(window => window.webContents.getURL().startsWith('app://local/'))
  if (window) { try { fs.writeFileSync(path.join(output, 'failure.png'), (await window.webContents.capturePage()).toPNG()) } catch {} }
  console.error(error)
  if (inspect) { console.log('Inspection after failure, CDP: 17689'); return }
  server.close()
  app.exit(1)
})
