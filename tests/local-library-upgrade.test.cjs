const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const { readFileSync, existsSync } = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const vm = require('node:vm')
const { spawnSync } = require('node:child_process')
const ts = require('typescript')

function load(file, mocks = {}, globals = {}) {
  const source = ts.transpileModule(readFileSync(path.resolve(file), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true },
  }).outputText
  const exports = {}
  vm.runInNewContext(source, {
    exports,
    require: name => {
      if (mocks[name]) return mocks[name]
      if (name.startsWith('@/')) return load(path.resolve('src', name.slice(2) + '.ts'), mocks, globals)
      if (name === 'node:fs') return { ...require(name), watch: () => ({ on() {}, close() {} }) }
      if (name === 'music-metadata') return { parseFile: (...args) => import('music-metadata').then(metadata => metadata.parseFile(...args)) }
      if (name.startsWith('.')) {
        const dependency = path.resolve(path.dirname(file), name + '.ts')
        if (existsSync(dependency)) return load(dependency, mocks, globals)
      }
      return require(name)
    },
    Buffer, URL, Headers, Request, Response, TextDecoder, Uint8Array, AbortController, setTimeout, clearTimeout, console, process,
    ...globals,
  }, { filename: file })
  return exports
}

const trusted = { senderFrame: { url: 'app://local/index.html' } }
const untrusted = { senderFrame: { url: 'https://untrusted.example' } }

test('local MP3 metadata supplies real duration, tags, artwork and offline sidecar/embedded lyrics', async () => {
  const userData = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-metadata-'))
  const folder = path.join(userData, "Singer's collection")
  await fs.mkdir(folder)
  const file = path.join(folder, '01 - Wrong filename.mp3')
  const sidecar = path.join(folder, '01 - Wrong filename.lrc')
  const conversion = spawnSync(require('ffmpeg-static'), [
    '-hide_banner', '-loglevel', 'error', '-i', 'tests/fixtures/silence.m4a', '-i', 'electron/icon.png',
    '-map', '0:a', '-map', '1:v', '-t', '3.5', '-c:a', 'libmp3lame', '-q:a', '4', '-c:v', 'copy',
    '-disposition:v:0', 'attached_pic', '-metadata', 'title=Actual title', '-metadata', 'artist=Actual singer',
    '-metadata', 'album=Local album', '-metadata', 'lyrics=[00:00.50]Embedded line', file,
  ], { encoding: 'utf8', windowsHide: true })
  assert.equal(conversion.status, 0, conversion.stderr)
  const handlers = new Map()
  const protocols = new Map()
  const electron = {
    app: { getPath: () => userData }, BrowserWindow: class {},
    ipcMain: { handle: (name, callback) => handlers.set(name, callback) },
    protocol: { handle: (name, callback) => protocols.set(name, callback) },
    dialog: { showOpenDialog: async () => ({ canceled: false, filePaths: [folder] }) },
  }
  load('electron/localMusicApi.ts', { electron }).registerLocalMusicHandlers(() => ({}))
  try {
    const library = await handlers.get('local-music:select-folder')(trusted)
    const track = library.tracks[0]
    assert.equal(track.title, 'Actual title')
    assert.equal(track.artist, 'Actual singer')
    assert.equal(track.album, 'Local album')
    assert.equal(track.audioFormat, 'MP3')
    assert.ok(track.duration > 3.4 && track.duration < 3.7, String(track.duration))
    assert.match(track.coverUrl, /^bilimusic-local-audio:\/\/artwork\/[a-f0-9]{64}$/)
    assert.equal(library.scanWarnings.length, 0)
    const artwork = await protocols.get('bilimusic-local-audio')(new Request(track.coverUrl))
    assert.equal(artwork.status, 200)
    assert.equal(artwork.headers.get('content-type'), 'image/png')
    assert.deepEqual(Buffer.from(await artwork.arrayBuffer()), readFileSync('electron/icon.png'))
    const embedded = await handlers.get('local-music:get-lyrics')(trusted, track.id)
    assert.equal(embedded.source, 'embedded')
    assert.match(embedded.content, /Embedded line/)
    await fs.writeFile(sidecar, '\ufeff[00:00.00]本地歌词优先\n[00:01.50]Second line', 'utf8')
    const local = await handlers.get('local-music:get-lyrics')(trusted, track.id)
    assert.equal(local.source, 'local')
    assert.match(local.content, /本地歌词优先/)
    await fs.writeFile(sidecar, Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from('[00:00.00]UTF16 歌词', 'utf16le')]))
    assert.match((await handlers.get('local-music:get-lyrics')(trusted, track.id)).content, /UTF16 歌词/)
    await assert.rejects(handlers.get('local-music:get-lyrics')(untrusted, track.id))
    await assert.rejects(handlers.get('local-music:get-lyrics')(trusted, '../../private.lrc'))
    assert.equal(await handlers.get('local-music:get-lyrics')(trusted, 'local-' + '0'.repeat(64)), null)
    const repeated = await handlers.get('local-music:list')(trusted)
    assert.equal(repeated.tracks[0].duration, track.duration)
  } finally {
    assert.ok(userData.startsWith(path.join(os.tmpdir(), 'bilimusic-metadata-')))
    await fs.rm(userData, { recursive: true, force: true })
  }
})

test('metadata caching reuses unchanged tags and invalidates when file size or mtime changes', async () => {
  let size = 10
  let calls = 0
  const metadata = load('electron/localMusicMetadata.ts', {
    'node:fs/promises': { stat: async () => ({ size, mtimeMs: size }) },
    'music-metadata': { parseFile: async () => { calls++; return { common: { title: 'Cached', lyrics: [] }, format: { duration: size } } } },
    './security': { isWithin: () => true },
  })
  const first = await metadata.readLocalMetadata('song.mp3')
  const repeated = await metadata.readLocalMetadata('song.mp3')
  assert.equal(first.duration, 10)
  assert.equal(repeated.duration, 10)
  assert.equal(calls, 1)
  size = 20
  assert.equal((await metadata.readLocalMetadata('song.mp3')).duration, 20)
  assert.equal(calls, 2)
})

test('local lyric files resolving outside the selected folder are never read', async () => {
  const folder = path.resolve('approved-library')
  const file = path.join(folder, 'Song.mp3')
  let reads = 0
  const metadata = load('electron/localMusicMetadata.ts', {
    'node:fs/promises': {
      realpath: async target => /\.lrc$/i.test(target) ? path.resolve('private/Song.lrc') : target,
      stat: async () => ({ size: 50, mtimeMs: 1, isFile: () => true }),
      readFile: async () => { reads++; return Buffer.from('private data') },
    },
    'music-metadata': { parseFile: async () => ({ common: {}, format: {} }) },
    './security': { isWithin: (root, target) => target.startsWith(root + path.sep) },
  })
  assert.equal(await metadata.readLocalLyrics(folder, file), null)
  assert.equal(reads, 0)
})

test('local library search combines title, artist and album, sorts numerically and never mutates its input', () => {
  const { filterLocalTracks, formatLibraryDuration } = load('src/utils/localLibrary.ts')
  const tracks = [
    { id: 'a', title: 'Song 10', artist: 'Alice', album: 'Winter', duration: 160, audioFormat: 'MP3' },
    { id: 'b', title: 'Song 2', artist: 'Bob', album: 'Summer', duration: 240, audioFormat: 'FLAC' },
    { id: 'c', title: 'Song 1', artist: 'Alice', album: 'Summer', duration: 0, audioFormat: 'MP3' },
  ]
  assert.equal(filterLocalTracks(tracks, 'ＡＬＩＣＥ summer', 'all', 'title')[0].id, 'c')
  assert.equal(filterLocalTracks(tracks, '', 'FLAC', 'title')[0].id, 'b')
  assert.equal(filterLocalTracks(tracks, '', 'all', 'duration')[0].id, 'b')
  assert.equal(filterLocalTracks(tracks, '', 'all', 'title').map(track => track.id).join(','), 'c,b,a')
  assert.equal(tracks.map(track => track.id).join(','), 'a,b,c')
  assert.equal(formatLibraryDuration(3661), '1 小时 1 分钟')
  assert.equal(formatLibraryDuration(25), '25 秒')
})

function provider(fetcher) {
  const handlers = new Map()
  load('electron/lyricsApi.ts', {
    electron: { ipcMain: { handle: (name, callback) => handlers.set(name, callback) }, net: { fetch: fetcher } },
    './security': { assertTrustedSender: event => assert.equal(event.senderFrame.url, trusted.senderFrame.url) },
  }).registerLyricsApiHandlers()
  return handlers
}

const song = { id: 23, name: 'Song', singer: ['Singer'], album: 'Album', mid: '', album_mid: '', duration: 180, image: '' }
const track = { id: 'local-' + 'a'.repeat(64), title: 'Song', artist: 'Singer', album: 'Album', duration: 180, isLocal: true, lyricSearchQuery: 'Singer - Song' }

test('QQ lyric search accepts the current data.items envelope and legacy arrays', async () => {
  let legacy = false
  const handlers = provider(async url => url.startsWith('https://lrclib.net/')
    ? Response.json([])
    : Response.json({ code: 1, data: legacy ? [song] : { items: [song] } }))
  const current = await handlers.get('lyrics:search')(trusted, 'Song')
  assert.equal(current[0].name, 'Song')
  assert.equal(current[0].provider, 'qq')
  legacy = true
  assert.equal((await handlers.get('lyrics:search')(trusted, 'Singer'))[0].id, 23)
})

test('LRCLIB remains usable when QQ fails and cached search lyrics need no second network request', async () => {
  let requests = 0
  const handlers = provider(async url => {
    requests++
    if (url.startsWith('https://www.oiapi.net/')) throw new Error('QQ unavailable')
    return Response.json([{ id: 42, trackName: 'Song', artistName: 'Singer', albumName: 'Album', duration: 180, syncedLyrics: '[00:01.00]Fallback lyric', instrumental: false }])
  })
  const results = await handlers.get('lyrics:search')(trusted, 'Song Singer')
  assert.equal(results[0].id, 'lrclib:42')
  const previous = requests
  const lyrics = await handlers.get('lyrics:get')(trusted, results[0].id)
  assert.match(lyrics.content, /Fallback lyric/)
  assert.equal(requests, previous)
})

test('lyric IPC rejects untrusted callers, URLs and invalid pagination before making requests', async () => {
  let requests = 0
  const handlers = provider(async () => { requests++; return Response.json([]) })
  await assert.rejects(handlers.get('lyrics:search')(untrusted, 'Song'))
  await assert.rejects(handlers.get('lyrics:get')(untrusted, 23))
  await assert.rejects(handlers.get('lyrics:search')(trusted, 'x'.repeat(201)))
  await assert.rejects(handlers.get('lyrics:search')(trusted, 'Song', -1))
  await assert.rejects(handlers.get('lyrics:get')(trusted, 'https://private.example/'))
  assert.equal(requests, 0)
})

test('both unavailable lyric providers report a retryable error instead of an empty match', async () => {
  const handlers = provider(async () => { throw new Error('offline') })
  await assert.rejects(handlers.get('lyrics:search')(trusted, 'Song'), /暂时无法连接/)
})

function lyricService(api, localMusic, stored = new Map()) {
  return load('src/services/lyrics.ts', {}, {
    window: { electronAPI: { lyricsApi: api, localMusic } },
    localStorage: { getItem: key => stored.get(key) || null, setItem: (key, value) => stored.set(key, value) },
  })
}

test('sidecar and embedded lyrics are preferred offline without querying an online service', async () => {
  let requests = 0
  let source = 'local'
  const service = lyricService({ search: async () => { requests++; throw new Error('offline') } }, {
    getLyrics: async () => ({ content: '[00:00.00]Offline lyric', source }),
  })
  assert.equal((await service.getLyricForTrack(track)).source, 'local')
  source = 'embedded'
  assert.equal((await service.getLyricForTrack(track)).source, 'embedded')
  assert.equal(requests, 0)
})

test('a temporary lyric outage is not cached as a missing song and the next attempt can succeed', async () => {
  let offline = true
  const service = lyricService({
    search: async () => { if (offline) throw new Error('offline'); return [song] },
    get: async () => ({ content: '[00:01.00]Recovered lyric' }),
  })
  await assert.rejects(service.getLyricForTrack(track), /暂时无法连接/)
  offline = false
  assert.equal((await service.getLyricForTrack(track)).lines[0].text, 'Recovered lyric')
})

test('a candidate without lyrics falls through to the next match and concurrent consumers share one load', async () => {
  let gets = 0
  let searches = 0
  const service = lyricService({
    search: async () => { searches++; return [song, { ...song, id: 24 }] },
    get: async id => { gets++; return { content: id === 23 ? '' : '[00:01.00]Second candidate' } },
  })
  const online = { ...track, id: 'online', isLocal: false }
  const results = await Promise.all([service.getLyricForTrack(online), service.getLyricForTrack(online)])
  assert.equal(results[0].lines[0].text, 'Second candidate')
  assert.equal(results[1].lines[0].text, 'Second candidate')
  assert.equal(searches, 1)
  assert.equal(gets, 2)
})

test('old 24-hour misses cannot suppress repaired lyrics and unknown artists are not search keywords', async () => {
  const stored = new Map([['bilimusic_lyrics_v2', JSON.stringify({ 'local-test': { status: 'miss', ts: Date.now() } })]])
  const queries = []
  const service = lyricService({
    search: async query => { queries.push(query); return [song] },
    get: async () => ({ content: '[00:00.00]New cache' }),
  }, undefined, stored)
  assert.equal((await service.getLyricForTrack({ ...track, artist: '未知艺术家', lyricSearchQuery: 'Song' })).lines[0].text, 'New cache')
  assert.ok(queries.every(query => !query.includes('未知艺术家')))
})

test('a manual lyric choice survives a slower automatic response', async () => {
  let completeSearch
  const service = lyricService({
    search: () => new Promise(resolve => { completeSearch = resolve }),
    get: async id => ({ content: `[00:01.00]${id === 99 ? 'Manual choice' : 'Automatic choice'}` }),
  })
  const online = { ...track, id: 'online', isLocal: false }
  const automatic = service.getLyricForTrack(online)
  await service.chooseLyricCandidate(online.id, { id: '99', songId: 99, trackName: 'Song', artistName: 'Singer' })
  completeSearch([song])
  await automatic
  assert.equal((await service.getLyricForTrack(online)).lines[0].text, 'Manual choice')
})

test('instrumental matches have an explicit result and metadata-only LRC is not displayed as lyrics', async () => {
  const service = lyricService({
    search: async () => [{ ...song, id: 'lrclib:42', instrumental: true }],
    get: async () => ({ content: '', instrumental: true }),
  })
  const instrumental = await service.getLyricForTrack(track)
  assert.equal(instrumental.instrumental, true)
  assert.equal(instrumental.lines.length, 0)
  const empty = lyricService({ search: async () => [song], get: async () => ({ content: '[ti:Song]\n[ar:Singer]' }) })
  assert.equal(await empty.getLyricForTrack(track), null)
})
