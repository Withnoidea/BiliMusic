// Two independent Electron profiles and a local WebDAV server; no user files or accounts.
const fs = require('node:fs')
const path = require('node:path')
const http = require('node:http')
const { createHash } = require('node:crypto')
const { spawn, spawnSync } = require('node:child_process')
const { pathToFileURL } = require('node:url')
const assert = require('node:assert/strict')

const root = path.resolve(__dirname, '..')
const packaged = process.argv.includes('--packaged')
const releaseDir = process.argv.find(arg => arg.startsWith('--release-dir='))?.slice(14) || 'release'
const output = path.join(root, 'artifacts', packaged ? 'qa-cloud-portable-packaged' : 'qa-cloud-portable')
const sha = bytes => createHash('sha256').update(bytes).digest('hex')
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
fs.mkdirSync(output, { recursive: true })

async function parent() {
  const source = path.join(output, 'fixture.wav')
  const generated = spawnSync(require('ffmpeg-static'), ['-y', '-hide_banner', '-loglevel', 'error', '-stream_loop', '-1', '-i', path.join(root, 'tests/fixtures/silence.m4a'), '-t', '20', '-c:a', 'pcm_s16le', source], { encoding: 'utf8', windowsHide: true })
  assert.equal(generated.status, 0, generated.stderr)
  const original = fs.readFileSync(source)
  const objects = new Map(), requests = []
  let offline = false
  const server = http.createServer(async (req, res) => {
    try {
      if (req.url === '/__qa/offline') { offline = true; res.writeHead(200); res.end(); return }
      if (offline) { res.writeHead(503); res.end(); return }
      assert.equal(req.headers.authorization, 'Basic ' + Buffer.from('qa-user:qa-password').toString('base64'))
      const key = decodeURIComponent(req.url)
      requests.push({ method: req.method, key, range: req.headers.range || null })
      const old = objects.get(key)
      const etag = old ? '"' + sha(old) + '"' : null
      if (req.method === 'MKCOL') { res.writeHead(201); res.end(); return }
      if (req.method === 'PUT') {
        if (req.headers['if-none-match'] === '*' && old || req.headers['if-match'] && req.headers['if-match'] !== etag) { res.writeHead(412); res.end(); return }
        const chunks = []
        for await (const chunk of req) chunks.push(chunk)
        const body = Buffer.concat(chunks)
        objects.set(key, body)
        res.writeHead(201, { ETag: '"' + sha(body) + '"' }); res.end(); return
      }
      if (req.method === 'DELETE') { objects.delete(key); res.writeHead(204); res.end(); return }
      if (!old) { res.writeHead(404); res.end(); return }
      let start = 0, end = old.length - 1
      const range = req.headers.range?.match(/^bytes=(\d*)-(\d*)$/)
      if (range) {
        if (range[1]) { start = Number(range[1]); if (range[2]) end = Math.min(end, Number(range[2])) }
        else start = Math.max(0, old.length - Number(range[2]))
        if (start > end) { res.writeHead(416, { 'Content-Range': 'bytes */' + old.length }); res.end(); return }
      }
      const headers = { ETag: etag, 'Accept-Ranges': 'bytes', 'Content-Length': end - start + 1, 'Content-Type': key.endsWith('.json') ? 'application/json' : 'audio/wav' }
      if (range) headers['Content-Range'] = `bytes ${start}-${end}/${old.length}`
      res.writeHead(range ? 206 : 200, headers)
      res.end(req.method === 'HEAD' ? undefined : old.subarray(start, end + 1))
    } catch (error) { res.writeHead(500); res.end(String(error)) }
  })
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve))
  const endpoint = 'http://127.0.0.1:' + server.address().port
  const reports = []
  try {
    for (const device of ['A', 'B']) {
      const profile = fs.mkdtempSync(path.join(output, 'profile-' + device + '-'))
      const args = [__filename, '--device=' + device, '--profile=' + profile, '--endpoint=' + endpoint, '--source=' + source, '--release-dir=' + releaseDir, ...(packaged ? ['--packaged'] : [])]
      await new Promise((resolve, reject) => {
        const child = spawn(require('electron'), args, { cwd: root, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] })
        const log = fs.createWriteStream(path.join(output, 'device-' + device + '.log'))
        child.stdout.on('data', data => log.write(data)); child.stderr.on('data', data => log.write(data))
        const timeout = setTimeout(() => { child.kill(); reject(new Error('Device ' + device + ' timed out')) }, 120000)
        child.on('error', error => { clearTimeout(timeout); log.end(); reject(error) })
        child.on('exit', code => { clearTimeout(timeout); log.end(); code === 0 ? resolve() : reject(new Error('Device ' + device + ' failed; see its log')) })
      })
      reports.push(JSON.parse(fs.readFileSync(path.join(output, 'device-' + device + '.json'), 'utf8')))
      if (device === 'A') {
        const manifest = JSON.parse(objects.get('/dav/bilimusic/library.json'))
        const entry = manifest.entries[0]
        assert.equal(entry.id, sha(original))
        assert.deepEqual(objects.get('/dav/bilimusic/' + entry.key), original)
        const metadata = JSON.parse(objects.get('/dav/bilimusic/sync.json'))
        const track = metadata.playlists[0].tracks[0]
        assert.equal(track.cloudId, entry.id)
        for (const field of ['filePath', 'localFilename', 'localAudioUrl', 'fileKey']) assert.equal(track[field], undefined)
      }
    }
    assert.ok(requests.some(req => req.key.includes('/audio/') && req.range), 'cloud playback actually requested byte ranges')
    const result = { passed: true, packaged, testedAt: new Date().toISOString(), appVersion: require('../package.json').version, originalBytes: original.length, originalSha256: sha(original), devices: reports, requests: requests.length, checks: ['A full-sync button uploads downloaded original bytes and playlist together', 'path-free playlist and content association on a separate B profile', 'B playlist cloud streaming, decoded playback, seek and HTTP byte ranges', 'B offline-save registers a download and immediately refreshes local music', 'B plays local original with cloud server unavailable', 'network byte progress observed'] }
    if (packaged) result.testedAsarSha256 = sha(fs.readFileSync(path.join(root, releaseDir, 'win-unpacked/resources/app.asar')))
    fs.writeFileSync(path.join(output, 'smoke-result.json'), JSON.stringify(result, null, 2))
    console.log(JSON.stringify(result, null, 2))
  } finally { server.closeAllConnections(); await new Promise(resolve => server.close(resolve)) }
}

async function worker() {
  const { app, BrowserWindow, net, session } = require('electron')
  const option = name => process.argv.find(arg => arg.startsWith('--' + name + '='))?.slice(name.length + 3)
  const device = option('device'), profile = option('profile'), endpoint = option('endpoint')
  const userData = path.join(profile, 'bilimusic')
  fs.mkdirSync(userData, { recursive: true })
  app.setPath('appData', profile)
  app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required')
  const archive = path.join(root, releaseDir, 'win-unpacked/resources/app.asar')
  app.getVersion = () => JSON.parse(fs.readFileSync(packaged ? path.join(archive, 'package.json') : path.join(root, 'package.json'), 'utf8')).version
  const originalFetch = net.fetch.bind(net)
  net.fetch = async (url, options) => !/^https?:/.test(String(url)) || String(url).startsWith(endpoint) ? originalFetch(url, options) : new Response(null, { status: 404 })
  app.whenReady().then(() => { session.fromPartition('persist:bili-auth').fetch = async () => Response.json({ code: 0, data: { isLogin: false, list: [], result: [], archives: [], numPages: 0 } }) })
  let window
  const failures = []
  const waitFor = async (callback, label) => {
    const deadline = Date.now() + 25000
    while (Date.now() < deadline) { if (await callback()) return; await sleep(80) }
    throw new Error('Timed out: ' + label)
  }
  try {
    await import(pathToFileURL(packaged ? path.join(archive, 'dist-electron/main.js') : path.join(root, 'dist-electron/main.js')).href)
    await app.whenReady()
    await waitFor(() => BrowserWindow.getAllWindows().some(win => win.webContents.getURL().startsWith('app://local/')), 'main window')
    window = BrowserWindow.getAllWindows().find(win => win.webContents.getURL().startsWith('app://local/'))
    window.webContents.on('console-message', event => { if (event.level === 'error' && !event.message.includes('Error invoking')) failures.push(event.message) })
    const js = code => window.webContents.executeJavaScript(code, true)
    await waitFor(() => js('!!window.electronAPI?.cloudSync'), 'preload')
    await js(`(() => { window.__qaProgress = []; window.electronAPI.cloudSync.onProgress(value => window.__qaProgress.push(value)); const load = HTMLMediaElement.prototype.load; HTMLMediaElement.prototype.load = function() { window.__qaAudio = this; return load.call(this) } })()`)
    if (device === 'A') {
      const filename = 'Portable Fixture - QA.wav'
      const directory = path.join(userData, 'downloads')
      fs.mkdirSync(directory, { recursive: true })
      fs.copyFileSync(option('source'), path.join(directory, filename))
      const track = { id: 'qa-portable-track', title: 'Portable Fixture', artist: 'QA', album: 'Cross-device test', duration: 20, coverUrl: '', videoUrl: '', bvid: '', playCount: 0, isLiked: true, isLocal: true, audioFormat: 'WAV', filePath: path.join(directory, filename), localFilename: filename, fileSize: fs.statSync(option('source')).size, downloadedAt: Date.now() }
      const timestamp = new Date().toISOString()
      const playlist = { id: 'qa-portable-playlist', name: 'Portable Playlist', tracks: [track], createdAt: timestamp, updatedAt: timestamp, coverUrl: '' }
      await js(`localStorage.setItem('bilimusic_downloaded_tracks', ${JSON.stringify(JSON.stringify([track]))}); localStorage.setItem('bilimusic_playlists', ${JSON.stringify(JSON.stringify([playlist]))}); localStorage.setItem('bilimusic_favorites', ${JSON.stringify(JSON.stringify([track]))})`)
    } else assert.equal(await js('localStorage.getItem("bilimusic_downloaded_tracks")'), null)
    const config = { provider: 'webdav', endpoint: endpoint + '/dav', username: 'qa-user', password: 'qa-password', bucket: '', region: 'us-east-1', accessKeyId: '', secretAccessKey: '', folder: '' }
    await js('window.electronAPI.cloudSync.configure(' + JSON.stringify(config) + ')')
    await js('location.hash = "/settings?section=cloud"')
    const syncButton = `[...document.querySelectorAll('button')].find(button => button.textContent.trim() === '同步歌单与原音频')`
    await waitFor(() => js(`Boolean(${syncButton} && !${syncButton}.disabled)`), 'full-sync button')
    await js(syncButton + '.click()')
    await waitFor(() => js('!!localStorage.getItem("bilimusic_last_sync")'), 'full sync finished')
    const playlists = await js('JSON.parse(localStorage.getItem("bilimusic_playlists"))')
    assert.equal(playlists[0].tracks[0].cloudId, sha(fs.readFileSync(option('source'))))
    const report = { device, passed: true, syncedPlaylist: playlists[0].name }
    if (device === 'A') {
      const progress = await js('window.__qaProgress')
      assert.ok(progress.some(value => value.bytes > 0))
      report.progressEvents = progress.length
    } else {
      assert.equal(playlists[0].tracks[0].filePath, undefined)
      assert.equal(await js('localStorage.getItem("bilimusic_downloaded_tracks")'), null)
      await js('location.hash="/playlists/qa-portable-playlist"')
      await waitFor(() => js('!!document.querySelector(".am-track-row__cover button")'), 'synced playlist')
      await js('document.querySelector(".am-track-row__cover button").click()')
      await waitFor(() => js('!!document.querySelector(".cloud-audio-badge") && window.__qaAudio?.readyState >= 3 && !window.__qaAudio.paused && window.__qaAudio.currentTime > 0'), 'decoded cloud playback')
      await js('window.__qaAudio.currentTime=9')
      await waitFor(() => js('window.__qaAudio.currentTime >= 9 && !window.__qaAudio.seeking'), 'cloud seek')
      report.cloudAudio = await js('({source:window.__qaAudio.src,duration:window.__qaAudio.duration,time:window.__qaAudio.currentTime})')
      await js('location.hash="/local-music?view=cloud"')
      await waitFor(() => js('!!document.querySelector(".cloud-music__row")'), 'cloud library')
      await js(`[...document.querySelectorAll('.cloud-music__row button')].find(button => button.textContent.trim() === '离线保存').click()`)
      await waitFor(() => js('JSON.parse(localStorage.getItem("bilimusic_downloaded_tracks") || "[]").length===1'), 'restored download registration')
      const restored = await js('JSON.parse(localStorage.getItem("bilimusic_downloaded_tracks"))[0]')
      assert.equal(sha(fs.readFileSync(restored.filePath)), sha(fs.readFileSync(option('source'))))
      assert.ok(restored.filePath.startsWith(userData))
      await waitFor(() => js('!![...document.querySelectorAll("button")].find(button => button.textContent.includes("立即播放："))'), 'restore action')
      await js('location.hash="/local-music"')
      await waitFor(() => js('document.querySelectorAll(".local-library .am-track-row").length===1'), 'automatic local library refresh')
      fs.writeFileSync(path.join(output, 'device-B-offline-library.png'), (await window.webContents.capturePage()).toPNG())
      await originalFetch(endpoint + '/__qa/offline', { method: 'POST' })
      await js('document.querySelector(".am-track-row__cover button").click()')
      await waitFor(() => js('window.__qaAudio?.src.startsWith("bilimusic-audio:") && !!document.querySelector(".local-audio-badge:not(.cloud-audio-badge)") && !window.__qaAudio.paused && window.__qaAudio.currentTime > 0'), 'offline local playback')
      report.offlineAudio = await js('({source:window.__qaAudio.src,duration:window.__qaAudio.duration,time:window.__qaAudio.currentTime})')
      report.restoredBytes = restored.fileSize
      const altered = fs.readFileSync(restored.filePath)
      altered[altered.length - 1] ^= 1
      fs.writeFileSync(restored.filePath, altered)
      assert.equal(await js(`window.electronAPI.biliApi.localAudio(${JSON.stringify(restored.localFilename)},${JSON.stringify(path.dirname(restored.filePath))},${restored.fileSize})`), null, 'restored originals keep SHA-256 integrity enforcement')
      report.tamperedCopyRejected = true
    }
    assert.deepEqual(failures, [])
    fs.writeFileSync(path.join(output, 'device-' + device + '.json'), JSON.stringify(report, null, 2))
    fs.writeFileSync(path.join(output, 'device-' + device + '-error.txt'), '')
    console.log(JSON.stringify(report))
    app.exit(0)
  } catch (error) {
    fs.writeFileSync(path.join(output, 'device-' + device + '-error.txt'), error.stack + '\n' + failures.join('\n'))
    if (window) fs.writeFileSync(path.join(output, 'device-' + device + '-failure.png'), (await window.webContents.capturePage()).toPNG())
    console.error(error)
    app.exit(1)
  }
}

if (process.versions.electron) void worker()
else parent().catch(error => { console.error(error); process.exitCode = 1 })
