const { app, BrowserWindow, net, session } = require('electron')
const fs = require('node:fs')
const path = require('node:path')
const { pathToFileURL } = require('node:url')
const { spawnSync } = require('node:child_process')
const { createHash } = require('node:crypto')
const assert = require('node:assert/strict')

if (process.argv.includes('--inspect-ui')) process.argv.push('--debug')

const root = path.resolve(__dirname, '..')
const packaged = process.argv.includes('--packaged')
const releaseDir = process.argv.find(argument => argument.startsWith('--release-dir='))?.slice('--release-dir='.length) || 'release'
const output = path.resolve(root, process.argv.find(arg => arg.startsWith('--output-dir='))?.slice('--output-dir='.length) || path.join('artifacts', packaged ? 'qa-local-ui-packaged' : 'qa-local-ui'))
fs.mkdirSync(output, { recursive: true })
const profile = fs.mkdtempSync(path.join(output, 'profile-'))
app.setPath('appData', profile)
app.commandLine.appendSwitch('autoplay-policy', 'no-user-gesture-required')
const userData = path.join(profile, 'bilimusic')
const folder = path.join(profile, "BiliMusic's local collection")
fs.mkdirSync(userData)
fs.mkdirSync(folder)
fs.writeFileSync(path.join(userData, 'local-music-folder.json'), JSON.stringify({ folder }))
const archive = path.join(root, releaseDir, 'win-unpacked/resources/app.asar')
const packagePath = packaged ? path.join(archive, 'package.json') : path.join(root, 'package.json')
app.getVersion = () => JSON.parse(fs.readFileSync(packagePath, 'utf8')).version
const fixtures = [
  { title: '海岸来信', artist: '半岛乐队', album: '潮汐笔记', duration: 18, extension: 'mp3', sidecar: true, artwork: true },
  { title: '落日之后', artist: '陈绘宁', album: '橘色房间', duration: 16, extension: 'mp3', embedded: true, artwork: true },
  { title: '夜航', artist: '林间电台', album: '城市慢镜头', duration: 21, extension: 'flac' },
  { title: '静默片刻', artist: '陈绘宁', album: '橘色房间', duration: 14, extension: 'm4a' },
  { title: 'Blue Hour', artist: 'Northbound', album: 'A Room by the Sea', duration: 23, extension: 'mp3' },
  { title: '雨后的房间', artist: '林间电台', album: '城市慢镜头', duration: 19, extension: 'wav' },
  { title: 'Morning Tape', artist: 'Northbound', album: 'A Room by the Sea', duration: 17, extension: 'mp3' },
  { title: '星光慢行', artist: '半岛乐队', album: '潮汐笔记', duration: 20, extension: 'flac' },
]
let lyricMode = 'online'
let lyricRequests = 0
const failures = []
const originalFetch = net.fetch.bind(net)
net.fetch = async (input, options) => {
  const address = String(input)
  const catalog = require('./fixtures/music-catalog.cjs')(address)
  if (catalog) return catalog
  if (address.startsWith('https://www.oiapi.net/')) {
    lyricRequests++
    throw new Error('QA primary provider unavailable')
  }
  if (address.startsWith('https://lrclib.net/')) {
    lyricRequests++
    if (lyricMode === 'offline') throw new Error('QA lyric services unavailable')
    const query = new URL(address).searchParams.get('q') || ''
    const fixture = fixtures.find(item => query.includes(item.title)) || fixtures[2]
    return Response.json([{ id: 42, trackName: fixture.title, artistName: fixture.artist, albumName: fixture.album, duration: fixture.duration, syncedLyrics: '[00:00.00]备用歌词源已连接\n[00:08.00]每一次出发都有回声', instrumental: false }])
  }
  if (address.startsWith('https://github.com/') || address.startsWith('https://api.github.com/')) return new Response('', { status: 404 })
  return originalFetch(input, options)
}
app.whenReady().then(() => {
  session.fromPartition('persist:bili-auth').fetch = async () => Response.json({ code: 0, data: { isLogin: false, list: [], result: [], archives: [], numPages: 0 } })
})
app.on('browser-window-created', (_event, window) => {
  window.webContents.on('console-message', event => {
    if (event.level === 'error' && !event.message.includes('Error invoking')) failures.push(event.message)
  })
})
const sleep = milliseconds => new Promise(resolve => setTimeout(resolve, milliseconds))
async function waitFor(callback, label, timeout = 15000) {
  const deadline = Date.now() + timeout
  while (Date.now() < deadline) { if (await callback()) return; await sleep(80) }
  throw new Error('Timed out: ' + label)
}

async function run() {
  const ffmpeg = require('ffmpeg-static')
  for (const fixture of fixtures) {
    const target = path.join(folder, `${fixture.artist} - ${fixture.title}.${fixture.extension}`)
    const args = ['-y', '-hide_banner', '-loglevel', 'error', '-i', path.join(root, 'tests/fixtures/silence.m4a')]
    if (fixture.artwork) args.push('-i', path.join(root, 'electron/icon.png'), '-map', '0:a', '-map', '1:v', '-c:v', 'copy', '-disposition:v:0', 'attached_pic')
    args.push('-t', String(fixture.duration), '-metadata', `title=${fixture.title}`, '-metadata', `artist=${fixture.artist}`, '-metadata', `album=${fixture.album}`)
    if (fixture.embedded) args.push('-metadata', 'lyrics=[00:00.00]藏在音频里的歌词\n[00:08.00]离线也能听见回忆')
    if (fixture.extension === 'mp3') args.push('-c:a', 'libmp3lame', '-q:a', '5')
    if (fixture.extension === 'm4a') args.push('-c:a', 'aac')
    args.push(target)
    const conversion = spawnSync(ffmpeg, args, { encoding: 'utf8', windowsHide: true })
    assert.equal(conversion.status, 0, conversion.stderr)
    if (fixture.sidecar) fs.writeFileSync(target.replace(/\.[^.]+$/, '.lrc'), '[00:00.00]把每一个清晨写成信\n[00:08.00]寄给海岸另一边的你')
  }
  await import(pathToFileURL(packaged ? path.join(archive, 'dist-electron/main.js') : path.join(root, 'dist-electron/main.js')).href)
  await app.whenReady()
  await waitFor(() => BrowserWindow.getAllWindows().some(window => window.webContents.getURL().startsWith('app://local/')), 'main window')
  const window = BrowserWindow.getAllWindows().find(item => item.webContents.getURL().startsWith('app://local/'))
  const js = code => window.webContents.executeJavaScript(code, true).catch(error => { console.error('FAILED SCRIPT', code); throw error })
  const screenshot = async name => fs.writeFileSync(path.join(output, name + '.png'), (await window.webContents.capturePage()).toPNG())
  const visibleLyrics = async text => {
    await waitFor(() => js(`(() => {
      const line = [...document.querySelectorAll('.lyrics-scroll *')].find(item => item.textContent.trim() === ${JSON.stringify(text)})
      if (!line) return false
      const rect = line.getBoundingClientRect()
      if (rect.width < 20 || rect.height < 8 || rect.left < 0 || rect.right > innerWidth || rect.top < 0 || rect.bottom > innerHeight) return false
      for (let element = line; element; element = element.parentElement) {
        const style = getComputedStyle(element)
        if (style.display === 'none' || style.visibility !== 'visible' || Number(style.opacity) < .99) return false
      }
      return true
    })()`), 'settled visible lyric: ' + text)
    await sleep(150)
  }
  const clickText = text => js(`(() => { const button = [...document.querySelectorAll('button')].find(item => item.textContent.trim() === ${JSON.stringify(text)}); if (!button) throw new Error('Missing button: ' + ${JSON.stringify(text)}); button.click(); })()`)
  const closeNowPlaying = async () => {
    // GlobalTitleTooltip removes title attributes. Only the collapse button is a direct child.
    await js('document.querySelector(".now-playing-top > button.now-playing-close").click()')
    await waitFor(() => js('!document.querySelector(".lyrics-panel")'), 'close now playing')
  }
  const openTrack = async title => {
    await js(`(() => { const row = [...document.querySelectorAll('.am-track-row')].find(item => item.querySelector('h3')?.textContent === ${JSON.stringify(title)}); if (!row) throw new Error('Missing track'); row.querySelector('.am-track-row__cover button').click(); })()`)
    await waitFor(() => js(`JSON.parse(localStorage.getItem('bilimusic_player_state') || 'null')?.currentTrack?.title === ${JSON.stringify(title)}`), 'current track ' + title)
  }
  await waitFor(() => js('!!document.querySelector(".player-bar")'), 'renderer')
  await js("location.hash='/local-music'")
  await waitFor(() => js('document.querySelectorAll(".local-library .am-track-row").length === 8'), 'local library metadata')
  assert.equal(await js('[...document.querySelectorAll(".am-track-row__duration")].every(item => item.textContent !== "--:--")'), true)
  assert.equal(await js('[...document.querySelectorAll(".am-track-row__main p")].some(item => item.textContent.includes("潮汐笔记"))'), true)
  window.setSize(1280, 840)
  await sleep(350)
  await waitFor(() => js('[...document.querySelectorAll(".am-track-row__cover img")].filter(image => image.getBoundingClientRect().top < innerHeight - 100).every(image => image.complete && image.naturalWidth > 0)'), 'embedded artwork is rendered')
  const colors = await js('(() => { const style = getComputedStyle(document.querySelector(".local-library__hero-actions .am-action")); return { text:style.color, background:style.backgroundColor }; })()')
  const luminance = color => color.match(/[\d.]+/g).slice(0, 3).map(value => Number(value) / 255).map(value => value <= .04045 ? value / 12.92 : ((value + .055) / 1.055) ** 2.4).reduce((total, value, index) => total + value * [.2126, .7152, .0722][index], 0)
  const contrast = (Math.max(luminance(colors.text), luminance(colors.background)) + .05) / (Math.min(luminance(colors.text), luminance(colors.background)) + .05)
  assert.ok(contrast >= 4.5, JSON.stringify({ colors, contrast }))
  await screenshot('local-library-light')
  await js("document.documentElement.dataset.theme='dark'")
  await sleep(100)
  await screenshot('local-library-dark')
  await js('const input = document.querySelector("[aria-label=搜索本地音乐]"); input.focus(); const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set; setter.call(input, "陈绘宁 橘色"); input.dispatchEvent(new Event("input", {bubbles:true}))')
  await waitFor(() => js('document.querySelectorAll(".am-track-row").length === 2'), 'artist and album search')
  await clickText('播放全部 (2)')
  await waitFor(() => js('JSON.parse(localStorage.getItem("bilimusic_player_state"))?.queue.length === 2'), 'filtered play-all queue')
  await js('document.querySelector("[aria-label=清除本地音乐搜索]").click()')
  await clickText('FLAC')
  await waitFor(() => js('document.querySelectorAll(".am-track-row").length === 2'), 'format filter')
  await clickText('全部格式')
  await waitFor(() => js('document.querySelectorAll(".am-track-row").length === 8'), 'clear format filter')
  await openTrack('海岸来信')
  await js('document.querySelector(".player-bar__metadata").click()')
  await waitFor(() => js('document.querySelector(".lyrics-panel__toolbar")?.textContent.includes("本地 LRC")'), 'local sidecar lyrics')
  await waitFor(() => js('document.querySelector(".lyrics-panel__body")?.textContent.includes("把每一个清晨写成信")'), 'sidecar lyric text')
  await visibleLyrics('把每一个清晨写成信')
  await screenshot('local-sidecar-lyrics')
  await closeNowPlaying()
  await openTrack('落日之后')
  if (!(await js('!!document.querySelector(".lyrics-panel")'))) await js('document.querySelector(".player-bar__metadata").click()')
  await waitFor(() => js('document.querySelector(".lyrics-panel__toolbar")?.textContent.includes("内嵌歌词")'), 'embedded lyrics')
  await visibleLyrics('藏在音频里的歌词')
  await screenshot('local-embedded-lyrics')
  await openTrack('夜航')
  await waitFor(() => js('document.querySelector(".lyrics-panel__toolbar")?.textContent.includes("LRCLIB")'), 'backup lyric provider')
  await visibleLyrics('备用歌词源已连接')
  assert.equal(await js('!!document.querySelector(".now-playing-cover--empty")'), true)
  assert.equal(await js('document.querySelectorAll("img.now-playing-cover").length'), 0)
  await screenshot('local-online-lyrics')
  lyricMode = 'offline'
  await openTrack('Blue Hour')
  await waitFor(() => js('document.querySelector(".lyrics-panel__body")?.textContent.includes("歌词暂时无法加载")'), 'retryable lyric error')
  lyricMode = 'online'
  await clickText('重新加载歌词')
  await waitFor(() => js('document.querySelector(".lyrics-panel__toolbar")?.textContent.includes("LRCLIB")'), 'same-track lyric retry')
  await clickText('匹配歌词')
  await js('document.querySelector(".lyrics-drawer__search button").click()')
  await waitFor(() => js('document.querySelectorAll(".lyrics-candidate").length > 0'), 'manual matching results')
  await js('document.querySelector(".lyrics-candidate").click()')
  await waitFor(() => js('!document.querySelector(".lyrics-drawer")'), 'manual lyric selection')
  await closeNowPlaying()
  await js("location.hash='/local-music'; document.documentElement.dataset.theme='light'")
  for (const width of [720, 680]) {
    window.setSize(width, 760)
    await sleep(300)
    const layout = await js('({ viewport:innerWidth, body:document.body.scrollWidth, main:document.querySelector("main").scrollWidth, available:document.querySelector("main").clientWidth, durations:[...document.querySelectorAll(".am-track-row__duration")].map(item=>({text:item.textContent,right:item.getBoundingClientRect().right,width:item.getBoundingClientRect().width,height:item.getBoundingClientRect().height,display:getComputedStyle(item).display,visibility:getComputedStyle(item).visibility})) })')
    assert.ok(layout.body <= layout.viewport, JSON.stringify(layout))
    assert.ok(layout.durations.every(item => item.text !== '--:--' && item.right <= layout.viewport && item.width > 20 && item.height > 8 && item.display !== 'none' && item.visibility === 'visible'), JSON.stringify(layout))
    await screenshot('local-library-' + width)
  }
  const base = path.join(folder, `${fixtures[4].artist} - ${fixtures[4].title}.mp3`)
  for (let index = 1; index <= 101; index++) fs.copyFileSync(base, path.join(folder, `Collection ${index}.mp3`))
  await js('document.querySelector(".local-library__refresh").click()')
  await waitFor(() => js('document.querySelectorAll(".am-track-row").length === 100'), 'bounded large library rendering')
  await clickText('播放全部')
  await waitFor(() => js('JSON.parse(localStorage.getItem("bilimusic_player_state"))?.queue.length === 109'), 'complete play-all queue')
  await clickText('再显示 9 首')
  await waitFor(() => js('document.querySelectorAll(".am-track-row").length === 109'), 'load remaining songs')
  assert.deepEqual(failures, [])
  const result = {
    passed: true, version: app.getVersion(), packaged, releaseDir, testedAt: new Date().toISOString(), lyricRequests,
    testedAsarSha256: packaged ? createHash('sha256').update(require('original-fs').readFileSync(archive)).digest('hex') : null,
    checks: ['real metadata duration in every row', 'embedded title artist album and artwork', 'combined artist and album search', 'filtered play-all queue', 'audio format filter', 'offline sidecar LRC', 'embedded lyrics', 'QQ outage falls back to LRCLIB', 'same-track retry after network recovery', 'manual lyric selection', '720px and 680px duration visibility', 'light and dark themes', 'primary action contrast at least 4.5:1', '100-row initial rendering limit', '109-song complete queue', 'load-more pagination', 'no renderer errors'],
  }
  fs.writeFileSync(path.join(output, 'smoke-error.txt'), '')
  fs.writeFileSync(path.join(output, 'smoke-result.json'), JSON.stringify(result, null, 2) + '\n')
  console.log('LOCAL MUSIC SMOKE PASS', JSON.stringify(result))
  if (!process.argv.includes('--interactive')) app.exit(0)
}

run().catch(error => {
  fs.writeFileSync(path.join(output, 'smoke-error.txt'), String(error.stack || error))
  console.error(error)
  app.exit(1)
})
