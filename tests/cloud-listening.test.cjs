const { test } = require('node:test')
const assert = require('node:assert/strict')
const { readFileSync } = require('node:fs')
const path = require('node:path')
const vm = require('node:vm')
const ts = require('typescript')

function device() {
  const values = new Map(), events = [], modules = new Map()
  const localStorage = { getItem: key => values.get(key) ?? null, setItem: (key, value) => values.set(key, String(value)) }
  const window = { dispatchEvent: event => events.push(event.type) }
  const load = file => {
    if (modules.has(file)) return modules.get(file)
    const exports = {}; modules.set(file, exports)
    const source = ts.transpileModule(readFileSync(file, 'utf8'), { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText
    vm.runInNewContext(source, { exports, require: name => name.startsWith('@/') ? load(path.resolve('src', name.slice(2) + '.ts')) : require(name), localStorage, window, CustomEvent, setTimeout, clearTimeout })
    return exports
  }
  return { values, events, preferences: load(path.resolve('src/utils/lyricLibrary.ts')), lyrics: () => load(path.resolve('src/services/lyrics.ts')), tracks: load(path.resolve('src/utils/cloudTracks.ts')) }
}

test('manual lyrics and calibration survive a second device and cloud content aliases', () => {
  const a = device(), b = device()
  const track = { id: 'local-original', cloudId: 'a'.repeat(64), title: 'Song', artist: 'Artist' }
  a.lyrics().importLyricLrc(track, '[00:01.00]原文\n[00:01.00]Translation\n[00:04.00]下一句')
  a.preferences.saveLyricPreference(track, { offset: .5 })
  const payload = JSON.parse(JSON.stringify(a.preferences.exportLyricPreferences()))
  b.preferences.applyLyricPreferences(payload)
  const preference = b.preferences.getLyricPreference({ id: 'cloud-' + track.cloudId, cloudId: track.cloudId })
  assert.equal(preference.offset, .5)
  assert.equal(preference.result.lines[0].text, '原文')
  assert.equal(preference.result.lines[0].translation, 'Translation')
  assert.match(b.lyrics().exportLyricLrc(preference.result, preference.offset), /^\[00:00.50\]原文/)
  assert.ok(b.events.includes('bilimusic:lyric-library'))
})

test('clearing a manual lyric choice remains a tombstone during preference merging', () => {
  const d = device()
  const result = { lines: [{ time: 1, text: 'Old' }], synced: true, instrumental: false, trackName: 'Song', artistName: 'Artist', sourceId: 'local' }
  const merged = d.preferences.mergeLyricPreferences({ song: { updatedAt: '2026-12-03T02:00:00.000Z', offset: 0, result: null } }, { song: { updatedAt: '2026-12-03T01:00:00.000Z', offset: 2, result } })
  assert.equal(merged.song.result, null)
  assert.equal(merged.song.offset, 0)
})

test('invalid cloud lyric records and invalid LRC never replace a valid manual choice', () => {
  const d = device(), track = { id: 'song', title: 'Song', artist: 'Artist' }
  d.lyrics().importLyricLrc(track, '[00:01.00]Keep this')
  assert.throws(() => d.lyrics().importLyricLrc(track, 'not timed lyrics'), /LRC/)
  assert.equal(d.preferences.validateLyricPreferences({ song: { updatedAt: 'not a date', offset: Infinity } }), false)
  assert.equal(d.preferences.validateLyricPreferences(JSON.parse('{"__proto__":{"updatedAt":"2026-12-03T00:00:00Z","offset":0}}')), false)
  assert.equal(d.preferences.getLyricPreference(track).result.lines[0].text, 'Keep this')
})

test('rehydrating a newer cloud track preserves this device paths without reverting the cloud title', () => {
  const d = device()
  const current = { id: 'song', title: 'Old title', artist: 'Old artist', localAudioUrl: 'bilimusic-audio://local/current' }
  const remote = { id: 'song', title: 'Correct title', artist: 'Correct artist', cloudId: 'f'.repeat(64) }
  const hydrated = d.tracks.hydrateTrack(remote, [current])
  assert.equal(hydrated.title, 'Correct title')
  assert.equal(hydrated.artist, 'Correct artist')
  assert.equal(hydrated.localAudioUrl, current.localAudioUrl)
  assert.equal(Object.hasOwn(d.tracks.portableTrack(hydrated, []), 'localAudioUrl'), false)
})
