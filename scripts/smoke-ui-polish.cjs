const electron = require('electron')
const { app, BrowserWindow, net, session } = electron
const fs = require('node:fs')
const originalFs = require('original-fs')
const path = require('node:path')
const { spawnSync } = require('node:child_process')
const { pathToFileURL } = require('node:url')
const { createHash } = require('node:crypto')
const assert = require('node:assert/strict')

const root = path.resolve(__dirname, '..')
const baseline = process.argv.includes('--baseline')
const packaged = process.argv.includes('--packaged')
const inspect = process.argv.includes('--inspect-ui')
if (inspect) process.argv.push('--debug')
const releaseDir = process.argv.find(arg => arg.startsWith('--release-dir='))?.slice('--release-dir='.length) || 'release'
const output = path.resolve(root, process.argv.find(arg => arg.startsWith('--output-dir='))?.slice(13) || path.join('artifacts', baseline ? 'qa-ui-polish-baseline' : packaged ? 'qa-ui-polish-packaged' : 'qa-ui-polish'))
fs.mkdirSync(output, { recursive: true })
const profile = fs.mkdtempSync(path.join(output, 'profile-'))
const userData = path.join(profile, 'bilimusic')
const musicFolder = path.join(profile, "Music's collection")
const downloads = path.join(userData, 'downloads')
fs.mkdirSync(userData); fs.mkdirSync(musicFolder); fs.mkdirSync(downloads)
app.setPath('appData', profile)
app.setPath('userData', userData)
const archive = path.join(root, releaseDir, 'win-unpacked/resources/app.asar')
const version = JSON.parse(fs.readFileSync(packaged ? path.join(archive, 'package.json') : path.join(root, 'package.json'), 'utf8')).version
app.getVersion = () => version
fs.writeFileSync(path.join(userData, 'local-music-folder.json'), JSON.stringify({ folder: musicFolder }))
fs.writeFileSync(path.join(userData, 'download-roots.json'), JSON.stringify([musicFolder]))
const failures = []
const fetch = net.fetch.bind(net)
net.fetch = async (url, options) => {
  const catalog = require('./fixtures/music-catalog.cjs')(url)
  if (catalog) return catalog
  if (String(url).startsWith('https://www.oiapi.net/')) return Response.json({ code: 1, data: { items: [] } })
  if (String(url).startsWith('https://lrclib.net/')) return Response.json([])
  if (/^https:\/\/(?:api\.)?github.com\//.test(String(url))) return new Response(null, { status: 404 })
  return fetch(url, options)
}
app.whenReady().then(() => { session.fromPartition('persist:bili-auth').fetch = async input => {
  const pathname = new URL(String(input)).pathname
  return Response.json({ code: 0, data: pathname.endsWith('/generate') ? { url: 'https://passport.bilibili.com/qa', qrcode_key: 'ui-polish-qa' } : pathname.endsWith('/poll') ? { code: 86101 } : { isLogin: false, list: [], result: [], archives: [], numPages: 0 } })
} })
app.on('browser-window-created', (_event, window) => window.webContents.on('console-message', event => { if (event.level === 'error' && !event.message.includes('Error invoking')) failures.push(event.message) }))
const sleep = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds))
async function waitFor(predicate, label, timeout = 15000) {
  const deadline = Date.now() + timeout
  while (Date.now() < deadline) { if (await predicate()) return; await sleep(70) }
  throw new Error('Timed out: ' + label)
}

async function run() {
  const records = []
  for (const fixture of [{ title: 'Folder song', artist: 'Singer', filename: 'Singer - Folder song.mp3', folder: musicFolder }, { title: 'Downloaded song', artist: 'Artist', filename: 'Downloaded song - Artist_BVdownload.mp3', folder: musicFolder, id: 'BVdownload' }, { title: 'Outside song', artist: 'Artist', filename: 'Outside song - Artist_BVoutside.mp3', folder: downloads, id: 'BVoutside' }]) {
    const filePath = path.join(fixture.folder, fixture.filename)
    const result = spawnSync(require('ffmpeg-static'), ['-y', '-hide_banner', '-loglevel', 'error', '-i', path.join(root, 'tests/fixtures/silence.m4a'), '-metadata', 'title=' + fixture.title, '-metadata', 'artist=' + fixture.artist, filePath], { encoding: 'utf8', windowsHide: true })
    assert.equal(result.status, 0, result.stderr)
    if (fixture.id) records.push({ id: fixture.id, bvid: fixture.id, title: fixture.title, artist: fixture.artist, coverUrl: '', duration: 25, videoUrl: '', playCount: 0, isLiked: false, localFilename: fixture.filename, filePath, fileSize: fs.statSync(filePath).size, downloadedAt: Date.now() })
  }
  records.push({ ...records[1], id: 'BVmissing', localFilename: 'missing.mp3', filePath: path.join(downloads, 'missing.mp3') })
  await import(pathToFileURL(packaged ? path.join(archive, 'dist-electron/main.js') : path.join(root, 'dist-electron/main.js')).href)
  await app.whenReady()
  await waitFor(() => BrowserWindow.getAllWindows().some(window => window.webContents.getURL().startsWith('app://local/')), 'main window')
  const window = BrowserWindow.getAllWindows().find(window => window.webContents.getURL().startsWith('app://local/'))
  const js = code => window.webContents.executeJavaScript(code, true)
  const screenshot = async name => { await sleep(250); fs.writeFileSync(path.join(output, name + '.png'), (await window.webContents.capturePage()).toPNG()) }
  await waitFor(() => js('!!document.querySelector(".player-bar")'), 'renderer')
  window.setSize(1280, 900)
  await js(`localStorage.setItem('bilimusic_downloaded_tracks', ${JSON.stringify(JSON.stringify(records))}); localStorage.setItem('bilimusic_favorites', ${JSON.stringify(JSON.stringify([records[1]]))}); window.confirm=()=>{throw new Error('Unexpected native confirmation')}; location.hash='/settings'`)
  await waitFor(() => js('document.querySelectorAll(".settings-nav button").length === 6'), 'settings navigation')
  const metrics = () => js(`(() => { const bar=document.querySelector('.player-bar').getBoundingClientRect(), root=document.getElementById('root').getBoundingClientRect(), main=document.querySelector('main.app-content'); return { viewport:innerHeight, documentHeight:document.scrollingElement.scrollHeight, documentTop:document.scrollingElement.scrollTop, rootTop:root.top, rootHeight:root.height, barBottom:bar.bottom, mainTop:main.scrollTop } })()`)
  await sleep(300)
  const before = await metrics()
  const samples = []
  for (const label of ['账号与数据', '账号与数据', '账号与数据', '关于', '账号与数据', '外观与播放', '账号与数据', '账号与数据']) {
    await js(`[...document.querySelectorAll('.settings-nav button')].find(button => button.textContent.trim()===${JSON.stringify(label)}).click()`)
    await sleep(430)
    samples.push(await metrics())
  }
  await screenshot('settings-repeated-account')
  const popup = BrowserWindow.getAllWindows().find(item => item !== window && item.webContents.getURL().startsWith('data:'))
  await waitFor(() => popup.webContents.executeJavaScript('!!document.querySelector(".menu")'), 'tray menu')
  popup.setPosition(window.getBounds().x + 70, window.getBounds().y + 85)
  popup.setOpacity(1); popup.showInactive()
  await sleep(250)
  const trayImage = await popup.webContents.capturePage()
  fs.writeFileSync(path.join(output, 'tray-corners.png'), trayImage.toPNG())
  const bitmap = trayImage.toBitmap(), dimensions = trayImage.getSize()
  const alphas = [[0, 0], [1, 1], [dimensions.width - 1, 0], [0, dimensions.height - 1], [dimensions.width - 1, dimensions.height - 1]].map(([x, y]) => bitmap[(y * dimensions.width + x) * 4 + 3])
  const trayState = await popup.webContents.executeJavaScript(`(() => { const menu=getComputedStyle(document.querySelector('.menu'));return {shadow:menu.boxShadow,border:menu.borderTopWidth,clip:getComputedStyle(document.body).clipPath} })()`)
  const shadow = popup.hasShadow()
  popup.hide()
  if (baseline) {
    const report = { baseline: true, before, samples, tray: { ...trayState, nativeShadow: shadow, cornerAlpha: alphas } }
    fs.writeFileSync(path.join(output, 'baseline.json'), JSON.stringify(report, null, 2)); console.log(JSON.stringify(report, null, 2)); app.exit(0); return
  }
  for (const sample of samples) {
    assert.ok(Math.abs(sample.rootTop) <= 1, JSON.stringify(sample))
    assert.ok(sample.documentHeight <= sample.viewport + 1, JSON.stringify(sample))
    assert.ok(Math.abs(sample.barBottom - sample.viewport) <= 2, JSON.stringify(sample))
  }
  assert.equal(shadow, false)
  assert.equal(trayState.shadow, 'none')
  assert.equal(trayState.border, '0px')
  assert.ok(alphas.every(value => value === 0), 'transparent corners: ' + alphas.join(','))
  await js('location.hash="/downloads"')
  await waitFor(() => js('location.hash==="#/local-music" && document.querySelectorAll(".am-track-row").length===3'), 'one deduplicated local library')
  assert.equal(await js('document.querySelectorAll(\'a[href="#/downloads"]\').length'), 0)
  assert.equal(await js('[...document.querySelectorAll(".am-track-row")].filter(row=>row.textContent.includes("Downloaded song")).length'), 1)
  await screenshot('unified-local-music')
  await js(`[...document.querySelectorAll('.am-track-row')].find(row=>row.textContent.includes('Outside song')).querySelector('[title="删除本地音轨"]').focus({preventScroll:true}); [...document.querySelectorAll('.am-track-row')].find(row=>row.textContent.includes('Outside song')).querySelector('[title="删除本地音轨"]').click()`)
  await waitFor(() => js('!!document.querySelector("dialog[open]")'), 'styled delete confirmation')
  await screenshot('delete-confirm-light')
  assert.equal(await js('document.activeElement.textContent'), '保留文件')
  window.webContents.sendInputEvent({ type: 'keyDown', keyCode: 'Tab' }); window.webContents.sendInputEvent({ type: 'keyUp', keyCode: 'Tab' })
  assert.equal(await js('!!document.activeElement.closest("dialog")'), true)
  window.webContents.sendInputEvent({ type: 'keyDown', keyCode: 'Escape' }); window.webContents.sendInputEvent({ type: 'keyUp', keyCode: 'Escape' })
  await waitFor(() => js('!document.querySelector("dialog[open]")'), 'escape cancels deletion')
  assert.ok(fs.existsSync(records[1].filePath))
  assert.equal(await js('document.activeElement.title'), '删除本地音轨')
  await js(`[...document.querySelectorAll('.am-track-row')].find(row=>row.textContent.includes('Outside song')).querySelector('[title="删除本地音轨"]').click()`)
  await waitFor(() => js('!!document.querySelector("dialog[open]")'), 'confirmation reopened')
  await js('document.documentElement.setAttribute("data-theme","dark")')
  await screenshot('delete-confirm-dark')
  await js('document.querySelector("dialog .is-danger").click()')
  await waitFor(() => !fs.existsSync(records[1].filePath), 'confirmed file deletion')
  assert.equal(await js('JSON.parse(localStorage.getItem("bilimusic_favorites")).length'), 1)
  assert.ok(fs.existsSync(path.join(musicFolder, 'Singer - Folder song.mp3')))
  await js('document.documentElement.setAttribute("data-theme","light")')
  await js(`[...document.querySelectorAll('.local-library__tabs button')].find(button=>button.textContent.includes('下载任务')).click()`)
  await waitFor(() => js('!!document.querySelector(".local-download-tasks")'), 'embedded download task panel')
  await screenshot('local-download-tasks')
  window.setSize(680, 820)
  await js(`[...document.querySelectorAll('.local-library__tabs button')].find(button=>button.textContent.includes('全部音乐')).click()`)
  await screenshot('unified-local-680')
  assert.equal(await js('document.documentElement.scrollWidth <= innerWidth'), true)
  window.setSize(1280, 900)
  await sleep(300)
  await js('location.hash="/playlists"')
  await waitFor(() => js('!!document.querySelector(".am-hero--compact .am-action--primary")'), 'playlist overview action')
  const buttonContrast = []
  for (const theme of ['light', 'dark']) {
    await js(`document.documentElement.setAttribute('data-theme', ${JSON.stringify(theme)})`)
    const contrast = await js(`(() => {
      const button = document.querySelector('.am-hero--compact .am-action--primary')
      const style = getComputedStyle(button)
      const luminance = color => color.match(/[\\d.]+/g).slice(0, 3).map(Number).map(value => value / 255).map(value => value <= .04045 ? value / 12.92 : ((value + .055) / 1.055) ** 2.4).reduce((sum, value, index) => sum + value * [.2126, .7152, .0722][index], 0)
      const values = [luminance(style.color), luminance(style.backgroundColor)].sort((a, b) => b - a)
      return { label: button.textContent.trim(), ratio: (values[0] + .05) / (values[1] + .05), color: style.color, background: style.backgroundColor }
    })()`)
    assert.equal(contrast.label, '新建歌单')
    assert.ok(contrast.ratio >= 4.5, `Playlist action contrast (${theme}): ${contrast.ratio}`)
    buttonContrast.push({ theme, ...contrast })
    await screenshot('playlist-overview-' + theme)
  }
  await js('document.documentElement.setAttribute("data-theme","light"); document.querySelector(".am-hero--compact .am-action--primary").click()')
  await waitFor(() => js('!!document.querySelector("dialog[open] input")'), 'styled create playlist dialog')
  await screenshot('create-playlist-dialog')
  await js(`(() => { const input=document.querySelector('dialog input'); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(input,'周末听歌');input.dispatchEvent(new Event('input',{bubbles:true})); })()`)
  await js('document.querySelector("dialog .is-primary").click()')
  await waitFor(() => js('JSON.parse(localStorage.getItem("bilimusic_playlists")||"[]").some(item=>item.name==="周末听歌")'), 'playlist created through dialog')
  await js('location.hash="/local-music"')
  await waitFor(() => js('document.querySelectorAll(".am-track-row").length===2'), 'local library after deletion')
  await js('document.querySelector(\'.am-track-row [title="添加至歌单"]\').click()')
  await waitFor(() => js('!!document.querySelector("dialog .add-playlist-list button")'), 'styled add-to-playlist dialog')
  await screenshot('add-to-playlist-dialog')
  await js('document.querySelector("dialog .add-playlist-list button").click()')
  await waitFor(() => js('!document.querySelector("dialog[open]")'), 'add-to-playlist finishes')
  assert.equal(await js('JSON.parse(localStorage.getItem("bilimusic_playlists"))[0].tracks.length'), 1)
  await js(`[...document.querySelectorAll('button')].find(button=>button.textContent.includes('点击登录账号')).click()`)
  await waitFor(() => js('!!document.querySelector("dialog .login-dialog-content img")'), 'styled QR login dialog')
  await screenshot('login-dialog')
  window.webContents.sendInputEvent({type:'keyDown',keyCode:'Escape'});window.webContents.sendInputEvent({type:'keyUp',keyCode:'Escape'})
  await waitFor(() => js('!document.querySelector("dialog[open]")'), 'login escape closes dialog')
  assert.deepEqual(failures, [])
  const report = { passed: true, version, packaged, releaseDir, testedAt: new Date().toISOString(), testedAsarSha256: packaged ? createHash('sha256').update(originalFs.readFileSync(archive)).digest('hex') : null, before, samples, tray: { ...trayState, nativeShadow: shadow, cornerAlpha: alphas }, checks: ['repeated settings section navigation preserves document and player geometry', 'native tray shadow disabled and transparent corners have zero alpha', 'one local music sidebar entry and legacy downloads redirect', 'folder and downloaded files merge by canonical file identity', 'unavailable download records remain stored and do not create phantom songs', 'styled light/dark delete confirmation, Escape cancellation and focus restoration', 'Tab focus remains in the dialog', 'confirmed deletion preserves favorite records and unrelated folder files', 'download task panel remains available inside local music', '680px library has no horizontal overflow', 'styled create-playlist dialog submits without native prompts', 'styled add-to-playlist dialog updates the selected playlist', 'QR login shares the dialog style and Escape dismissal'], errors: failures }
  report.buttonContrast = buttonContrast
  report.checks.push('playlist overview primary action has at least 4.5:1 contrast in light and dark themes and opens creation dialog')
  fs.writeFileSync(path.join(output, 'smoke-result.json'), JSON.stringify(report, null, 2)); console.log(JSON.stringify(report, null, 2))
  if (inspect) { await js('location.hash="/settings"'); return }
  app.exit(0)
}
run().catch(async error => { console.error(error); fs.writeFileSync(path.join(output, 'smoke-error.txt'), error.stack); const window=BrowserWindow.getAllWindows().find(window=>window.webContents.getURL().startsWith('app://local/')); if(window) fs.writeFileSync(path.join(output,'failure.png'),(await window.webContents.capturePage()).toPNG()); if(!inspect) app.exit(1) })
