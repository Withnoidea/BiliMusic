// Isolated Electron acceptance; all songs and API responses are controlled fixtures.
const { app, BrowserWindow, net, session, nativeImage, dialog } = require('electron')
const { spawnSync } = require('node:child_process')
const fs = require('node:fs')
const path = require('node:path')
const { pathToFileURL } = require('node:url')
const { createHash } = require('node:crypto')
const assert = require('node:assert/strict')
const root = path.resolve(__dirname, '..')
const packaged = process.argv.includes('--packaged')
const releaseDir = process.argv.find(arg => arg.startsWith('--release-dir='))?.slice(14) || 'release'
const output = path.resolve(root, process.argv.find(arg => arg.startsWith('--output-dir='))?.slice(13) || `artifacts/qa-discovery-artwork${packaged ? '-packaged' : ''}`)
fs.mkdirSync(output, { recursive: true })
const profile = fs.mkdtempSync(path.join(output, 'profile-'))
app.setPath('appData', profile)
const archive = path.join(root, releaseDir, 'win-unpacked/resources/app.asar')
app.getVersion = () => require(packaged ? path.join(archive, 'package.json') : path.join(root, 'package.json')).version
const icon = nativeImage.createFromPath(path.join(root, 'electron/icon.png')).resize({ width: 48, height: 48 }).toDataURL()
const artworkBuffer = nativeImage.createFromPath(path.join(root, 'electron/icon.png')).resize({ width: 300, height: 300 }).toJPEG(85)
const webp = spawnSync(require('ffmpeg-static'), ['-hide_banner', '-loglevel', 'error', '-i', path.join(root, 'electron/icon.png'), '-vf', 'scale=300:300', '-frames:v', '1', '-f', 'webp', 'pipe:1'], { windowsHide: true })
assert.equal(webp.status, 0, webp.stderr?.toString())
const musicFolder = path.join(profile, 'generated-music')
fs.mkdirSync(musicFolder)
for (const title of ['Moonlight', 'Starlight']) fs.copyFileSync(path.join(root, 'tests/fixtures/silence.m4a'), path.join(musicFolder, 'Test Artist - ' + title + '.m4a'))
const embedded = path.join(musicFolder, 'Test Artist - Embedded.mp3')
const encode = spawnSync(require('ffmpeg-static'), ['-y', '-i', path.join(root, 'tests/fixtures/silence.m4a'), '-i', path.join(root, 'electron/icon.png'), '-map', '0:a', '-map', '1:v', '-c:a', 'libmp3lame', '-b:a', '128k', '-c:v', 'mjpeg', '-metadata', 'title=Embedded', '-metadata', 'artist=Test Artist', '-disposition:v', 'attached_pic', '-id3v2_version', '3', embedded], { windowsHide: true, encoding: 'utf8' })
assert.equal(encode.status, 0, encode.stderr?.slice(-500))
const originalAudio = fs.readdirSync(musicFolder).map(name => ({ name, sha256: createHash('sha256').update(fs.readFileSync(path.join(musicFolder, name))).digest('hex') }))
const songs = Array.from({ length: 80 }, (_, i) => ({ id: i + 1, name: '榜单歌曲 ' + i, ar: [{ name: '演唱者 ' + i }], al: { name: '专辑 ' + i, picUrl: icon }, dt: 200000 }))
const apiCalls = [], errors = [], checks = []
void require('./fixtures/audio-cdn.cjs')()
let artworkRequests = 0, artworkOffline = false
const originalFetch = net.fetch.bind(net)
net.fetch = async (input, options) => {
  const url = String(input)
  if (url.startsWith('https://test.bilivideo.com/')) { const bytes = fs.readFileSync(path.join(root, 'tests/fixtures/silence.m4a')); return new Response(bytes, { headers: { 'content-type': 'audio/mp4', 'content-length': String(bytes.length) } }) }
  if (url.includes('/soso/fcgi-bin/client_search_cp')) {
    artworkRequests++
    if (artworkOffline) throw new Error('offline artwork test')
    const query = new URL(url).searchParams.get('w')
    const name = query.includes('Moonlight') ? 'Moonlight' : 'Unrelated'
    return Response.json({ code: 0, data: { song: { list: [{ songid: 6001, songname: name, singer: [{ name: 'Test Artist' }], albumname: 'Fixture Album', albummid: 'FixtureAlbum', interval: 25 }] } } })
  }
  if (url.includes('music.163.com/api/search/get')) {
    artworkRequests++
    if (artworkOffline) throw new Error('offline artwork test')
    return Response.json({ code: 200, result: { songs: [{ id: 7001, name: 'Starlight', artists: [{ name: 'Test Artist' }], album: { name: 'Fixture Album' }, duration: 25000 }] } })
  }
  if (url.includes('music.163.com/api/v3/song/detail')) return Response.json({ code: 200, songs: [{ id: 7001, name: 'Starlight', ar: [{ name: 'Test Artist' }], al: { name: 'Fixture Album', picUrl: 'https://p1.music.126.net/bilimusic-test/starlight.png' }, dt: 25000 }] })
  if (url.includes('y.gtimg.cn/') || url.includes('p1.music.126.net/bilimusic-test/')) {
    artworkRequests++
    if (artworkOffline) throw new Error('offline artwork test')
    const buffer = url.includes('gtimg.cn') ? webp.stdout : artworkBuffer
    return new Response(buffer, { headers: { 'content-type': url.includes('gtimg.cn') ? 'image/webp' : 'image/jpg', 'content-length': String(buffer.length) } })
  }
  if (url.includes('music.163.com/api/v6/playlist/detail')) return Response.json({ code: 200, playlist: { updateTime: Date.now(), tracks: songs, trackIds: songs.map(song => ({ id: song.id })) } })
  if (url.includes('fcg_v8_toplist_cp.fcg')) return Response.json({ code: 0, date: '2026-12-03', songlist: songs.map(song => ({ data: { songid: song.id, songname: song.name + ' QQ', singer: song.ar, albumname: 'QQ Album', interval: 200 } })) })
  if (url.includes('www.oiapi.net/')) return Response.json({ code: 1, data: { items: [] } })
  if (url.includes('lrclib.net/')) return Response.json([])
  if (url.includes('github.com')) return new Response('', { status: 404 })
  return originalFetch(input, options)
}
app.on('browser-window-created', (_event, win) => {
  win.webContents.on('console-message', event => { if (event.level === 'error' && /Uncaught|Unhandled/.test(event.message)) errors.push(event.message) })
})
app.whenReady().then(() => {
  session.fromPartition('persist:bili-auth').fetch = async input => {
    const url = new URL(input)
    apiCalls.push(url.pathname + (url.pathname.endsWith('/search/type') ? '?' + url.searchParams.get('keyword') : ''))
    let data = {}
    if (url.pathname.endsWith('/nav')) data = { isLogin: false, wbi_img: { img_url: 'https://i.test/abcdefghijklmnopqrstuvwxyz012345.png', sub_url: 'https://i.test/abcdefghijklmnopqrstuvwxyz012345.png' } }
    if (url.pathname.endsWith('/search/type')) {
      const query = url.searchParams.get('keyword')
      const n = Number(query.match(/榜单歌曲 (\d+)/)?.[1] || 0)
      const base = { aid: n + 1, author: '音乐发行账号', duration: '03:20', description: '', tag: 'MV', pic: icon, play: 1000 }
      data = { numPages: 1, numResults: 4, result: [
        { ...base, bvid: 'BVjunk' + n, title: '不相干的热门视频 Official MV', play: 99999999 },
        { ...base, bvid: 'BVcover' + n, title: query + ' 翻唱' },
        { ...base, bvid: 'BVshort' + n, title: query + ' Official MV', duration: '00:30' },
        { ...base, bvid: 'BVchart' + n + (query.includes(' QQ') ? 'qq' : ''), title: query + ' Official MV' },
      ] }
    }
    return Response.json({ code: 0, data })
  }
})
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
async function waitFor(callback, label, timeout = 60000) {
  const end = Date.now() + timeout
  while (Date.now() < end) { if (await callback()) return; await sleep(100) }
  throw new Error('Timed out: ' + label)
}
async function run() {
  await import(pathToFileURL(path.join(root, packaged ? `${releaseDir}/win-unpacked/resources/app.asar/dist-electron/main.js` : 'dist-electron/main.js')).href)
  await app.whenReady()
  await waitFor(() => BrowserWindow.getAllWindows().some(win => win.webContents.getURL().startsWith('app://local/')), 'main window')
  const win = BrowserWindow.getAllWindows().find(win => win.webContents.getURL().startsWith('app://local/'))
  const js = code => win.webContents.executeJavaScript(code, true).catch(error => { console.error('FAILED SCRIPT', code); throw error })
  const shot = async name => { await sleep(500); fs.writeFileSync(path.join(output, name + '.png'), (await win.webContents.capturePage()).toPNG()) }
  await waitFor(() => js('document.querySelectorAll(".am-chart-source").length >= 3'), 'chart matches in discover')
  const first = await js('[...document.querySelectorAll(".am-feature-card h3, .am-track-row h3")].map(node=>node.textContent)')
  assert.ok(first.length > 0 && first.every(title => title.startsWith('榜单歌曲') && !/不相干|翻唱/.test(title)))
  assert.ok(await js('[...document.querySelectorAll(".am-chart-source")].every(node=>/音乐热歌榜|网易云.*榜/.test(node.textContent) && node.title.includes("B站视频"))'))
  checks.push('only verified chart-song matches enter discover, with provider rank and original video attribution')
  await shot('discover-charts')
  await js(`document.querySelector('[aria-label="发现榜单"]').click()`)
  await waitFor(() => js('[...document.querySelectorAll(".select-menu__option")].some(option => option.textContent.includes("网易云新歌榜"))'), 'chart options')
  await js(`[...document.querySelectorAll(".select-menu__option")].find(option => option.textContent.includes("网易云新歌榜")).click()`)
  await waitFor(() => js('document.querySelectorAll(".am-chart-source").length > 0 && [...document.querySelectorAll(".am-chart-source")].every(node=>node.textContent.includes("网易云新歌榜"))'), 'chart selector isolates source')
  checks.push('chart selector uses the selected public source')
  await js('location.hash="/recommend"')
  await waitFor(() => js('document.querySelectorAll(".am-chart-source").length > 0 && document.querySelector(".am-hero h1")?.textContent === "推荐"'), 'chart recommendations')
  const recommended = await js('[...document.querySelectorAll(".am-feature-card h3, .am-track-row h3")].map(node=>node.textContent)')
  assert.ok(recommended.every(title => !first.includes(title)), 'session deduplication across pages')
  assert.ok(!apiCalls.some(url => /\/popular|\/rcmd|\/dynamic/.test(url)), 'no arbitrary video feed may replenish chart matches')
  checks.push('recommendation shares session deduplication and never replenishes from generic video feeds')
  await shot('recommend-charts')
  for (const theme of ['light', 'dark']) {
    win.setSize(680, 820)
    await js(`document.documentElement.setAttribute('data-theme',${JSON.stringify(theme)})`)
    await shot('recommend-680-' + theme)
    assert.equal(await js('document.documentElement.scrollWidth <= innerWidth'), true)
  }
  checks.push('680px light and dark chart layouts fit the viewport')
  win.setSize(1280, 900)
  await js('document.documentElement.setAttribute("data-theme","light"); location.hash="/local-music"')
  await waitFor(() => js('!!document.querySelector(".local-library__folder-button") && !document.querySelector(".local-library__folder-button").disabled'), 'local library ready')
  dialog.showOpenDialog = async () => ({ canceled: false, filePaths: [musicFolder] })
  await js('document.querySelector(".local-library__folder-button").click()')
  await waitFor(() => js('document.querySelectorAll(".local-library .am-track-row").length === 3'), 'generated local music imported')
  await waitFor(() => js('[...document.querySelectorAll(".local-library .am-track-row .track-artwork img")].filter(image=>image.complete && image.naturalWidth>0).length === 3'), 'embedded, QQ and NetEase covers decoded')
  const providers = await js('[...document.querySelectorAll(".local-library .am-track-row .track-artwork img")].map(image=>image.dataset.artworkSource).sort()')
  assert.deepEqual(providers, ['QQ音乐', 'embedded', '网易云音乐'].sort())
  const shape = await js('(()=>{const box=document.querySelector(".local-library__artwork"),style=getComputedStyle(box);return{width:box.offsetWidth,height:box.offsetHeight,border:style.borderLeftWidth,before:getComputedStyle(box,"::before").content}})()')
  assert.equal(shape.width, shape.height)
  assert.ok(parseFloat(shape.border) > 0 && parseFloat(shape.border) <= 1, 'header has a thin neutral border, including fractional-DPI rounding')
  assert.equal(shape.before, 'none')
  checks.push('local rows prefer embedded covers and decode QQ WebP / NetEase image-jpg covers')
  checks.push('local header uses square artwork without the record rings or colored vertical stripe')
  await shot('local-artwork-light')
  await js('document.documentElement.setAttribute("data-theme","dark")')
  await shot('local-artwork-dark')
  await js('[...document.querySelectorAll(".local-library .am-track-row")].find(row=>row.querySelector("h3").textContent === "Moonlight").click()')
  await waitFor(() => js('!!document.querySelector(".player-bar img[data-artwork-source=QQ音乐]")'), 'player bar shares matched artwork')
  await js('document.querySelector(".player-bar__metadata").click()')
  await waitFor(() => js('!!document.querySelector(".now-playing-cover[data-artwork-source=QQ音乐]")'), 'expanded player shares matched artwork')
  await shot('now-playing-artwork')
  checks.push('matched artwork appears in the row, player bar and expanded player together')
  await js('document.querySelector(".now-playing-close")?.click()')
  const downloaded = await js(`window.electronAPI.biliApi.downloadAudio('https://test.bilivideo.com/catalog.m4a','catalog-artwork.mp3',undefined,{title:'Chart artwork test',artist:'Test Artist',coverUrl:'https://y.gtimg.cn/music/photo_new/T002R300x300M000FixtureAlbum.jpg'})`)
  assert.ok(fs.readFileSync(downloaded.filePath).includes(Buffer.from('APIC')), 'actual MP3 download embeds the public catalog cover')
  checks.push('MP3 download accepts a public catalog cover and embeds album artwork')
  const beforeOffline = artworkRequests
  artworkOffline = true
  await js('location.reload()')
  await waitFor(() => js('document.querySelectorAll(".local-library .am-track-row .track-artwork img").length === 3'), 'artwork survives reload offline')
  assert.equal(artworkRequests, beforeOffline, 'persisted artwork must not require a network request')
  for (const file of originalAudio) assert.equal(createHash('sha256').update(fs.readFileSync(path.join(musicFolder, file.name))).digest('hex'), file.sha256, 'matching artwork must not alter original audio or tags')
  checks.push('cached artwork works after renderer reload without network and original audio bytes remain unchanged')
  assert.deepEqual(errors, [])
  const report = { passed: true, packaged, appVersion: app.getVersion(), testedAt: new Date().toISOString(), testedAsarSha256: packaged ? createHash('sha256').update(require('original-fs').readFileSync(archive)).digest('hex') : null, checks, errors }
  fs.writeFileSync(path.join(output, 'smoke-result.json'), JSON.stringify(report, null, 2))
  console.log(JSON.stringify(report, null, 2))
  app.exit(0)
}
run().catch(async error => { console.error(error); fs.writeFileSync(path.join(output, 'smoke-error.txt'), String(error.stack || error)); fs.writeFileSync(path.join(output,'requests.json'),JSON.stringify(apiCalls,null,2)); const win=BrowserWindow.getAllWindows().find(win=>win.webContents.getURL().startsWith('app://local/')); if(win) { fs.writeFileSync(path.join(output,'failure.png'), (await win.webContents.capturePage()).toPNG()); fs.writeFileSync(path.join(output,'failure-state.json'),JSON.stringify(await win.webContents.executeJavaScript('({text:document.body.innerText, cache:localStorage.getItem("bilimusic_chart_matches_v1")})'),null,2)) }; app.exit(1) })
