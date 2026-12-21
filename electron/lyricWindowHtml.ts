// 桌面歌词窗口（独立透明置顶窗口）的页面内容。
// 样式参考 QQ 音乐桌面歌词：固定宽度面板、悬停显示浅灰半透明底与工具栏
// （上一首 / 播放暂停 / 下一首 / 锁定 / 歌词设置 / 关闭），当前行支持卡拉 OK 渐变。
export function getLyricHtml() {
  return `<!doctype html>
<html>
<head>
  <meta charset="UTF-8" />
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; user-select: none; }
    html, body { background: transparent; overflow: hidden; }
    body {
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "PingFang SC", "Microsoft YaHei", sans-serif;
      -webkit-font-smoothing: antialiased;
    }
    #root {
      width: 100vw;
      height: 100vh;
      display: flex;
      align-items: center;
      justify-content: center;
      pointer-events: none;
    }
    .stack {
      display: flex;
      flex-direction: column;
      align-items: center;
      width: 100%;
      min-width: 0;
    }
    .frame {
      position: relative;
      display: inline-flex;
      flex-direction: column;
      align-items: center;
      width: 720px;
      max-width: 100vw;
      min-width: 0;
      padding: 6px 22px 10px;
      border: 1.5px solid transparent;
      border-radius: 8px;
      background: transparent;
      box-shadow: none;
      pointer-events: auto;
      touch-action: none;
      transition: background-color .16s ease, border-color .16s ease, box-shadow .16s ease;
    }
    body.show-bg .frame {
      background: var(--user-bg, rgba(0, 0, 0, .35));
      border-color: rgba(255, 255, 255, .42);
      border-radius: var(--user-radius, 12px);
      box-shadow: 0 8px 24px rgba(0, 0, 0, .22);
    }
    .frame:hover, body.dragging .frame, .frame:focus-within {
      background: rgba(60, 60, 60, .62);
      border-color: rgba(255, 255, 255, .22);
      box-shadow: 0 6px 20px rgba(0, 0, 0, .24);
    }
    body.unlocked .frame { cursor: grab; }
    body.dragging .frame { cursor: grabbing; }
    .toolbar {
      display: flex;
      align-items: center;
      justify-content: center;
      gap: 1px;
      height: 22px;
      margin-bottom: 2px;
      opacity: 0;
      visibility: hidden;
      pointer-events: none;
      transition: opacity .15s ease;
    }
    .frame:hover .toolbar,
    body.dragging .toolbar,
    .frame:focus-within .toolbar {
      opacity: 1;
      visibility: visible;
      pointer-events: auto;
    }
    .toolbar button {
      width: 24px;
      height: 20px;
      border: 0;
      border-radius: 5px;
      padding: 0;
      background: transparent;
      color: rgba(255, 255, 255, .8);
      display: grid;
      place-items: center;
      cursor: pointer;
      transition: background-color .12s ease, color .12s ease;
    }
    .toolbar button:hover { background: rgba(255, 255, 255, .18); color: #fff; }
    .toolbar button:active { transform: scale(.92); }
    .toolbar svg { width: 13px; height: 13px; display: block; fill: currentColor; }
    .toolbar .divider { width: 1px; height: 11px; margin: 0 4px; background: rgba(255, 255, 255, .28); }
    .lyric-box {
      display: flex;
      flex-direction: column;
      align-items: center;
      width: 100%;
      min-width: 0;
      text-align: center;
      --lyric-color: #ff375f;
      --line-progress: 1;
      --user-opacity: 1;
    }
    .line {
      display: block;
      width: 100%;
      max-width: 100%;
      line-height: 1.35;
      overflow: hidden;
      text-overflow: ellipsis;
      white-space: nowrap;
      opacity: var(--user-opacity, 1);
    }
    .line.current { color: var(--lyric-color, #ff375f); text-shadow: 0 2px 12px rgba(0, 0, 0, .5); }
    .line.next {
      color: rgba(186, 213, 255, .94);
      font-size: .68em;
      line-height: 1.5;
      margin-top: 2px;
      text-shadow: 0 1px 4px rgba(0, 0, 0, .75);
    }
    body.karaoke .line.current {
      color: transparent;
      background-image: linear-gradient(90deg, var(--lyric-color, #ff375f) calc(var(--line-progress, 1) * 100%), rgba(255, 255, 255, .62) calc(var(--line-progress, 1) * 100%));
      -webkit-background-clip: text;
      background-clip: text;
      text-shadow: none !important;
      filter: drop-shadow(0 1px 1px rgba(0, 0, 0, .9)) drop-shadow(0 0 5px rgba(0, 0, 0, .35));
    }
    .line.preview { opacity: .75; }
  </style>
</head>
<body class="locked">
  <div id="root">
    <div class="stack">
      <div class="frame" id="frame">
        <div class="toolbar" id="toolbar" role="toolbar" aria-label="桌面歌词控制">
          <button type="button" data-cmd="prev" title="上一首" aria-label="上一首"><svg viewBox="0 0 24 24"><path d="M6 5h2v14H6zM20 5v14l-10-7z"/></svg></button>
          <button type="button" data-cmd="toggle-play" id="playBtn" title="播放" aria-label="播放"><svg viewBox="0 0 24 24"><path d="M8 5v14l11-7z"/></svg></button>
          <button type="button" data-cmd="next" title="下一首" aria-label="下一首"><svg viewBox="0 0 24 24"><path d="M18 5h-2v14h2zM4 5v14l10-7z"/></svg></button>
          <span class="divider"></span>
          <button type="button" data-cmd="toggle-lock" id="lockBtn" title="锁定位置" aria-label="锁定位置"><svg viewBox="0 0 24 24"><path d="M17 9h-1V7a4 4 0 0 0-8 0v2H7a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-8a2 2 0 0 0-2-2zm-7-2a2 2 0 0 1 4 0v2h-4z"/></svg></button>
          <button type="button" data-cmd="open-settings" id="settingsBtn" title="歌词设置" aria-label="歌词设置"><svg viewBox="0 0 24 24"><path d="M19.14 12.94c.04-.3.06-.61.06-.94s-.02-.64-.07-.94l2.03-1.58a.5.5 0 0 0 .12-.64l-1.92-3.32a.5.5 0 0 0-.61-.22l-2.39.96a7.03 7.03 0 0 0-1.62-.94l-.36-2.54a.5.5 0 0 0-.5-.42h-3.84a.5.5 0 0 0-.5.42l-.36 2.54c-.59.24-1.13.56-1.62.94l-2.39-.96a.5.5 0 0 0-.61.22L2.74 8.84a.5.5 0 0 0 .12.64l2.03 1.58c-.05.3-.09.63-.09.94s.02.64.07.94l-2.03 1.58a.5.5 0 0 0-.12.64l1.92 3.32c.14.24.42.32.61.22l2.39-.96c.5.38 1.03.7 1.62.94l.36 2.54c.05.24.25.42.5.42h3.84c.25 0 .46-.18.5-.42l.36-2.54c.59-.24 1.13-.56 1.62-.94l2.39.96c.22.09.47 0 .61-.22l1.92-3.32a.5.5 0 0 0-.12-.64l-2.03-1.58zM12 15.6A3.6 3.6 0 1 1 12 8.4a3.6 3.6 0 0 1 0 7.2z"/></svg></button>
          <button type="button" data-cmd="close-lyrics" title="关闭桌面歌词" aria-label="关闭桌面歌词"><svg viewBox="0 0 24 24"><path d="M6.4 5 5 6.4 10.6 12 5 17.6 6.4 19 12 13.4 17.6 19 19 17.6 13.4 12 19 6.4 17.6 5 12 10.6z"/></svg></button>
        </div>
        <div class="lyric-box" id="lyricBox">
          <span class="line current" id="line"></span>
          <span class="line next" id="nextLine"></span>
        </div>
      </div>
    </div>
  </div>
  <script>
    const ipcRenderer = window.auxiliaryIPC
    const lineEl = document.getElementById('line')
    const nextEl = document.getElementById('nextLine')
    const box = document.getElementById('lyricBox')
    const frame = document.getElementById('frame')
    const playBtn = document.getElementById('playBtn')
    const lockBtn = document.getElementById('lockBtn')
    const dragTarget = frame
    const ICON_PLAY = '<svg viewBox="0 0 24 24"><path d="M8 5v14l11-7z"/></svg>'
    const ICON_PAUSE = '<svg viewBox="0 0 24 24"><path d="M7 5h4v14H7zM13 5h4v14h-4z"/></svg>'
    const ICON_LOCK = '<svg viewBox="0 0 24 24"><path d="M17 9h-1V7a4 4 0 0 0-8 0v2H7a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-8a2 2 0 0 0-2-2zm-7-2a2 2 0 0 1 4 0v2h-4z"/></svg>'
    const ICON_UNLOCK = '<svg viewBox="0 0 24 24"><path d="M17 9h-1V7a4 4 0 0 0-7.7-1.5l1.8.9A2 2 0 0 1 14 7v2H7a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-8a2 2 0 0 0-2-2z"/></svg>'

    let style = {}
    let dragging = false
    let pointerId = -1
    let heartbeat = null

    function applyStyle(s) {
      style = s || {}
      const size = Math.min(72, Math.max(16, Number(style.fontSize) || 28))
      box.style.fontSize = size + 'px'
      box.style.fontWeight = style.bold ? '800' : '600'
      box.style.setProperty('--lyric-color', style.color || '#ff375f')
      const align = style.alignment === 'left' ? 'left' : 'center'
      box.style.textAlign = align
      box.style.alignItems = align === 'left' ? 'flex-start' : 'center'
      box.style.setProperty('--user-opacity', String(Math.min(100, Math.max(40, Number(style.opacity) || 100)) / 100))
      document.body.classList.toggle('show-bg', Boolean(style.showBg))
      frame.style.setProperty('--user-bg', style.bgColor || 'rgba(0,0,0,.35)')
      frame.style.setProperty('--user-radius', (Number(style.bgRadius) || 12) + 'px')
      if (style.outline) {
        const ow = Number(style.outlineWidth) || 2
        const oc = style.outlineColor || 'rgba(0,0,0,.85)'
        const parts = []
        for (let dx = -8; dx <= 8; dx++) {
          for (let dy = -8; dy <= 8; dy++) {
            if ((dx || dy) && dx * dx + dy * dy <= ow * ow) parts.push(dx + 'px ' + dy + 'px 0 ' + oc)
          }
        }
        parts.push('0 2px 12px rgba(0,0,0,.4)')
        lineEl.style.textShadow = parts.join(',')
      } else {
        lineEl.style.textShadow = style.shadow === false ? 'none' : '0 2px 12px rgba(0,0,0,.5)'
      }
      nextEl.style.fontWeight = style.bold ? '700' : '500'
    }

    function endDrag(notify) {
      if (!dragging) return
      dragging = false
      clearInterval(heartbeat)
      heartbeat = null
      document.body.classList.remove('dragging')
      try { if (pointerId >= 0) dragTarget.releasePointerCapture(pointerId) } catch (_) {}
      pointerId = -1
      if (notify !== false) ipcRenderer.send('desktop-lyrics:drag:end')
    }

    document.getElementById('toolbar').addEventListener('click', function (event) {
      const button = event.target && event.target.closest ? event.target.closest('button[data-cmd]') : null
      if (!button) return
      event.stopPropagation()
      ipcRenderer.send('desktop-lyrics:command', button.getAttribute('data-cmd'))
    })

    dragTarget.addEventListener('pointerdown', function (event) {
      if (event.button !== 0 || !document.body.classList.contains('unlocked')) return
      if (event.target && event.target.closest && event.target.closest('button')) return
      endDrag()
      dragging = true
      pointerId = event.pointerId
      document.body.classList.add('dragging')
      try { dragTarget.setPointerCapture(pointerId) } catch (_) { endDrag(); return }
      ipcRenderer.send('desktop-lyrics:drag:start')
      heartbeat = setInterval(function () { ipcRenderer.send('desktop-lyrics:drag:move') }, 100)
      event.preventDefault()
    })

    window.addEventListener('pointermove', function (event) {
      if (!dragging) return
      if (!(event.buttons & 1)) { endDrag(); return }
      ipcRenderer.send('desktop-lyrics:drag:move')
    }, true)
    const endEvents = ['pointerup', 'pointercancel', 'mouseup', 'blur', 'pagehide']
    for (let i = 0; i < endEvents.length; i++) window.addEventListener(endEvents[i], function () { endDrag() }, true)
    window.addEventListener('mousemove', function (event) { if (dragging && !(event.buttons & 1)) endDrag() }, true)
    dragTarget.addEventListener('lostpointercapture', function () { endDrag() })
    document.addEventListener('visibilitychange', function () { if (document.hidden) endDrag() })
    document.addEventListener('keydown', function (event) { if (event.key === 'Escape') endDrag() })
    ipcRenderer.on('desktop-lyrics:drag:ended', function () { endDrag(false) })

    ipcRenderer.on('desktop-lyrics:state', function (_e, s) {
      if (!s) return
      if (s.style) applyStyle(s.style)
      const preview = !s.hasTrack || !s.line
      lineEl.textContent = preview ? 'BiliMusic · 桌面歌词已就绪' : s.line
      lineEl.classList.toggle('preview', preview)
      nextEl.textContent = s.hasTrack ? s.nextLine || '' : ''
      nextEl.style.display = s.hasTrack && s.nextLine && style.lineMode !== 'single' ? 'block' : 'none'
      document.body.classList.toggle('karaoke', !preview)
      const p = Number(s.progress)
      box.style.setProperty('--line-progress', Number.isFinite(p) ? String(Math.max(0, Math.min(1, p))) : '1')
      playBtn.innerHTML = s.isPlaying ? ICON_PAUSE : ICON_PLAY
      playBtn.title = s.isPlaying ? '暂停' : '播放'
      playBtn.setAttribute('aria-label', playBtn.title)
      lockBtn.innerHTML = s.locked ? ICON_LOCK : ICON_UNLOCK
      lockBtn.title = s.locked ? '解锁拖动' : '锁定位置'
      lockBtn.setAttribute('aria-label', lockBtn.title)
      if (s.locked || !s.visible) endDrag()
      document.body.classList.toggle('unlocked', !s.locked)
      document.body.classList.toggle('locked', Boolean(s.locked))
    })

    applyStyle({})
    lineEl.textContent = 'BiliMusic · 桌面歌词已就绪'
    lineEl.classList.add('preview')
    nextEl.style.display = 'none'
  </script>
</body>
</html>`
}
