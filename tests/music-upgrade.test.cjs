const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const { readFileSync } = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require('typescript')
const { execFileSync } = require('node:child_process')
const electronRequest = require('./fixtures/electronRequest.cjs')
function load(file, mocks = {}) {
  const source = ts.transpileModule(readFileSync(path.resolve(file), 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true } }).outputText
  const exports = {}
  vm.runInNewContext(source, { exports, require: name => mocks[name] || (name.startsWith('@/') ? load(path.resolve('src', name.slice(2) + '.ts'), mocks) : name.startsWith('.') ? load(path.resolve(path.dirname(file), name + '.ts'), mocks) : require(name)), console, process, Buffer, URL, Response, AbortController, setTimeout, clearTimeout, ...mocks.globals }, { filename: file })
  return exports
}
const duration = load('src/utils/duration.ts')
const video = (id, changes = {}) => ({ bvid: id, aid: 1, title: '原创歌曲 Live', desc: '', duration: 180, pic: '', ownerName: 'Artist', ownerMid: 1, cid: 1, stat: { view: 1000, like: 10, favorite: 5 }, ...changes })
const api = (mocks = {}, globals = {}) => load('src/services/api.ts', { '@/utils/duration': duration, '@/services/bilibiliApi': mocks, globals })

test('natural end: repeat-one takes precedence, list loops with/without shuffle, sequential stops', () => {
  const { trackEndAction, shuffledFrom } = load('src/utils/playQueue.ts')
  assert.equal(trackEndAction('one', false, 0, -1), 'replay')
  assert.equal(trackEndAction('all', false, 3, 0), 'stop')
  assert.equal(trackEndAction('all', true, 0, -1), 'stop')
  for (const shuffled of [false, true]) {
    const tracks = ['a', 'b', 'c'].map(id => ({ id }))
    const queue = shuffled ? shuffledFrom(tracks, 'a') : tracks
    let index = 0
    const visited = []
    for (let count = 0; count < 3; count++) { visited.push(queue[index].id); index = trackEndAction('all', true, queue.length, index) }
    assert.equal(new Set(visited).size, 3)
    assert.equal(index, 0)
    assert.equal(trackEndAction('none', true, 3, 2), 'stop')
  }
  assert.equal(trackEndAction('all', true, 1, 0), 0)
  assert.equal(trackEndAction('none', true, 1, 0), 'stop')
})

test('music cleaning enforces inclusive duration, title/description blacklist, category and weighting', () => {
  const { cleanMusicVideos, musicScore } = api()
  const list = [video('short', { duration: 59 }), video('long', { duration: 601 }), video('unknown', { duration: 0 }), video('bad', { desc: '这是一个乐理教学' }), video('review', { title: 'MV 解说' }), video('unrelated', { title: '今日美食' }), video('trailer', { title: 'Official Live Trailer' }), video('min', { duration: 60 }), video('max', { duration: 600 }), video('min'), video('seen')]
  assert.deepEqual(Array.from(cleanMusicVideos(list, new Set(['seen'])), item => item.bvid), ['min', 'max'])
  assert.ok(musicScore(video('cover', { title: 'Cover', musicCategory: true })) > musicScore(video('plain', { title: '晴天', musicCategory: true })))
  assert.equal(cleanMusicVideos([video('html', { title: '<em>MV</em> 翻唱' })])[0].title, 'MV 翻唱')
})

test('chart refresh admits only matched songs, preserves provenance and never repeats seen videos', async () => {
  const calls = [], values = new Map()
  const songs = Array.from({ length: 50 }, (_, i) => ({ id: 'song-' + i, title: 'Chart Song ' + i, artist: 'Singer', album: 'Album', duration: 200, coverUrl: '', chartId: 'netease-hot', chartName: '网易云热歌榜', chartUrl: 'https://music.163.com/', rank: i + 1, updatedAt: 1 }))
  const service = api({ searchVideo: async (keyword, page, _size, filters) => {
    calls.push({ keyword, page, filters })
    const id = keyword.match(/Song (\d+)/)[1]
    return { result: [
      { bvid: 'junk-' + id, title: 'Unrelated Official MV', author: 'Singer', duration: '03:20', play: 99999999 },
      { bvid: 'BVchart' + id, title: keyword + ' Official MV', author: 'Uploader', duration: '03:20', description: '', pic: '', play: 20 },
    ] }
  } }, {
    window: { electronAPI: { musicCatalog: { charts: async () => ({ songs, stale: false }) } } },
    localStorage: { getItem: key => values.get(key) || null, setItem: (key, value) => values.set(key, value) },
    setTimeout: callback => setTimeout(callback, 0),
  })
  const seen = new Set()
  const first = await service.getMusicFeed({ mode: 'recommend', seed: 10, seenTrackIds: seen, limit: 12 })
  first.forEach(item => seen.add(item.bvid))
  const second = await service.getMusicFeed({ mode: 'discover', seed: 22, seenTrackIds: seen, limit: 12 })
  assert.equal(first.length, 12)
  assert.equal(second.length, 12)
  assert.ok(second.every(item => !seen.has(item.bvid)))
  assert.ok([...first, ...second].every(item => item.bvid.startsWith('BVchart') && item.recommendation.chartName === '网易云热歌榜' && item.ownerName === 'Singer'))
  assert.ok(calls.every(call => call.filters.order === 'totalrank' && call.page === 1))
  second.forEach(item => seen.add(item.bvid))
  for (const seed of [23, 24]) {
    const next = await service.getMusicFeed({ mode: 'discover', seed, seenTrackIds: seen, limit: 12 })
    assert.equal(next.length, 12, 'already-seen cached matches must not consume the new-search budget')
    next.forEach(item => { assert.ok(!seen.has(item.bvid)); seen.add(item.bvid) })
  }
  const mix = service.mixMusicPools([[video('a'), video('b')], [video('a'), video('c')]], new Set(), 3)
  assert.equal(new Set(mix.map(item => item.bvid)).size, 3)
})

test('default settings migrate to MP3 while an explicit M4A preference survives', () => {
  let raw = '{}'
  const storage = load('src/utils/storage.ts', { globals: { localStorage: { getItem: () => raw, setItem() {} } } })
  assert.equal(storage.loadAppSettings().downloadFormat, 'mp3')
  raw = '{"downloadFormat":"m4a"}'
  assert.equal(storage.loadAppSettings().downloadFormat, 'm4a')
  raw = '{"downloadFormat":"exe"}'
  assert.equal(storage.loadAppSettings().downloadFormat, 'mp3')
})

test('failed download jobs can be removed from the persisted queue', async () => {
  const values = new Map()
  const downloadManager = load('src/services/downloadManager.ts', {
    react: { useSyncExternalStore: (_subscribe, getSnapshot) => getSnapshot() },
    '@/utils/storage': { loadAppSettings: () => ({}) },
    '@/services/api': { extractAudio: async () => { throw new Error('unused') } },
    globals: {
      localStorage: { getItem: key => values.get(key) || null, setItem: (key, value) => values.set(key, value) },
      window: { electronAPI: undefined, dispatchEvent() {} },
    },
  })
  const track = { id: 'BVfailed', title: 'Track', artist: 'Artist' }
  await assert.rejects(downloadManager.downloadSingleTrack(track))
  assert.equal(downloadManager.useDownloadQueue().length, 1)
  assert.equal(await downloadManager.removeDownloadJob('BVfailed'), true)
  assert.equal(downloadManager.useDownloadQueue().length, 0)
  assert.equal(await downloadManager.removeDownloadJob('BVfailed'), false)
})

test('queued and resolving downloads can be cancelled and removed', async () => {
  const values = new Map()
  const resolvers = new Map()
  const downloadManager = load('src/services/downloadManager.ts', {
    react: { useSyncExternalStore: (_subscribe, getSnapshot) => getSnapshot() },
    '@/utils/storage': { loadAppSettings: () => ({}) },
    '@/services/api': { extractAudio: id => new Promise(resolve => { resolvers.set(id, resolve) }) },
    globals: {
      localStorage: { getItem: key => values.get(key) || null, setItem: (key, value) => values.set(key, value) },
      window: { electronAPI: { biliApi: {} }, dispatchEvent() {} },
    },
  })
  const resolvingTrack = { id: 'BVresolving', title: 'Resolving', artist: 'Artist' }
  const secondResolvingTrack = { id: 'BVsecond', title: 'Second', artist: 'Artist' }
  const queuedTrack = { id: 'BVqueued', title: 'Queued', artist: 'Artist' }
  const resolving = downloadManager.downloadSingleTrack(resolvingTrack)
  const secondResolving = downloadManager.downloadSingleTrack(secondResolvingTrack)
  const queued = downloadManager.downloadSingleTrack(queuedTrack)
  const queuedResult = assert.rejects(queued, /已取消/)
  assert.equal(await downloadManager.removeDownloadJob(queuedTrack.id), true)
  await queuedResult
  assert.deepEqual(Array.from(downloadManager.useDownloadQueue(), job => job.id), [resolvingTrack.id, secondResolvingTrack.id])
  const resolvingResult = assert.rejects(resolving, /已取消/)
  assert.equal(await downloadManager.removeDownloadJob(resolvingTrack.id), true)
  const secondResolvingResult = assert.rejects(secondResolving, /已取消/)
  assert.equal(await downloadManager.removeDownloadJob(secondResolvingTrack.id), true)
  resolvers.get(resolvingTrack.id)({ audioUrl: 'https://audio.example/unused' })
  resolvers.get(secondResolvingTrack.id)({ audioUrl: 'https://audio.example/unused' })
  await resolvingResult
  await secondResolvingResult
  assert.equal(downloadManager.useDownloadQueue().length, 0)
})

test('active downloads are cancelled in Electron and removed from the queue', async () => {
  const values = new Map()
  let resolveStarted, rejectDownload
  let cancelledFilename
  const started = new Promise(resolve => { resolveStarted = resolve })
  const downloadManager = load('src/services/downloadManager.ts', {
    react: { useSyncExternalStore: (_subscribe, getSnapshot) => getSnapshot() },
    '@/utils/storage': { loadAppSettings: () => ({}) },
    '@/services/api': { extractAudio: async () => ({ audioUrl: 'https://upos.test.bilivideo.com/audio' }) },
    globals: {
      localStorage: { getItem: key => values.get(key) || null, setItem: (key, value) => values.set(key, value) },
      window: {
        electronAPI: { biliApi: {
          onDownloadProgress: () => () => {},
          downloadAudio: () => { resolveStarted(); return new Promise((_resolve, reject) => { rejectDownload = reject }) },
          cancelDownloadAudio: async filename => { cancelledFilename = filename; return true },
        } },
        dispatchEvent() {},
      },
    },
  })
  const track = { id: 'BVactive', title: 'Active', artist: 'Artist', coverUrl: '' }
  const active = downloadManager.downloadSingleTrack(track)
  const activeResult = assert.rejects(active, /已取消/)
  await started
  const removal = downloadManager.removeDownloadJob(track.id)
  assert.equal(cancelledFilename.endsWith('.mp3'), true)
  rejectDownload(new Error('aborted'))
  assert.equal(await removal, true)
  await activeResult
  assert.equal(downloadManager.useDownloadQueue().length, 0)
})
test('real FFmpeg export contains MP3 audio, ID3 title/artist/album/cover and final-size integrity receipt', async () => {
  await fs.mkdir(path.resolve('artifacts'), { recursive: true })
  const root = await fs.mkdtemp(path.resolve('artifacts/mp3-test-'))
  const handlers = new Map(), protocols = new Map(), reports = []
  const source = await fs.readFile('tests/fixtures/silence.m4a')
  const cover = await fs.readFile('electron/icon.png')
  const electron = {
    app: { getPath: () => root },
    ipcMain: { handle: (name, fn) => handlers.set(name, fn) },
    protocol: { handle: (name, fn) => protocols.set(name, fn) },
    net: {
      request: electronRequest(async () => new Response(source, { headers: { 'content-type': 'audio/mp4', 'content-length': String(source.length) } })),
      fetch: async () => new Response(cover, { headers: { 'content-type': 'image/png', 'content-length': String(cover.length) } }),
    },
  }
  const transcode = load('electron/transcode.ts', { electron })
  const security = load('electron/security.ts', { electron })
  load('electron/downloads.ts', { electron, './security': security, './transcode': transcode }).registerDownloadHandlers()
  const event = { senderFrame: { url: 'app://local/index.html' }, sender: { isDestroyed: () => false, send: (_channel, data) => reports.push(data) } }
  const invoke = (name, ...args) => handlers.get('bili:' + name)(event, ...args)
  try {
    const metadata = { title: '测试歌曲', artist: '测试歌手', album: '测试专辑', coverUrl: 'https://i0.hdslb.com/cover.png' }
    const result = await invoke('downloadAudio', 'https://test.bilivideo.com/audio', 'test.mp3', undefined, metadata)
    const bytes = await fs.readFile(result.filePath)
    assert.equal(bytes.length, result.size)
    assert.notEqual(bytes.length, source.length)
    assert.equal(bytes.toString('ascii', 0, 3), 'ID3')
    for (const frame of ['TIT2', 'TPE1', 'TALB', 'APIC']) assert.ok(bytes.includes(Buffer.from(frame)), frame)
    for (const text of [metadata.title, metadata.artist, metadata.album]) assert.ok(bytes.includes(Buffer.from(text, 'utf16le')), text)
    assert.ok(bytes.includes(Buffer.from('image/jpeg')))
    execFileSync(require('ffmpeg-static'), ['-v', 'error', '-i', result.filePath, '-map', '0:a:0', '-f', 'null', '-'], { windowsHide: true })
    assert.ok(reports.some(item => item.phase === 'transcoding'))
    assert.equal(reports.at(-1).percent, 100)
    const local = await invoke('localAudio', 'test.mp3', undefined, result.size)
    assert.ok(local)
    const response = await protocols.get('bilimusic-audio')({ url: local, method: 'GET', headers: new Headers({ range: 'bytes=0-15' }) })
    assert.equal(response.status, 206)
    assert.equal(response.headers.get('content-type'), 'audio/mpeg')
    await response.arrayBuffer()
    await fs.writeFile(result.filePath, Buffer.alloc(result.size))
    assert.equal(await invoke('localAudio', 'test.mp3', undefined, result.size), null)
    for (const [index, coverUrl] of ['https://y.gtimg.cn/chart.jpg', 'https://p1.music.126.net/album.jpg'].entries()) {
      const chart = await invoke('downloadAudio', 'https://test.bilivideo.com/audio', `chart-${index}.mp3`, undefined, { ...metadata, coverUrl })
      assert.ok((await fs.readFile(chart.filePath)).includes(Buffer.from('APIC')), 'public chart album cover is embedded in downloaded MP3')
    }
    await assert.rejects(invoke('downloadAudio', 'https://test.bilivideo.com/audio', 'bad.mp3', undefined, { ...metadata, coverUrl: 'https://evil.test/cover' }))
    assert.ok(!(await fs.readdir(path.dirname(result.filePath))).some(name => name.includes('.part')))
    assert.throws(() => transcode.validateMetadata({ title: 'bad\0tag' }))
    assert.doesNotThrow(() => security.validateAudioFilename('song.mp3'))
  } finally {
    assert.ok(root.startsWith(path.resolve('artifacts') + path.sep))
    await fs.rm(root, { recursive: true, force: true })
  }
})
