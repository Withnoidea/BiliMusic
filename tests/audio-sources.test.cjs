const { test } = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const vm = require('node:vm')
const ts = require('typescript')

function load(file, mocks = {}, globals = {}) {
  const source = ts.transpileModule(readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 },
  }).outputText
  const exports = {}
  vm.runInNewContext(source, { exports, require: name => mocks[name] || require(name), URL, ...globals }, { filename: file })
  return exports
}

const audioQuality = load('src/utils/audioQuality.ts')
const url = path => 'https://test.bilivideo.com/' + path
const aac = (id, kbps, name) => ({ id, bandwidth: kbps * 1000, codecs: 'mp4a.40.2', baseUrl: url(name) })
const low = aac(30216, 64, 'low')
const high = aac(30280, 192, 'high')

function apiFor(dash, missingVideo = false) {
  const request = async path => {
    if (path.startsWith('/x/web-interface/view?')) {
      if (missingVideo) return { code: -404 }
      return { code: 0, data: { bvid: 'BVtest', aid: 1, cid: 2, owner: { name: 'Artist' }, duration: 2528 } }
    }
    assert.ok(path.startsWith('/x/player/playurl?' + (missingVideo ? 'avid=3&cid=4' : 'bvid=BVtest&cid=2')))
    return { code: 0, data: { dash } }
  }
  return load('src/services/bilibiliApi.ts', { '@/utils/audioQuality': audioQuality }, {
    window: { electronAPI: { biliApi: { request } } },
  })
}

test('playback keeps mirrors together, skips duplicates and offers lower bitrates in order', async () => {
  const audio = [low, { ...high, backupUrl: [high.baseUrl, ' ', null, '//test.bilivideo.com/b', url('b'), url('c')] },
    { ...aac(30232, 108, 'medium'), backupUrl: [url('b'), url('d')] }, low]
  const api = apiFor({ audio })
  const source = await api.extractAudioFromVideo('BVtest')
  assert.equal(source.duration, 2528)
  assert.equal(source.audioUrl, high.baseUrl)
  assert.deepEqual([...source.audioUrls], [high.baseUrl, url('b'), url('c')])
  assert.deepEqual(Array.from(source.audioAlternatives, stream => [...stream.audioUrls]), [[url('medium'), url('d')], [low.baseUrl]])
  assert.deepEqual(Array.from(source.audioAlternatives, stream => stream.audioQualityLabel), ['AAC · 108 kbps', 'AAC · 64 kbps'])
  const standard = await api.extractAudioFromVideo('BVtest', undefined, '标准')
  assert.equal(standard.audioUrl, low.baseUrl)
  assert.equal(standard.audioAlternatives.length, 0)
  assert.equal(audio[0], low)
})

test('avid/cid fallback keeps lossless mirrors and offers AAC without mislabelling a missing lossless source', async () => {
  const flac = { id: 30251, bandwidth: 900000, codecs: 'flac', base_url: url('flac'), backupUrl: [], backup_url: [url('f2')] }
  const api = apiFor({ audio: [low, high], flac: { audio: flac } }, true)
  const source = await api.extractAudioFromVideo('BVtest', { aid: 3, cid: 4 }, '无损')
  assert.deepEqual([...source.audioUrls], [url('flac'), url('f2')])
  assert.equal(source.audioQualityLabel, 'FLAC · 900 kbps')
  assert.deepEqual(Array.from(source.audioAlternatives, stream => stream.audioQualityLabel), ['AAC · 192 kbps', 'AAC · 64 kbps'])
})

test('missing URLs are skipped, backup-only streams work and mirror lists respect the IPC limit', async () => {
  const backups = Array.from({ length: 10 }, (_, i) => url('mirror-' + i))
  const api = apiFor({ audio: [{ ...high, baseUrl: '' }, { ...low, baseUrl: '', backupUrl: backups }] })
  const source = await api.extractAudioFromVideo('BVtest')
  assert.equal(source.audioUrl, backups[0])
  assert.deepEqual([...source.audioUrls], backups.slice(0, 8))
  await assert.rejects(apiFor({ audio: [] }).extractAudioFromVideo('BVtest'), /未提供可播放/)
})

test('downloads only pass mirrors of the requested quality and preserve the single-URL bridge on older shells', async () => {
  const source = await apiFor({ audio: [low, { ...high, backupUrl: [url('backup')] }] }).extractAudioFromVideo('BVtest')
  for (const supportsAudioMirrors of [true, undefined]) {
    const values = new Map()
    let received
    const biliApi = {
      supportsAudioMirrors,
      onDownloadProgress: () => () => {},
      downloadAudio: async urls => { received = urls; return { filePath: 'test.m4a', size: 512 } },
    }
    const service = load('src/services/downloadManager.ts', {
      react: {},
      '@/services/api': { extractAudio: async () => source },
      '@/utils/storage': { loadAppSettings: () => ({ downloadQuality: '高品质', downloadFormat: 'm4a' }) },
    }, {
      window: { electronAPI: { biliApi }, dispatchEvent() {} }, CustomEvent: class {},
      localStorage: { getItem: key => values.get(key), setItem: (key, value) => values.set(key, value) },
    })
    await service.downloadSingleTrack({ id: 'BVtest', title: 'Test', artist: 'Artist' })
    if (supportsAudioMirrors) assert.deepEqual([...received], [high.baseUrl, url('backup')])
    else assert.equal(received, high.baseUrl)
    assert.ok(![...values.values()].some(value => value.includes('bilivideo.com')))
  }
})
