// Optional live, read-only probe. Uses a new profile, public metadata and no user music/account.
const { app, ipcMain, net } = require('electron')
const fs = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require('typescript')
const root = path.resolve(__dirname, '..')
const output = path.join(root, 'artifacts/qa-public-music')
fs.mkdirSync(output, { recursive: true })
const profile = fs.mkdtempSync(path.join(output, 'profile-'))
app.setPath('userData', profile)
const diagnostics = []
const originalFetch = net.fetch.bind(net)
net.fetch = async (url, options) => {
  const response = await originalFetch(url, options)
  if (/\/search\/get|\/soso\/|gtimg.cn|music.126.net/.test(String(url))) {
    const entry = { url: String(url), status: response.status, type: response.headers.get('content-type') }
    if (/\/search\/get|\/soso\//.test(String(url))) {
      try { const data = await response.clone().json(); entry.songs = (data.result?.songs || data.data?.song?.list || []).slice(0, 3).map(song => ({ title: song.name || song.songname, artist: song.artists || song.singer, duration: song.duration || song.interval, album: song.albumname || song.album?.name })) } catch {}
    }
    diagnostics.push(entry)
  }
  return response
}
const modules = new Map(), handlers = new Map()
const bridge = { request: value => handlers.get('bili:request')({ senderFrame: { url: 'app://local/index.html' }, sender: { isDestroyed: () => false } }, value) }
function load(file) {
  file = path.resolve(root, file)
  if (modules.has(file)) return modules.get(file)
  const exports = {}
  modules.set(file, exports)
  const source = ts.transpileModule(fs.readFileSync(file, 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true } }).outputText
  const requireModule = name => name === 'electron' ? { ...require('electron'), ipcMain: { ...ipcMain, handle: (key, handler) => handlers.set(key, handler) } } : name.startsWith('@/') ? load('src/' + name.slice(2) + '.ts') : name.startsWith('.') ? load(path.resolve(path.dirname(file), name + '.ts')) : require(name)
  vm.runInNewContext(source, { exports, require: requireModule, console, process, Buffer, URL, URLSearchParams, Response, Headers, AbortController, AbortSignal, setTimeout, clearTimeout, setInterval, clearInterval, TextEncoder, TextDecoder, window: { electronAPI: { biliApi: bridge } } }, { filename: file })
  return exports
}
app.whenReady().then(async () => {
  const report = { checkedAt: new Date().toISOString(), isolatedProfile: true, charts: [], artwork: null, bilibiliMatches: [], limitations: [] }
  try {
    const snapshot = await load('electron/musicCatalog.ts').publicCharts()
    report.charts = [...new Set(snapshot.songs.map(song => song.chartName))].map(name => ({ name, songs: snapshot.songs.filter(song => song.chartName === name).length }))
    report.unavailable = snapshot.unavailable
    const artwork = await load('electron/artwork.ts').lookupArtwork({ title: '2U (feat. Justin Bieber)', artist: 'David Guetta / Justin Bieber', duration: 194 })
    report.artwork = artwork ? { source: artwork.source, title: artwork.title, artist: artwork.artist, decodedImageBytes: Buffer.from(artwork.dataUrl.split(',')[1], 'base64').length } : null
    const native = load('electron/biliApi.ts')
    native.registerBiliApiHandlers()
    await native.initializeBiliAuth()
    const renderer = load('src/services/bilibiliApi.ts')
    const { scoreSongVideo } = load('src/utils/musicIdentity.ts')
    const { parseDuration } = load('src/utils/duration.ts')
    for (const song of snapshot.songs.slice(0, 8)) {
      try {
        const response = await renderer.searchVideo(`${song.title} ${song.artist.split(' / ')[0]}`, 1, 20, { order: 'totalrank' })
        const candidate = response.result?.find(video => scoreSongVideo(song, { title: video.title, artist: video.author, duration: parseDuration(video.duration) }) !== null)
        if (candidate) report.bilibiliMatches.push({ song: song.title, artist: song.artist, chart: song.chartName, bvid: candidate.bvid, videoTitle: candidate.title.replace(/<[^>]*>/g, ''), duration: parseDuration(candidate.duration) })
      } catch (error) { report.limitations.push(String(error.message || error)); break }
      await new Promise(resolve => setTimeout(resolve, 500))
    }
  } catch (error) { report.limitations.push(String(error.message || error)) }
  report.passed = report.charts.length > 0 && Boolean(report.artwork) && report.bilibiliMatches.length > 0
  report.artworkDiagnostics = diagnostics
  fs.writeFileSync(path.join(output, 'live-result.json'), JSON.stringify(report, null, 2))
  console.log(JSON.stringify(report, null, 2))
  app.exit(report.passed ? 0 : 1)
}).catch(error => { console.error(error); app.exit(1) })
