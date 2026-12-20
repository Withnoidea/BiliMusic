const { test } = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const ts = require('typescript')

function load(file) {
  const exports = {}
  const source = ts.transpileModule(fs.readFileSync(file, 'utf8'), { compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.CommonJS } }).outputText
  vm.runInNewContext(source, { exports, require, Intl }, { filename: file })
  return exports
}

test('repeated bottom-section navigation clamps to the same content scroll position without scrolling ancestors', () => {
  const { scrollSectionWithin } = load('src/utils/sectionScroll.ts')
  const positions = []
  const container = { scrollTop: 0, scrollHeight: 1200, clientHeight: 400, getBoundingClientRect: () => ({ top: 70 }), scrollTo(options) { this.scrollTop = options.top; positions.push(options.top) } }
  const target = { getBoundingClientRect: () => ({ top: 70 + 1100 - container.scrollTop }), scrollIntoView() { throw new Error('Must not scroll any ancestor') } }
  for (let i = 0; i < 30; i++) assert.equal(scrollSectionWithin(container, target, 'instant'), 800)
  assert.equal(positions.length, 30)
  assert.equal(new Set(positions).size, 1)
})

test('sidebar collapse rule respects explicit state and narrow widths', () => {
  const { isSidebarCollapsed } = load('src/utils/sidebar.ts')
  assert.equal(isSidebarCollapsed('expanded', 1400), false)
  assert.equal(isSidebarCollapsed('collapsed', 1400), true)
  assert.equal(isSidebarCollapsed('auto', 1200), false)
  assert.equal(isSidebarCollapsed('auto', 1000), true)
  assert.equal(isSidebarCollapsed('expanded', 800), true)
})

test('section navigation handles top sections, content padding and a viewport taller than its contents', () => {
  const { scrollSectionWithin } = load('src/utils/sectionScroll.ts')
  let result
  const container = { scrollTop: 300, scrollHeight: 1200, clientHeight: 400, getBoundingClientRect: () => ({ top: 80 }), scrollTo(options) { result = options } }
  assert.equal(scrollSectionWithin(container, { getBoundingClientRect: () => ({ top: -220 }) }), 0)
  assert.equal(result.behavior, 'smooth')
  container.scrollTop = 100
  assert.equal(scrollSectionWithin(container, { getBoundingClientRect: () => ({ top: 300 }) }), 300)
  container.scrollHeight = 200
  assert.equal(scrollSectionWithin(container, { getBoundingClientRect: () => ({ top: 300 }) }), 0)
})

test('local library merges a physical file only once while retaining download controls and original folder metadata', () => {
  const { mergeLocalMusic } = load('src/utils/localLibrary.ts')
  const folder = [{ id: 'local-a', title: 'Accurate title', artist: 'Artist', fileKey: 'file-a' }, { id: 'local-b', title: 'Folder only', fileKey: 'file-b' }]
  const downloads = [{ id: 'bili-a', title: 'Original video title', localFilename: 'a.mp3' }, { id: 'bili-c', title: 'Download only', localFilename: 'c.m4a' }, { id: 'missing', title: 'Unavailable', localFilename: 'missing.mp3' }]
  const merged = mergeLocalMusic(folder, downloads, [{ id: 'bili-a', fileKey: 'file-a' }, { id: 'bili-c', fileKey: 'file-c' }])
  assert.equal(merged.length, 3)
  assert.equal(merged[0].id, 'local-a')
  assert.equal(merged[0].title, 'Accurate title')
  assert.equal(merged[0].downloadId, 'bili-a')
  assert.equal(merged[0].localSource, 'both')
  assert.equal(merged[1].localSource, 'folder')
  assert.equal(merged[2].audioFormat, 'M4A')
  assert.equal(merged.some(track => track.id === 'missing'), false)
  assert.equal(downloads.length, 3, 'unavailable records are not silently deleted')
})

test('duplicate download records pointing to the same file never create duplicate local rows', () => {
  const { mergeLocalMusic } = load('src/utils/localLibrary.ts')
  const downloads = [{ id: 'one', localFilename: 'song.mp3' }, { id: 'two', localFilename: 'song.mp3' }]
  assert.equal(mergeLocalMusic([], downloads, [{ id: 'one', fileKey: 'same-file' }, { id: 'two', fileKey: 'same-file' }]).length, 1)
  assert.equal(mergeLocalMusic([{ id: 'local', fileKey: 'same-file' }], downloads, [{ id: 'one', fileKey: 'same-file' }, { id: 'two', fileKey: 'same-file' }]).length, 1)
})


test('a file found in both folders and downloads retains its cloud link without replacing folder metadata', () => {
  const { mergeLocalMusic } = load('src/utils/localLibrary.ts')
  const result = mergeLocalMusic([{ id: 'local', fileKey: 'same', title: 'Folder title' }], [{ id: 'download', localFilename: 'sample.mp3', cloudId: 'cloud-hash', cloudFilename: 'sample.mp3', cloudSize: 128 }], [{ id: 'download', fileKey: 'same' }])
  assert.equal(result.length, 1)
  assert.equal(result[0].title, 'Folder title')
  assert.equal(result[0].cloudId, 'cloud-hash')
  assert.equal(result[0].downloadId, 'download')
})
