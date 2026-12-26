// Isolated native acceptance: real renderer, actual audio decoding and generated music only.
const { app, BrowserWindow, net, session, dialog } = require('electron')
const fs = require('node:fs')
const path = require('node:path')
const { pathToFileURL } = require('node:url')
const { createHash } = require('node:crypto')
const { spawnSync } = require('node:child_process')
const assert = require('node:assert/strict')
const root = path.resolve(__dirname, '..')
const packaged = process.argv.includes('--packaged')
const output = path.resolve(root, process.argv.find(arg => arg.startsWith('--output-dir='))?.slice(13) || path.join('artifacts', packaged ? 'qa-workspace-upgrade-packaged' : 'qa-workspace-upgrade'))
fs.mkdirSync(output, { recursive: true })
const profile = fs.mkdtempSync(path.join(output, 'profile-'))
app.setPath('appData', profile)
app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required')
const archive = path.join(root, 'release/win-unpacked/resources/app.asar')
app.getVersion = () => JSON.parse(fs.readFileSync(packaged ? path.join(archive, 'package.json') : path.join(root, 'package.json'), 'utf8')).version
const source = fs.readFileSync(path.join(root, 'tests/fixtures/silence.m4a'))
const flac = path.join(profile, 'quality.flac')
assert.equal(spawnSync(require('ffmpeg-static'), ['-y', '-hide_banner', '-loglevel', 'error', '-i', path.join(root, 'tests/fixtures/silence.m4a'), flac], { windowsHide: true }).status, 0)
const audioRequests = [], searchRequests = [], errors = []
void require('./fixtures/audio-cdn.cjs')({ flac, onRequest: url => audioRequests.push(url) })
let selectedFolders = []
dialog.showOpenDialog = async () => ({ canceled: false, filePaths: selectedFolders })
const originalFetch = net.fetch.bind(net)
net.fetch = async (url, options) => {
  const address = String(url)
  const catalog = require('./fixtures/music-catalog.cjs')(address)
  if (catalog) return catalog
  if (address.startsWith('https://test.bilivideo.com/')) { audioRequests.push(address); const bytes = address.endsWith('.flac') ? fs.readFileSync(flac) : source; return new Response(bytes, { headers: { 'Content-Type': address.endsWith('.flac') ? 'audio/flac' : 'audio/mp4', 'Content-Length': String(bytes.length) } }) }
  if (/^https?:/.test(address)) return Response.json(address.includes('lrclib') ? [] : { code: 0, data: [] })
  return originalFetch(url, options)
}
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))
app.whenReady().then(() => {
  session.fromPartition('persist:bili-auth').fetch = async input => {
    const url = new URL(input)
    let data = {}
    if (url.pathname.endsWith('/nav')) data = { isLogin: false, wbi_img: { img_url: 'https://i.test/abcdefghijklmnopqrstuvwxyz012345.png', sub_url: 'https://i.test/abcdefghijklmnopqrstuvwxyz012345.png' } }
    if (url.pathname.endsWith('/view')) data = { bvid: url.searchParams.get('bvid'), cid: 1, title: 'Quality Fixture', duration: 25, owner: { name: 'QA' }, pic: '' }
    if (url.pathname.endsWith('/playurl')) data = { dash: { audio: [{ id: 30216, bandwidth: 64000, baseUrl: 'https://test.bilivideo.com/low.m4a', mimeType: 'audio/mp4' }, { id: 30280, bandwidth: 192000, baseUrl: 'https://test.bilivideo.com/high.m4a', mimeType: 'audio/mp4' }], flac: { audio: { id: 30251, bandwidth: 800000, baseUrl: 'https://test.bilivideo.com/lossless.flac', mimeType: 'audio/flac' } } } }
    if (url.pathname.endsWith('/search/type')) {
      const query = url.searchParams.get('keyword'); searchRequests.push(query)
      if (query === 'old') await sleep(700)
      data = { numPages: 1, numResults: 1, result: [{ bvid: 'BVsearch' + query, title: 'Result ' + query, author: 'QA', duration: '03:00', pic: '', play: 100 }] }
    }
    return Response.json({ code: 0, data })
  }
})
let window
async function run() {
  await import(pathToFileURL(packaged ? path.join(archive, 'dist-electron/main.js') : path.join(root, 'dist-electron/main.js')).href)
  await app.whenReady()
  const waitFor = async (predicate, label, timeout = 20000) => { const deadline = Date.now() + timeout; while (Date.now() < deadline) { if (await predicate()) return; await sleep(65) } throw new Error('Timed out: ' + label) }
  await waitFor(() => BrowserWindow.getAllWindows().some(item => item.webContents.getURL().startsWith('app://local/')), 'window')
  window = BrowserWindow.getAllWindows().find(item => item.webContents.getURL().startsWith('app://local/'))
  window.webContents.on('console-message', event => { if (event.level === 'error' && !event.message.includes('Error invoking')) errors.push(event.message) })
  window.webContents.debugger.attach('1.3')
  await window.webContents.debugger.sendCommand('Page.enable')
  await window.webContents.debugger.sendCommand('Page.addScriptToEvaluateOnNewDocument', { source: 'const NativeAudio=window.Audio;window.Audio=class extends NativeAudio{constructor(...args){super(...args);window.__qaAudio=this}}' })
  window.webContents.reload()
  const js = code => window.webContents.executeJavaScript(code, true).catch(error => { console.error('FAILED SCRIPT', code); throw error })
  const screenshot = async name => { await sleep(300); fs.writeFileSync(path.join(output, name + '.png'), (await window.webContents.capturePage()).toPNG()) }
  const setInput = async (selector, value) => { await js(`(() => {const input=document.querySelector(${JSON.stringify(selector)}); const proto=input instanceof HTMLSelectElement?HTMLSelectElement.prototype:HTMLInputElement.prototype;Object.getOwnPropertyDescriptor(proto,'value').set.call(input,${JSON.stringify(value)});input.dispatchEvent(new Event(input instanceof HTMLSelectElement?'change':'input',{bubbles:true}));})()`); await sleep(35) }
  const click = text => js(`(() => { const button=[...document.querySelectorAll('button')].find(item=>item.textContent.trim()===${JSON.stringify(text)}); if(!button)throw new Error('Missing button: '+${JSON.stringify(text)}); button.click(); })()`)
  await waitFor(() => js('!!document.querySelector(".player-bar") && !!window.__qaAudio'), 'instrumented renderer')
  const track = { id: 'BVquality', bvid: 'BVquality', title: 'Quality Fixture', artist: 'QA', duration: 25, videoUrl: '', coverUrl: '', playCount: 0, isLiked: true }
  await js(`localStorage.setItem('bilimusic_favorites',${JSON.stringify(JSON.stringify([track]))})`)
  for (const [quality, file] of [['标准', 'low.m4a'], ['高品质', 'high.m4a'], ['无损', 'lossless.flac']]) {
    await js('location.hash="/settings"')
    await waitFor(() => js('!!document.querySelector("#appearance .select-menu__trigger")'), 'quality control')
    await js('document.querySelector("#appearance .select-menu__trigger").click()')
    await waitFor(() => js('!!document.querySelector("#appearance [role=option]")'), 'quality menu')
    await js(`[...document.querySelectorAll('#appearance [role=option]')].find(item => item.textContent.trim() === ${JSON.stringify(quality)}).click()`)
    await waitFor(() => js(`document.querySelector('#appearance .select-menu__value').textContent === ${JSON.stringify(quality)}`), 'quality selected')
    const before = audioRequests.length
    await js('location.hash="/favorites"'); await waitFor(() => js('!!document.querySelector(".am-track-row__cover button")'), 'favorite')
    await js('document.querySelector(".am-track-row__cover button").click()')
    await waitFor(() => audioRequests.slice(before).some(url => url.endsWith(file)), 'actual selected audio ' + quality)
    await waitFor(() => js('window.__qaAudio.readyState>=3 && !window.__qaAudio.paused && window.__qaAudio.currentTime>=1'), 'decoded audio ' + quality)
    console.log('Decoded', quality, file, await js('window.__qaAudio.currentTime'))
  }
  if (process.argv.includes('--quality-only')) {
    assert.deepEqual(errors, [])
    console.log('AUDIO QUALITY PASS', app.getVersion())
    return app.exit(0)
  }
  await js('location.hash="/settings"'); await waitFor(() => js('!!document.querySelector(".settings-search")'), 'settings search')
  for (const label of ['账号与数据', '歌词', '云同步', '外观与播放']) {
    await js(`[...document.querySelectorAll('.settings-nav button')].find(item=>item.textContent.trim()===${JSON.stringify(label)}).click()`)
    assert.equal(await js('[...document.querySelectorAll(".settings-group")].filter(item=>!item.hidden).length'), 1)
  }
  await setInput('.settings-search', '下载格式')
  assert.equal(await js('!document.querySelector("#downloads").hidden'), true)
  await screenshot('settings-search')
  await js('location.hash="/search"'); await waitFor(() => js('!!document.querySelector(".apple-search-input-shell input")'), 'search')
  for (const query of ['old', 'new']) {
    await setInput('.apple-search-input-shell input', query)
    await js('document.querySelector(".apple-search-input-shell input").dispatchEvent(new KeyboardEvent("keydown",{key:"Enter",bubbles:true}))')
    await waitFor(() => searchRequests.includes(query), 'search dispatched ' + query)
  }
  await waitFor(() => js('document.body.innerText.includes("Result new")'), 'new result')
  await sleep(850)
  assert.equal(await js('document.body.innerText.includes("Result old")'), false, 'late old query cannot replace new query')
  await js('location.hash="/settings"'); await sleep(100); await js('location.hash="/search"')
  await waitFor(() => js('document.querySelector(".apple-search-input-shell input")?.value==="new" && document.body.innerText.includes("Result new")'), 'search navigation memory')

  const a = path.join(profile, "Singer's A"), b = path.join(profile, 'Singer B')
  fs.mkdirSync(a); fs.mkdirSync(b)
  fs.writeFileSync(path.join(a, 'Singer - Alpha.m4a'), source); fs.writeFileSync(path.join(b, 'Singer - Beta.m4a'), source)
  selectedFolders = [a]
  await js('location.hash="/local-music"'); await waitFor(() => js('!!document.querySelector(".local-library__hero-actions button")'), 'local music')
  await click('添加音乐文件夹'); await waitFor(() => js('document.querySelectorAll(".am-track-row").length===1'), 'first folder')
  selectedFolders = [b]
  await click('管理文件夹'); await waitFor(() => js('!!document.querySelector("dialog[open]")'), 'folder dialog'); await click('添加文件夹')
  await waitFor(() => js('document.querySelectorAll(".am-track-row").length===2'), 'second folder'); await click('完成')
  const initialId = await js('window.electronAPI.localMusic.list().then(library=>library.tracks.find(track=>track.title==="Alpha").id)')
  await click('紧凑列表'); assert.equal(await js('document.querySelector(".local-library").dataset.density'), 'compact')
  const playlist = { id: 'qa-batch', name: 'Batch playlist', tracks: [], coverUrl: '', createdAt: new Date().toISOString(), updatedAt: new Date().toISOString() }
  await js(`localStorage.setItem('bilimusic_playlists',${JSON.stringify(JSON.stringify([playlist]))}); window.dispatchEvent(new Event('bilimusic:playlists-changed'))`)
  await click('多选管理'); await js('document.querySelector("input[aria-label=选择全部本地歌曲]").click()'); await click('加入歌单'); await waitFor(() => js('!!document.querySelector("dialog[open] select")'), 'batch playlist dialog')
  await js('document.querySelector("dialog .is-primary").click()')
  assert.equal(await js('JSON.parse(localStorage.getItem("bilimusic_playlists"))[0].tracks.length'), 2)
  await js('[...document.querySelectorAll(".am-track-row")].find(row=>row.querySelector("h3").textContent==="Alpha").querySelector("button[title=更多操作]").click()')
  await click('修正显示歌名与歌手'); await waitFor(() => js('!!document.querySelector("dialog input")'), 'name dialog'); await setInput('dialog input', 'Alpha Corrected'); await click('保存显示信息')
  await waitFor(() => js('[...document.querySelectorAll(".am-track-row h3")].some(item=>item.textContent==="Alpha Corrected")'), 'name correction')
  assert.deepEqual(fs.readFileSync(path.join(a, 'Singer - Alpha.m4a')), source, 'original bytes are untouched')
  const moved = path.join(profile, "Singer's relocated A"); fs.renameSync(a, moved); selectedFolders = [moved]
  await click('管理文件夹'); await waitFor(() => js('!!document.querySelector("dialog[open]")'), 'relocate dialog'); await click('重新定位')
  await waitFor(() => js('window.electronAPI.localMusic.list().then(library=>library.folders.includes(' + JSON.stringify(moved) + '))'), 'relocated folder')
  assert.equal(await js('window.electronAPI.localMusic.list().then(library=>library.tracks.find(track=>track.title==="Alpha Corrected").id)'), initialId)
  await click('完成')
  await js('[...document.querySelectorAll(".am-track-row")].find(row=>row.querySelector("h3").textContent==="Alpha Corrected").querySelector(".am-track-row__cover button").click()')
  await js('document.querySelector(".player-bar__metadata").click()'); await waitFor(() => js('!!document.querySelector(".lyrics-panel")'), 'lyrics panel')
  const lrcFile = path.join(profile, 'manual.lrc'); fs.writeFileSync(lrcFile, '[00:01.00]Imported lyric\n[00:04.00]Second line')
  if (!window.webContents.debugger.isAttached()) window.webContents.debugger.attach('1.3')
  const document = await window.webContents.debugger.sendCommand('DOM.getDocument')
  const input = await window.webContents.debugger.sendCommand('DOM.querySelector', { nodeId: document.root.nodeId, selector: 'input[aria-label="导入 LRC 歌词文件"]' })
  await window.webContents.debugger.sendCommand('DOM.setFileInputFiles', { nodeId: input.nodeId, files: [lrcFile] })
  await waitFor(() => js('document.querySelector(".lyrics-reader")?.textContent.includes("Imported lyric")'), 'imported LRC')
  const exported = path.join(profile, 'exported.lrc')
  let exportState
  window.webContents.session.once('will-download', (_event, item) => {
    item.setSavePath(exported)
    item.once('done', (_done, state) => { exportState = state })
  })
  await click('导出 LRC')
  await waitFor(() => Boolean(exportState), 'LRC download completes')
  assert.equal(exportState, 'completed')
  await waitFor(async () => {
    try { return (await fs.promises.readFile(exported, 'utf8')).includes('Imported lyric') }
    catch (error) { if (['ENOENT', 'EBUSY', 'EACCES'].includes(error.code)) return false; throw error }
  }, 'exported LRC content')
  await screenshot('lyrics-file-controls')
  window.webContents.debugger.detach()
  await js('document.querySelector("button[title^=收起]").click()'); await waitFor(() => js('!document.querySelector(".lyrics-panel")'), 'close now playing')
  await js('document.querySelector("[title=打开播放队列]").click()'); await waitFor(() => js('!!document.querySelector(".play-queue-panel")'), 'queue dialog')
  window.webContents.sendInputEvent({ type: 'keyDown', keyCode: 'Escape' }); window.webContents.sendInputEvent({ type: 'keyUp', keyCode: 'Escape' })
  await waitFor(() => js('!document.querySelector(".play-queue-panel")'), 'queue Escape')
  window.setSize(680, 780); await sleep(300)
  assert.equal(await js('document.querySelector("main").scrollWidth <= document.querySelector("main").clientWidth'), true)
  await screenshot('local-compact-680')

  const large = path.join(profile, 'Large library'); fs.mkdirSync(large)
  const counts = [], timings = []
  for (const count of [1000, 5000]) {
    const from = counts.at(-1) || 0
    for (let i = from; i < count; i++) fs.writeFileSync(path.join(large, `Artist - Collection ${String(i).padStart(5, '0')}.m4a`), source)
    selectedFolders = [large]
    const start = performance.now()
    const library = await js('window.electronAPI.localMusic.selectFolder()')
    assert.equal(library.tracks.length, count)
    const firstScanMs = Math.round(performance.now() - start)
    const warmStart = performance.now(); assert.equal(await js('window.electronAPI.localMusic.list().then(value=>value.tracks.length)'), count)
    timings.push({ songs: count, firstScanMs, warmScanMs: Math.round(performance.now() - warmStart) }); counts.push(count)
  }
  await js('location.hash="/favorites"'); await sleep(100); await js('location.hash="/local-music"')
  await waitFor(() => js('document.querySelectorAll(".am-track-row").length===100'), 'bounded 5000-song DOM', 60000)
  await screenshot('local-5000-songs')
  assert.deepEqual(errors, [])
  const report = { passed: true, packaged, appVersion: app.getVersion(), testedAt: new Date().toISOString(), testedAsarSha256: packaged ? createHash('sha256').update(require('original-fs').readFileSync(archive)).digest('hex') : null, timings, errors, checks: ['standard/high/lossless controls select and decode different source URLs', 'one settings category at a time and settings search', 'late old search cannot overwrite a newer result', 'search query and result survive route navigation', 'two folders merge through the actual add-folder dialog', 'compact density and batch add-to-playlist', 'per-song correction preserves original bytes', 'folder relocation preserves stable track identity and corrected metadata', 'LRC file import, display and native file export', 'queue dialog closes with native Escape', '680px layout fits', '1000/5000 original files scan and bounded first-100 rendering', 'no renderer errors'] }
  fs.writeFileSync(path.join(output, 'smoke-result.json'), JSON.stringify(report, null, 2)); fs.writeFileSync(path.join(output, 'smoke-error.txt'), '')
  console.log(JSON.stringify(report, null, 2)); app.exit(0)
}
run().catch(async error => { fs.writeFileSync(path.join(output, 'smoke-error.txt'), String(error.stack || error)); if (window) fs.writeFileSync(path.join(output, 'failure.png'), (await window.webContents.capturePage()).toPNG()); console.error(error); app.exit(1) })
