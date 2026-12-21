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

test('desktop lyric display tracks the active line, prefers translation for the secondary row and advances karaoke progress', () => {
  const { activeLyricIndex, buildDesktopLyricDisplay } = load('src/utils/desktopLyrics.ts')
  const lines = [
    { time: 1000, text: '第一句', translation: '' },
    { time: 3000, text: 'Second line', translation: '第二句译文' },
    { time: 6000, text: 'Third line' },
  ]
  assert.equal(activeLyricIndex(lines, 0), -1)
  const before = buildDesktopLyricDisplay(lines, 500, 'double')
  assert.equal(before.line, '')
  assert.equal(before.nextLine, '')
  assert.equal(before.progress, 0)
  assert.equal(activeLyricIndex(lines, 1000), 0)
  assert.equal(activeLyricIndex(lines, 5999), 1)
  const first = buildDesktopLyricDisplay(lines, 2000, 'double')
  assert.equal(first.line, '第一句')
  assert.equal(first.nextLine, 'Second line')
  assert.equal(first.progress, 0.5)
  const second = buildDesktopLyricDisplay(lines, 4500, 'double')
  assert.equal(second.line, 'Second line')
  assert.equal(second.nextLine, '第二句译文')
  assert.equal(second.progress, 0.5)
  assert.equal(buildDesktopLyricDisplay(lines, 4500, 'single').nextLine, '')
  const last = buildDesktopLyricDisplay(lines, 99999, 'double')
  assert.equal(last.line, 'Third line')
  assert.equal(last.progress, 1)
})

test('desktop lyric window renders a fixed-width QQ-style translucent hover panel with toolbar commands and karaoke progress', () => {
  const { getLyricHtml } = load('electron/lyricWindowHtml.ts')
  const html = getLyricHtml()
  assert.match(html, /\.frame \{[^}]*width:\s*720px/)
  assert.match(html, /\.frame \{[^}]*border:\s*1\.5px solid transparent/)
  assert.match(html, /\.frame:hover[\s\S]*?background:\s*rgba\(60, 60, 60, \.62\)/)
  assert.match(html, /\.frame:hover[\s\S]*?border-color:\s*rgba\(255, 255, 255, \.22\)/)
  assert.match(html, /\.frame:hover \.toolbar,[\s\S]*?opacity:\s*1/)
  assert.equal(html.includes('body.unlocked .frame:hover .toolbar'), false)
  for (const command of ['prev', 'toggle-play', 'next', 'toggle-lock', 'open-settings', 'close-lyrics']) {
    assert.match(html, new RegExp(`data-cmd="${command}"`))
  }
  assert.match(html, /ipcRenderer\.send\('desktop-lyrics:command', button\.getAttribute\('data-cmd'\)\)/)
  assert.match(html, /setProperty\('--line-progress'/)
  assert.equal(html.includes('eval('), false)
})

test('desktop lyric toolbar commands are allowlisted by the lyric window preload and validated before forwarding', () => {
  const main = fs.readFileSync('electron/main.ts', 'utf8')
  const preload = fs.readFileSync('electron/preload.cjs', 'utf8')
  const auxiliary = fs.readFileSync('electron/auxiliary-preload.cjs', 'utf8')
  assert.match(main, /const DESKTOP_LYRIC_COMMANDS = new Set\(\['toggle-play', 'prev', 'next', 'toggle-lock', 'close-lyrics', 'open-settings'\]\)/)
  assert.match(main, /ipcMain\.on\('desktop-lyrics:command',[\s\S]*?event\.sender !== lyricWindow\.webContents[\s\S]*?DESKTOP_LYRIC_COMMANDS\.has\(command\)[\s\S]*?command === 'open-settings'[\s\S]*?showMainWindow\(\)[\s\S]*?mainWindow\?\.webContents\.send\('desktop-lyrics:command', command\)/)
  assert.match(preload, /onCommand: \(callback\) => \{[\s\S]*?ipcRenderer\.on\('desktop-lyrics:command', listener\)[\s\S]*?removeListener\('desktop-lyrics:command', listener\)/)
  assert.match(auxiliary, /'desktop-lyrics:command'/)
})

test('desktop lyric window is tightly sized so it can reach screen edges, and locked lyrics still receive hover to unlock', () => {
  const main = fs.readFileSync('electron/main.ts', 'utf8')
  assert.match(main, /const LYRIC_W = 728/)
  assert.match(main, /clampLyricPosition[\s\S]*?clampLyricBounds\(x, y, Math\.min\(LYRIC_W, display\.workArea\.width - 8\), height, display\.workArea\)/)
  assert.match(main, /function applyLyricLock\(\)[\s\S]*?setLyricMouseThrough\(true\)[\s\S]*?screen\.getCursorScreenPoint\(\)[\s\S]*?setLyricMouseThrough\(!inside\)/)
})

test('native title hints render through the shared custom tooltip layer across the app', () => {
  const tooltip = fs.readFileSync('src/components/Tooltip.tsx', 'utf8')
  const app = fs.readFileSync('src/App.tsx', 'utf8')
  const css = fs.readFileSync('src/styles/index.css', 'utf8')
  const sidebar = fs.readFileSync('src/components/layout/Sidebar.tsx', 'utf8')
  const slider = fs.readFileSync('src/components/PlayerSlider.tsx', 'utf8')
  assert.match(tooltip, /export function GlobalTitleTooltip\(/)
  assert.match(tooltip, /const titleLabels = new WeakMap<Element, string>\(\)/)
  assert.match(tooltip, /element\.removeAttribute\('title'\)/)
  assert.match(tooltip, /new MutationObserver/)
  assert.match(tooltip, /document\.addEventListener\('mouseover', onMouseOver, true\)/)
  assert.match(app, /import \{ GlobalTitleTooltip \} from '@\/components\/Tooltip'/)
  assert.match(app, /<GlobalTitleTooltip \/>/)
  assert.match(css, /\.app-tooltip--bottom \{[\s\S]*?transform: translate\(-50%, 0\)/)
  assert.match(css, /\.app-tooltip--multiline/)
  assert.equal(sidebar.includes('title="新建歌单"'), false)
  assert.equal(slider.includes("title={variant === 'volume'"), false)
})
