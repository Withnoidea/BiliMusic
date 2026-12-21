import { useEffect, useState } from 'react'
import { Captions, Lock, LockOpen, Play, RotateCcw, Settings as SettingsIcon, SkipBack, SkipForward, X } from 'lucide-react'
import { useAppSettings } from '@/hooks/useAppSettings'
import { DEFAULT_DESKTOP_LYRICS, loadDesktopLyricsSettings, saveDesktopLyricsSettings, type DesktopLyricsSettings } from '@/hooks/useDesktopLyrics'
import type { DesktopLyricsStyle } from '@/types/electron.d'
import { SegmentedControl, SettingsGroup, SettingsRange, SettingsRow, ToggleSwitch } from './SettingsControls'

export default function LyricsSettings() {
  const { settings, setAppSettings } = useAppSettings()
  const [desktop, setDesktop] = useState(loadDesktopLyricsSettings)
  useEffect(() => {
    const update = () => setDesktop(loadDesktopLyricsSettings())
    window.addEventListener('DESKTOP_LYRICS_CHANGED_EVENT', update)
    return () => window.removeEventListener('DESKTOP_LYRICS_CHANGED_EVENT', update)
  }, [])
  const update = (patch: { enabled?: boolean; locked?: boolean; style?: Partial<DesktopLyricsStyle> }) => {
    const current = loadDesktopLyricsSettings()
    const next: DesktopLyricsSettings = { ...current, ...patch, style: { ...current.style, ...patch.style } }
    setDesktop(next); saveDesktopLyricsSettings(next)
  }
  return <SettingsGroup id='lyrics' title='歌词' description='播放页与桌面，各有适合的阅读方式。' icon={<Captions size={19} />}>
    <SettingsRow label='显示歌词' description='播放页与桌面歌词使用相同的匹配结果；支持手动更换与时间校准。'><ToggleSwitch checked={settings.showLyrics} onChange={() => setAppSettings({ showLyrics: !settings.showLyrics })} /></SettingsRow>
    <div className='settings-lyric-preview' style={{ textAlign: settings.lyricAlignment }} aria-label='播放页歌词样式预览'><small>播放页预览</small><p className='settings-lyric-preview__muted'>让旋律，慢慢流淌</p><p style={{ fontSize: Math.min(settings.lyricFontSize, 36) }}>把喜欢的歌，听进生活</p>{settings.lyricTranslation && <span>Keep your favourite music close.</span>}</div>
    <SettingsRow label='播放页字号'><SettingsRange value={settings.lyricFontSize} min={20} max={44} unit=' px' onChange={lyricFontSize => setAppSettings({ lyricFontSize })} /></SettingsRow>
    <SettingsRow label='歌词对齐'><SegmentedControl options={[{ value: 'left' as const, label: '左对齐' }, { value: 'center' as const, label: '居中' }]} value={settings.lyricAlignment} onChange={lyricAlignment => setAppSettings({ lyricAlignment })} /></SettingsRow>
    <SettingsRow label='显示译文' description='歌词源包含同时间轴的译文时，在原文下方显示。'><ToggleSwitch checked={settings.lyricTranslation} onChange={() => setAppSettings({ lyricTranslation: !settings.lyricTranslation })} /></SettingsRow>
    <SettingsRow label='背景歌词柔焦' description='轻微模糊远离当前行的歌词；关闭后每一行都保持清晰。'><ToggleSwitch checked={settings.lyricBlur} onChange={() => setAppSettings({ lyricBlur: !settings.lyricBlur })} /></SettingsRow>
    <p className='settings-note'>自动匹配优先使用同名 LRC 和内嵌歌词，再查找在线歌词。匹配不准时，可在播放页选择“匹配歌词”；时间不同步时，按每次 0.5 秒调整，仅对此歌曲生效。</p>
    <div className='settings-subheading'><h3>桌面歌词</h3><span>悬浮显示，锁定后不可拖动，悬停可解锁</span></div>
    <SettingsRow label='启用桌面歌词' description='关闭歌词总开关时，桌面悬浮歌词也会隐藏。'><ToggleSwitch checked={desktop.enabled} onChange={() => update({ enabled: !desktop.enabled })} /></SettingsRow>
    <div className='settings-desktop-preview' aria-label='桌面歌词样式预览'><div style={{ color: desktop.style.color, fontSize: Math.min(desktop.style.fontSize, 34), fontWeight: desktop.style.bold ? 800 : 600, textAlign: desktop.style.alignment || 'center', backgroundColor: desktop.style.showBg ? desktop.style.bgColor : 'rgba(60,60,60,.62)', border: '1.5px solid rgba(255,255,255,.22)', borderRadius: desktop.style.showBg ? desktop.style.bgRadius : 8, padding: '6px 20px 10px', display: 'inline-flex', flexDirection: 'column', alignItems: desktop.style.alignment === 'left' ? 'flex-start' : 'center', width: '100%', maxWidth: '100%', boxShadow: '0 6px 20px rgba(0,0,0,.24)' }}><div className='settings-desktop-preview__toolbar' aria-hidden='true'><SkipBack size={11} /><Play size={11} /><SkipForward size={11} /><Lock size={11} /><SettingsIcon size={11} /><X size={11} /></div><span className='settings-desktop-preview__line' style={{ color: desktop.style.color, opacity: (desktop.style.opacity ?? 100) / 100, textShadow: desktop.style.outline ? '0 1px 2px #000, 0 0 4px #000' : 'none' }}>把喜欢的歌，听进生活</span>{desktop.style.lineMode !== 'single' && <small className='settings-desktop-preview__next' style={{ opacity: ((desktop.style.opacity ?? 100) / 100) * .94 }}>下一句，也值得期待</small>}</div><span>实时预览 · 启用后可在桌面拖动位置</span></div>
    <SettingsRow label='位置锁定' description={desktop.locked ? '位置已锁定，不可拖动；将鼠标移到歌词上可解锁、切歌或打开歌词设置。' : '拖动到合适位置后，点击锁定可避免误触移动。'}><button className='settings-plain-button' type='button' onClick={() => update({ locked: !desktop.locked })}>{desktop.locked ? <LockOpen size={14} /> : <Lock size={14} />}{desktop.locked ? '解锁拖动' : '锁定位置'}</button></SettingsRow>
    <SettingsRow label='显示行数'><SegmentedControl options={[{ value: 'single' as const, label: '单行' }, { value: 'double' as const, label: '双行' }]} value={desktop.style.lineMode || 'double'} onChange={lineMode => update({ style: { lineMode } })} /></SettingsRow>
    <SettingsRow label='桌面字号'><SettingsRange value={desktop.style.fontSize} min={18} max={64} unit=' px' onChange={fontSize => update({ style: { fontSize } })} /></SettingsRow>
    <SettingsRow label='桌面对齐'><SegmentedControl options={[{ value: 'left' as const, label: '左对齐' }, { value: 'center' as const, label: '居中' }]} value={desktop.style.alignment || 'center'} onChange={alignment => update({ style: { alignment } })} /></SettingsRow>
    <SettingsRow label='文字颜色'><div className='settings-colors' role='group' aria-label='桌面歌词颜色'>{[{ color: '#ff6091', name: '粉色' }, { color: '#ffffff', name: '白色' }, { color: '#ffdc73', name: '暖金' }, { color: '#83e8bb', name: '薄荷绿' }, { color: '#79baff', name: '蓝色' }].map(item => <button key={item.color} type='button' aria-label={item.name} title={item.name} aria-pressed={desktop.style.color === item.color} style={{ backgroundColor: item.color }} onClick={() => update({ style: { color: item.color } })} />)}<input type='color' aria-label='自定义桌面歌词颜色' value={desktop.style.color.startsWith('#') ? desktop.style.color : '#ff6091'} onChange={event => update({ style: { color: event.target.value } })} /></div></SettingsRow>
    <SettingsRow label='不透明度'><SettingsRange value={desktop.style.opacity ?? 100} min={40} max={100} step={5} unit='%' onChange={opacity => update({ style: { opacity } })} /></SettingsRow>
    <SettingsRow label='文字描边' description='在浅色壁纸上保持清晰。'><ToggleSwitch checked={desktop.style.outline} onChange={() => update({ style: { outline: !desktop.style.outline } })} /></SettingsRow>
    <SettingsRow label='半透明背景'><ToggleSwitch checked={desktop.style.showBg} onChange={() => update({ style: { showBg: !desktop.style.showBg } })} /></SettingsRow>
    <SettingsRow label='加粗文字'><ToggleSwitch checked={desktop.style.bold} onChange={() => update({ style: { bold: !desktop.style.bold } })} /></SettingsRow>
    <div className='settings-actions'><button type='button' onClick={() => { const next = { ...DEFAULT_DESKTOP_LYRICS, enabled: desktop.enabled, style: { ...DEFAULT_DESKTOP_LYRICS.style } }; setDesktop(next); saveDesktopLyricsSettings(next) }}><RotateCcw size={14} />重置桌面样式</button></div>
  </SettingsGroup>
}
