const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs/promises')
const { readFileSync, existsSync } = require('node:fs')
const os = require('node:os')
const path = require('node:path')
const vm = require('node:vm')
const ts = require('typescript')

function load(file, mocks = {}) {
  const source = ts.transpileModule(readFileSync(path.resolve(file), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true },
  }).outputText
  const exports = {}
  const context = {
    exports,
    require: name => {
      if (mocks[name]) return mocks[name]
      if (name === 'node:fs') return { ...require(name), watch: () => ({ on() {}, close() {} }) }
      if (name === 'music-metadata') return { parseFile: (...args) => import('music-metadata').then(metadata => metadata.parseFile(...args)) }
      if (name.startsWith('.')) {
        const dependency = path.resolve(path.dirname(file), name + '.ts')
        if (existsSync(dependency)) return load(dependency, mocks)
      }
      return require(name)
    },
    Buffer,
    Headers,
    Request,
    Response,
    URL,
    TextDecoder,
    Uint8Array,
    process,
    setTimeout,
    clearTimeout,
  }
  vm.runInNewContext(source, context, { filename: file })
  return exports
}

const trusted = { senderFrame: { url: 'app://local/index.html' } }

test('local music folder indexes supported files and streams authorized byte ranges', async () => {
  const userData = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-local-music-'))
  const folder = path.join(userData, "osos's favourite")
  const nested = path.join(folder, 'albums')
  const audio = Buffer.from('0123456789abcdef')
  await fs.mkdir(nested, { recursive: true })
  await fs.writeFile(path.join(folder, 'Singer - Song.mp3'), audio)
  await fs.writeFile(path.join(nested, 'Quiet.flac'), Buffer.from('flac-data'))
  await fs.writeFile(path.join(folder, 'notes.txt'), 'not audio')

  const handlers = new Map()
  const protocols = new Map()
  const downloadAudioProtocol = () => new Response(null, { status: 204 })
  protocols.set('bilimusic-audio', downloadAudioProtocol)
  let selectedDefault
  const electron = {
    app: { getPath: () => userData },
    ipcMain: { handle: (name, callback) => handlers.set(name, callback) },
    protocol: { handle: (name, callback) => {
      if (protocols.has(name)) throw new Error(`protocol already registered: ${name}`)
      protocols.set(name, callback)
    } },
    dialog: { showOpenDialog: async (_window, options) => {
      selectedDefault = options.defaultPath
      return { canceled: false, filePaths: [folder] }
    } },
    BrowserWindow: class {},
  }
  const security = load('electron/security.ts', { electron })
  load('electron/localMusicApi.ts', { electron, './security': security })
    .registerLocalMusicHandlers(() => ({}))

  try {
    const library = await handlers.get('local-music:select-folder')(trusted, folder)
    assert.equal(selectedDefault, folder)
    assert.equal(library.folder, folder)
    assert.equal(library.tracks.length, 2)
    assert.equal(library.scanWarnings.length, 0)

    const song = library.tracks.find(track => track.title === 'Song')
    assert.equal(song.artist, 'Singer')
    assert.equal(song.isLocal, true)
    assert.equal(song.lyricSearchQuery, 'Singer - Song')

    assert.equal(protocols.get('bilimusic-audio'), downloadAudioProtocol)
    const stream = protocols.get('bilimusic-local-audio')
    const partial = await stream(new Request(song.localAudioUrl, { headers: { range: 'bytes=2-6' } }))
    assert.equal(partial.status, 206)
    assert.equal(partial.headers.get('content-range'), `bytes 2-6/${audio.length}`)
    assert.deepEqual(Buffer.from(await partial.arrayBuffer()), audio.subarray(2, 7))

    const invalidRange = await stream(new Request(song.localAudioUrl, { headers: { range: `bytes=${audio.length}-` } }))
    assert.equal(invalidRange.status, 416)
    const unknownToken = await stream(new Request('bilimusic-local-audio://local/' + '0'.repeat(64)))
    assert.equal(unknownToken.status, 404)

    const listedAgain = await handlers.get('local-music:list')(trusted)
    assert.equal(listedAgain.tracks.length, 2)
    await assert.rejects(handlers.get('local-music:list')({ senderFrame: { url: 'https://untrusted.example' } }))
  } finally {
    assert.ok(userData.startsWith(path.join(os.tmpdir(), 'bilimusic-local-music-')))
    await fs.rm(userData, { recursive: true })
  }
})

test('local music scan reports unreadable folders instead of silently returning an empty library', async () => {
  const userData = await fs.mkdtemp(path.join(os.tmpdir(), 'bilimusic-local-music-errors-'))
  const folder = path.join(userData, 'library')
  const nested = path.join(folder, 'restricted')
  await fs.mkdir(nested, { recursive: true })
  await fs.writeFile(path.join(folder, 'Visible.mp3'), Buffer.from('audio'))

  const handlers = new Map()
  let unreadableFolder = nested
  const mockedFs = Object.create(fs)
  Object.defineProperty(mockedFs, 'readdir', {
    value: async (target, options) => {
      if (target === unreadableFolder) throw Object.assign(new Error('access denied'), { code: 'EACCES' })
      return fs.readdir(target, options)
    },
  })
  const electron = {
    app: { getPath: () => userData },
    ipcMain: { handle: (name, callback) => handlers.set(name, callback) },
    protocol: { handle: () => {} },
    dialog: { showOpenDialog: async () => ({ canceled: false, filePaths: [folder] }) },
    BrowserWindow: class {},
  }
  const security = load('electron/security.ts', { electron })
  load('electron/localMusicApi.ts', { electron, 'node:fs/promises': mockedFs, './security': security })
    .registerLocalMusicHandlers(() => ({}))

  try {
    const library = await handlers.get('local-music:select-folder')(trusted, folder)
    assert.equal(library.tracks.length, 1)
    assert.match(library.scanWarnings[0], /1/)

    unreadableFolder = folder
    await assert.rejects(
      handlers.get('local-music:select-folder')(trusted, folder),
      /无法读取音乐文件夹/,
    )
  } finally {
    assert.ok(userData.startsWith(path.join(os.tmpdir(), 'bilimusic-local-music-errors-')))
    await fs.rm(userData, { recursive: true })
  }
})

test('local lyric matching searches and scores both title and artist', async () => {
  const queries = []
  const cache = new Map()
  const window = {
    electronAPI: {
      lyricsApi: {
        search: async keyword => {
          queries.push(keyword)
          return [{ id: 23, name: 'Song', singer: ['Singer'], album: 'Album', mid: '', duration: 180, image: '' }]
        },
        get: async () => ({ content: '[00:01.00]matched lyric' }),
      },
    },
  }
  const exports = {}
  const source = ts.transpileModule(readFileSync(path.resolve('src/services/lyrics.ts'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true },
  }).outputText
  const localStorage = {
    getItem: key => cache.get(key) || null,
    setItem: (key, value) => cache.set(key, value),
  }
  const library = {}
  const librarySource = ts.transpileModule(readFileSync(path.resolve('src/utils/lyricLibrary.ts'), 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText
  vm.runInNewContext(librarySource, { exports: library, require, window, localStorage })
  vm.runInNewContext(source, { exports, require: name => name === '@/utils/lyricLibrary' ? library : require(name), window, localStorage, console })

  const localTrack = {
    id: 'local-test',
    title: 'Song',
    artist: 'Singer',
    lyricSearchQuery: 'Singer - Song',
    duration: 0,
    isLocal: true,
  }
  const matched = await exports.getLyricForTrack(localTrack)
  assert.ok(queries.some(query => query.includes('Singer')))
  assert.equal(matched.lines[0].text, 'matched lyric')
  assert.equal(matched.artistName, 'Singer')

  const previousQueryCount = queries.length
  await exports.getLyricForTrack({ ...localTrack, id: 'online-test', isLocal: false })
  assert.ok(queries.slice(previousQueryCount).every(query => !query.includes('Singer')))
})
