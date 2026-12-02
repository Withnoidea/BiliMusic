const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const { readFileSync } = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const vm = require('node:vm')
const ts = require('typescript')

function load(file, mocks = {}) {
  const exports = {}
  const source = ts.transpileModule(readFileSync(file, 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true } }).outputText
  vm.runInNewContext(source, { exports, require: name => mocks[name] || (name.startsWith('.') ? load(path.resolve(path.dirname(file), name + '.ts'), mocks) : require(name)), console, URL, Response, AbortController, setTimeout, clearTimeout, Buffer, process }, { filename: file })
  return exports
}

test('chart admission requires the song, artist, version and close duration together', () => {
  const { scoreSongVideo } = load('src/utils/musicIdentity.ts')
  const song = { title: '晴天', artist: '周杰伦', duration: 269 }
  assert.ok(scoreSongVideo(song, { title: '周杰伦《晴天》官方 MV', artist: '杰威尔音乐', duration: 270 }) > 90)
  for (const candidate of [
    { title: '晴天 Official MV', artist: '其他歌手', duration: 269 },
    { title: '周杰伦《晴天》翻唱', artist: 'Cover', duration: 269 },
    { title: '周杰伦《晴天》Remix', artist: '周杰伦', duration: 269 },
    { title: '周杰伦《晴天》现场', artist: '周杰伦', duration: 269 },
    { title: '周杰伦《晴天》歌曲解析', artist: '周杰伦', duration: 269 },
    { title: '周杰伦《晴天》完整专辑', artist: '周杰伦', duration: 600 },
    { title: '周杰伦《稻香》官方 MV', artist: '周杰伦', duration: 269 },
    { title: '周杰伦《晴天》官方 MV', artist: '周杰伦', duration: 30 },
  ]) assert.equal(scoreSongVideo(song, candidate), null, candidate.title)
  assert.equal(scoreSongVideo({ title: 'Love', artist: 'Adele', duration: 200 }, { title: 'Lovely Adeles Official MV', artist: 'Other', duration: 200 }), null)
})

test('artwork matching normalizes feat labels but rejects a different artist or recording', () => {
  const { scoreArtworkSong } = load('src/utils/musicIdentity.ts')
  const song = { title: '2U (feat. Justin Bieber)', artist: 'David Guetta / Justin Bieber', duration: 194 }
  assert.ok(scoreArtworkSong(song, { title: '2U', artist: 'David Guetta', duration: 195 }) > 95)
  assert.equal(scoreArtworkSong(song, { title: '2U', artist: 'Other', duration: 194 }), null)
  assert.equal(scoreArtworkSong(song, { title: '2U Remix', artist: 'David Guetta', duration: 194 }), null)
  assert.equal(scoreArtworkSong(song, { title: '2U', artist: 'David Guetta', duration: 240 }), null)
})

test('public chart parsing preserves rank order, tolerates one failed provider and uses cached charts offline', async t => {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-chart-'))
  t.after(() => fs.rm(dir, { recursive: true, force: true }))
  const calls = []
  const rows = [1, 2, 3].map(id => ({ id, name: 'Song ' + id, ar: [{ name: 'Singer' }], al: { name: 'Album', picUrl: '' }, dt: 200000 }))
  const mocks = { electron: { app: { getPath: () => dir }, net: { fetch: async (url, options) => {
    assert.equal(options.credentials, 'omit')
    calls.push(url)
    if (url.includes('c.y.qq.com')) throw new Error('provider offline')
    if (url.includes('/song/detail')) return Response.json({ code: 200, songs: [...rows].reverse() })
    return Response.json({ code: 200, playlist: { updateTime: 123, tracks: [], trackIds: rows.map(row => ({ id: row.id })) } })
  } } }, './security': { assertTrustedSender() {} } }
  const service = load('electron/musicCatalog.ts', mocks)
  const snapshot = await service.publicCharts()
  assert.equal(snapshot.songs.filter(song => song.chartId === 'netease-hot')[0].title, 'Song 1')
  assert.equal(snapshot.songs.filter(song => song.chartId === 'netease-hot')[2].rank, 3)
  assert.deepEqual(Array.from(snapshot.unavailable), ['QQ音乐热歌榜'])
  const count = calls.length
  await service.publicCharts()
  assert.equal(calls.length, count, 'fresh chart cache avoids extra network requests')
  const cache = path.join(dir, 'public-music-charts.json')
  const saved = JSON.parse(await fs.readFile(cache, 'utf8'))
  saved.fetchedAt = Date.now() - 2 * 60 * 60 * 1000
  await fs.writeFile(cache, JSON.stringify(saved))
  const offline = load('electron/musicCatalog.ts', { ...mocks, electron: { ...mocks.electron, net: { fetch: async () => { throw new Error('offline') } } } })
  assert.equal((await offline.publicCharts()).stale, true)
})

test('chart IPC rejects an untrusted sender before fetching any public data', async () => {
  const handlers = new Map()
  let calls = 0
  const service = load('electron/musicCatalog.ts', { electron: { ipcMain: { handle: (name, handler) => handlers.set(name, handler) }, net: { fetch: async () => { calls++ } } }, './security': { assertTrustedSender() { throw new Error('untrusted') } } })
  service.registerMusicCatalogHandlers()
  assert.throws(() => handlers.get('music-catalog:charts')({}), /untrusted/)
  assert.equal(calls, 0)
})

const imageMock = { createFromBuffer: () => ({ isEmpty: () => false, getSize: () => ({ width: 300, height: 300 }), resize: () => ({ toDataURL: () => 'data:image/png;base64,cHVibGljLWFydHdvcms=' }) }) }

test('artwork downloader only accepts HTTPS music-image CDNs without credentials', () => {
  const service = load('electron/artwork.ts', { electron: {}, './musicCatalog': {}, './security': {} })
  assert.ok(service.artworkImageUrl('https://p1.music.126.net/album.jpg'))
  assert.ok(service.artworkImageUrl('https://y.gtimg.cn/cover.jpg'))
  for (const url of ['http://p1.music.126.net/album.jpg', 'https://y.gtimg.cn.evil.test/x', 'https://user:password@y.gtimg.cn/x', 'https://localhost/x', 'file:///secret', 'data:image/svg+xml,test']) assert.equal(service.artworkImageUrl(url), null)
})

test('WebP artwork identifies bounded dimensions and rejects truncated or unrelated content', () => {
  const { webpDimensions } = load('electron/artwork.ts', { electron: {}, './musicCatalog': {}, './security': {} })
  const bytes = Buffer.alloc(30)
  bytes.write('RIFF'); bytes.writeUInt32LE(22, 4); bytes.write('WEBPVP8X', 8); bytes.writeUIntLE(299, 24, 3); bytes.writeUIntLE(299, 27, 3)
  assert.equal(webpDimensions(bytes).width, 300)
  assert.equal(webpDimensions(bytes).height, 300)
  assert.equal(webpDimensions(bytes.subarray(0, 25)), null)
  assert.equal(webpDimensions(Buffer.from('<svg onload="alert(1)"></svg>')), null)
})

test('artwork requests deduplicate, persist the matched cover and remain available offline', async t => {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-artwork-'))
  t.after(() => fs.rm(dir, { recursive: true, force: true }))
  let searches = 0, images = 0
  const mocks = { electron: { app: { getPath: () => dir }, nativeImage: imageMock, net: { fetch: async (_url, options) => { images++; assert.equal(options.credentials, 'omit'); assert.equal(options.redirect, 'error'); return new Response('image', { headers: { 'content-type': 'image/png' } }) } } }, './security': {}, './musicCatalog': { catalogJson: async () => { searches++; return { code: 0, data: { song: { list: [{ songid: 1, songname: 'Song', singer: [{ name: 'Singer' }], albumname: 'Album', interval: 200, albummid: 'TestAlbum' }] } } } } } }
  const service = load('electron/artwork.ts', mocks)
  const input = { title: 'Song', artist: 'Singer', duration: 200 }
  const results = await Promise.all([service.lookupArtwork(input), service.lookupArtwork(input), service.lookupArtwork(input)])
  assert.ok(results.every(result => result?.source === 'qq'))
  assert.equal(searches, 1)
  assert.equal(images, 1)
  const offline = load('electron/artwork.ts', { ...mocks, './musicCatalog': { catalogJson: async () => { throw new Error('offline') } } })
  assert.equal((await offline.lookupArtwork(input)).dataUrl, results[0].dataUrl)
  assert.equal(images, 1)
})

test('artwork lookup rejects a wrong singer and unsafe images, caches misses and validates IPC input', async t => {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-artwork-miss-'))
  t.after(() => fs.rm(dir, { recursive: true, force: true }))
  let searches = 0, imageRequests = 0
  const service = load('electron/artwork.ts', {
    electron: { app: { getPath: () => dir }, nativeImage: imageMock, net: { fetch: async () => { imageRequests++; throw new Error('must not fetch an untrusted or unrelated cover') } } },
    './security': {},
    './musicCatalog': { neteaseSong: value => value, catalogJson: async url => { searches++; return url.includes('qq.com') ? { code: 0, data: { song: { list: [{ songid: 1, songname: 'Song', singer: [{ name: 'Other' }], interval: 200, albummid: 'OtherAlbum' }] } } } : { result: { songs: [{ id: 'netease:1', title: 'Song', artist: 'Singer', duration: 200, album: '', coverUrl: 'https://localhost/unsafe.jpg' }] } } } },
  })
  const input = { title: 'Song', artist: 'Singer', duration: 200 }
  assert.equal(await service.lookupArtwork(input), null)
  assert.equal(await service.lookupArtwork(input), null)
  assert.equal(searches, 2)
  assert.equal(imageRequests, 0)
  await assert.rejects(service.lookupArtwork({ ...input, title: 'x'.repeat(201) }), /无效/)
  await assert.rejects(service.lookupArtwork({ ...input, duration: NaN }), /无效/)
})

test('online cover downloads are limited to two simultaneous tasks', async t => {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-artwork-queue-'))
  t.after(() => fs.rm(dir, { recursive: true, force: true }))
  let active = 0, maximum = 0
  const service = load('electron/artwork.ts', {
    electron: { app: { getPath: () => dir }, nativeImage: imageMock, net: { fetch: async () => { active++; maximum = Math.max(maximum, active); await new Promise(resolve => setTimeout(resolve, 10)); active--; return new Response('image', { headers: { 'content-type': 'image/png' } }) } } },
    './security': {}, './musicCatalog': { catalogJson: async value => { const n = new URL(value).searchParams.get('w').match(/Song (\d+)/)[1]; return { code: 0, data: { song: { list: [{ songid: n, songname: 'Song ' + n, singer: [{ name: 'Singer' }], interval: 200, albummid: 'Album' + n }] } } } } },
  })
  const results = await Promise.all(Array.from({ length: 8 }, (_, n) => service.lookupArtwork({ title: 'Song ' + n, artist: 'Singer', duration: 200 })))
  assert.ok(results.every(Boolean))
  assert.equal(maximum, 2)
})
