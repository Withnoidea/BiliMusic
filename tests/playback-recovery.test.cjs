const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const path = require('node:path')
const os = require('node:os')
const vm = require('node:vm')
const ts = require('typescript')

function load(file, mocks = {}) {
  const source = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022, esModuleInterop: true },
  }).outputText
  const exports = {}
  vm.runInNewContext(source, { exports, require: name => mocks[name] || require(name), Error, DOMException, setTimeout, clearTimeout }, { filename: file })
  return exports
}

const { createPlaybackPlan, playbackDiagnostic } = load('src/services/playback.ts')
const initial = {
  audioUrl: 'main', audioUrls: ['main', 'backup'], audioQualityLabel: 'AAC · 192 kbps', duration: 2528,
  audioAlternatives: [{ audioUrls: ['low'], audioQualityLabel: 'AAC · 64 kbps' }],
}

test('playback tries one representation at a time, then refreshes once and skips failed URLs', async () => {
  let calls = 0
  const plan = createPlaybackPlan(async () => ++calls === 1 ? initial : { ...initial, audioUrls: ['main', 'new'] }, true)
  const high = await plan.next()
  assert.deepEqual([...high.audioUrl], ['main', 'backup'])
  const low = await plan.next()
  assert.equal(calls, 1)
  assert.equal(low.duration, 2528)
  assert.deepEqual([...low.audioUrl], ['low'])
  assert.equal(low.audioQualityLabel, 'AAC · 64 kbps')
  assert.deepEqual([...(await plan.next()).audioUrl], ['new'])
  assert.equal(plan.hasNext(), false)
  await assert.rejects(plan.next(), /备用音源/)
  assert.equal(calls, 2)
})

test('single-URL shells use every mirror before lowering quality and stop on an unchanged refresh', async () => {
  const plan = createPlaybackPlan(async () => initial, false)
  for (const url of ['main', 'backup', 'low']) assert.equal((await plan.next()).audioUrl, url)
  await assert.rejects(plan.next(), /备用音源/)
  assert.equal(plan.hasNext(), false)
  const retry = createPlaybackPlan(async () => initial, false)
  assert.equal((await retry.next()).audioUrl, 'main')
})

test('transient lookup failure does not consume the mirrors returned on retry', async () => {
  let calls = 0
  const plan = createPlaybackPlan(async () => {
    if (++calls === 1) throw new Error('timeout')
    return initial
  }, true)
  await assert.rejects(plan.next(), /timeout/)
  assert.equal(plan.hasNext(), true)
  assert.deepEqual([...(await plan.next()).audioUrl], ['main', 'backup'])
  assert.equal(plan.hasNext(), true)
  assert.deepEqual([...(await plan.next()).audioUrl], ['low'])
  assert.equal(plan.hasNext(), false)
})

test('diagnostics classify media, lookup, permission and timeout errors without forwarding messages', () => {
  const http = playbackDiagnostic('resolve', new Error('B站请求失败 (403) secret'))
  assert.equal(http.status, 403)
  assert.equal(http.reason, 'http')
  assert.ok(!JSON.stringify(http).includes('secret'))
  assert.equal(playbackDiagnostic('resolve', Object.assign(new Error('private'), { code: -404 })).status, -404)
  assert.equal(playbackDiagnostic('metadata', new Error('音频加载超时')).reason, 'timeout')
  assert.equal(playbackDiagnostic('start', new DOMException('private', 'NotAllowedError')).reason, 'not-allowed')
  assert.equal(playbackDiagnostic('playback', null, 2).reason, 'network')
  assert.equal(playbackDiagnostic('playback', null, 3).reason, 'decode')
  assert.equal(playbackDiagnostic('metadata', null, 4).reason, 'unsupported')
})

test('local playback log only stores permitted fields and rotates at 256 KiB', async t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'bilimusic-diagnostics-'))
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }))
  const file = path.join(dir, 'playback.log')
  const { logPlaybackDiagnostic } = load('electron/playbackDiagnostics.ts', { electron: { app: { getPath: () => dir } } })
  await logPlaybackDiagnostic({ stage: 'stream', reason: 'http', status: 502, attempt: 2, url: 'secret' })
  await logPlaybackDiagnostic({ stage: 'metadata', reason: 'secret' })
  await logPlaybackDiagnostic({ stage: 'secret', reason: 'timeout' })
  await logPlaybackDiagnostic(null)
  const entry = JSON.parse(fs.readFileSync(file, 'utf8'))
  assert.ok(Date.parse(entry.time))
  assert.deepEqual(entry, { time: entry.time, stage: 'stream', reason: 'http', status: 502, attempt: 2 })
  fs.writeFileSync(file, 'x'.repeat(256 * 1024))
  await logPlaybackDiagnostic({ stage: 'playback', reason: 'decode', status: 'secret', attempt: -1 })
  assert.equal(fs.statSync(file + '.1').size, 256 * 1024)
  assert.deepEqual(Object.keys(JSON.parse(fs.readFileSync(file, 'utf8'))), ['time', 'stage', 'reason'])
})
