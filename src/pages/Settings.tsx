import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import { useSearchParams, useLocation } from 'react-router-dom'
import { Captions, Check, Cloud, Download, FileDown, FileUp, FolderOpen, Github, Info, LogIn, LogOut, Monitor, Moon, Music2, Palette, RefreshCw, Settings as SettingsIcon, Sun, UserRound } from 'lucide-react'
import { MusicPageShell } from '@/components/AppleMusicPage'
import { SegmentedControl, SettingsGroup, SettingsRow, StyledSelect, ToggleSwitch } from '@/components/settings/SettingsControls'
import CloudSyncSettings from '@/components/settings/CloudSyncSettings'
import LyricsSettings from '@/components/settings/LyricsSettings'
import { useTheme } from '@/hooks/useTheme'
import { useAppSettings } from '@/hooks/useAppSettings'
import { useAuth } from '@/contexts/AuthContext'
import { usePlayer } from '@/contexts/PlayerContext'
import { openDownloadsFolder, getDownloadsFolderPath, friendlyDownloadError } from '@/services/downloadManager'
import { createPlaylistsExport, importPlaylistsFromText } from '@/utils/storage'
import { PROJECT_REPOSITORY, PROJECT_URL, RELEASES_URL } from '@/config/project'
import type { AppSettings, ThemeMode } from '@/types'

const sections = [
  { id: 'appearance', label: '外观与播放', icon: Palette },
  { id: 'downloads', label: '下载与本地音乐', icon: Download },
  { id: 'lyrics', label: '歌词', icon: Captions },
  { id: 'cloud', label: '云同步', icon: Cloud },
  { id: 'account', label: '账号与数据', icon: UserRound },
  { id: 'about', label: '关于', icon: Info },
]

export default function Settings() {
  const [params] = useSearchParams()
  const location = useLocation()
  const { mode, setMode } = useTheme()
  const { settings, setAppSettings } = useAppSettings()
  const { isLoggedIn, username, avatar, logout, setShowLogin } = useAuth()
  const { showToast } = usePlayer()
  const [active, setActive] = useState(() => sections.some(section => section.id === params.get('section')) ? params.get('section')! : 'appearance')
  const [query, setQuery] = useState('')
  const [directory, setDirectory] = useState('')
  const [playlistTransferMessage, setPlaylistTransferMessage] = useState('')
  const [appVersion, setAppVersion] = useState('')
  const [updateStatus, setUpdateStatus] = useState('')
  const [updateAction, setUpdateAction] = useState<'restart' | 'reload' | null>(null)
  const importInputRef = useRef<HTMLInputElement>(null)
  const pageRef = useRef<HTMLDivElement>(null)

  useLayoutEffect(() => {
    const terms = query.trim().toLocaleLowerCase().split(/\s+/).filter(Boolean)
    let matches = 0
    pageRef.current?.querySelectorAll<HTMLElement>('.settings-content > .settings-group').forEach(section => {
      section.hidden = terms.length ? !terms.every(term => section.textContent?.toLocaleLowerCase().includes(term)) : section.id !== active
      if (!section.hidden) matches++
    })
    pageRef.current?.setAttribute('data-no-matches', String(matches === 0))
  }, [active, query])

  // 支持从桌面歌词的“歌词设置”按钮等入口再次导航到指定分类（含同路径重复进入）
  useEffect(() => {
    const section = new URLSearchParams(location.search).get('section')
    if (!section || !sections.some(item => item.id === section)) return
    setActive(section)
    if ((location.state as { fromDesktopLyrics?: number } | null)?.fromDesktopLyrics) {
      setQuery('')
      pageRef.current?.closest<HTMLElement>('main.app-content')?.scrollTo({ top: 0, behavior: 'instant' })
    }
  }, [location])

  useEffect(() => {
    let disposed = false
    void getDownloadsFolderPath().then(value => { if (!disposed) setDirectory(value) }).catch(() => { if (!disposed) setDirectory('目录不可用，请重新选择') })
    return () => { disposed = true }
  }, [settings.downloadDir])

  useEffect(() => {
    void window.electronAPI?.getAppVersion?.().then(setAppVersion).catch(() => {})
    return window.electronAPI?.onUpdaterEvent?.(event => {
      switch (event.type) {
        case 'checking': setUpdateStatus('正在检查更新…'); setUpdateAction(null); break
        case 'unavailable': setUpdateStatus(event.message); setUpdateAction(null); break
        case 'up-to-date': setUpdateStatus(`已是最新版本（v${event.version}）`); setUpdateAction(null); break
        case 'available': setUpdateStatus(`发现新版本 v${event.version}，正在下载…`); setUpdateAction(null); break
        case 'progress': setUpdateStatus(`正在下载更新… ${event.percent}%`); break
        case 'downloaded': setUpdateStatus(`新版本 v${event.version} 已下载`); setUpdateAction('restart'); break
        case 'manual': setUpdateStatus('已打开下载页，请手动下载最新版本'); setUpdateAction(null); break
        case 'renderer-available': setUpdateStatus(`发现界面更新 v${event.version}，正在下载…`); break
        case 'renderer-progress': setUpdateStatus(`正在下载界面更新… ${event.percent}%`); break
        case 'renderer-ready-to-apply': setUpdateStatus('界面更新已就绪'); setUpdateAction('reload'); break
        case 'error': setUpdateStatus(`检查更新失败：${event.message}`); setUpdateAction(null); break
      }
    })
  }, [])

  const changeDownloadDir = async () => {
    try {
      if (!window.electronAPI?.selectFolder) throw new Error('请在桌面客户端中更改下载目录')
      const selected = await window.electronAPI.selectFolder()
      if (selected) { setAppSettings({ downloadDir: selected }); showToast('下载目录已更新，旧音轨仍可在原目录播放') }
    } catch (error) { showToast(friendlyDownloadError(error)) }
  }
  const exportPlaylists = () => {
    const payload = createPlaylistsExport()
    const blob = new Blob([JSON.stringify(payload, null, 2)], { type: 'application/json;charset=utf-8' })
    const url = URL.createObjectURL(blob)
    const link = document.createElement('a')
    link.href = url
    link.download = `bilimusic-playlists-${new Date().toISOString().slice(0, 10)}.json`
    link.click(); URL.revokeObjectURL(url)
    setPlaylistTransferMessage(`已导出 ${payload.playlists.length} 个歌单`)
  }
  const importPlaylists = async (file?: File) => {
    if (!file) return
    try {
      const result = importPlaylistsFromText(await file.text())
      setPlaylistTransferMessage(`已导入 ${result.imported} 个歌单${result.skipped ? `，跳过 ${result.skipped} 个无效项目` : ''}`)
    } catch (error) { setPlaylistTransferMessage(error instanceof Error ? error.message : '导入失败，请检查文件格式') }
    finally { if (importInputRef.current) importInputRef.current.value = '' }
  }
  const checkUpdate = async () => {
    setUpdateStatus('正在检查更新…'); setUpdateAction(null)
    try {
      if (!window.electronAPI?.checkForUpdate) throw new Error('请在桌面客户端中检查更新')
      await window.electronAPI.checkForUpdate()
    } catch (error) { setUpdateStatus(`检查更新失败：${error instanceof Error ? error.message : String(error)}`) }
  }

  const navigateSection = (id: string) => {
    const container = pageRef.current?.closest<HTMLElement>('main.app-content')
    setActive(id)
    setQuery('')
    container?.scrollTo({ top: 0, behavior: 'instant' })
  }

  return <MusicPageShell><div className='settings-page' ref={pageRef}>
    <header className='settings-header'><div><div className='settings-header__eyebrow'><SettingsIcon size={15} />BiliMusic 偏好设置</div><h1>设置</h1><p>管理播放、音乐文件、歌词与云端连接。</p></div><span className='settings-saved'><Check size={14} />常规偏好自动保存</span></header>
    <input className='settings-search' type='search' value={query} onChange={event => setQuery(event.target.value)} placeholder='搜索设置，例如：歌词、目录、同步…' aria-label='搜索设置' />
    <div className='settings-workspace'>
      <nav className='settings-nav' aria-label='设置分类'>{sections.map(({ id, label, icon: Icon }) => <button type='button' key={id} aria-current={active === id ? 'location' : undefined} onClick={() => navigateSection(id)}><Icon size={17} aria-hidden='true' />{label}</button>)}</nav>
      <div className='settings-content'>
        <p className='settings-no-matches' role='status'>没有找到相关设置，试试其他关键词。</p>
        <SettingsGroup id='appearance' title='外观与播放' description='熟悉的界面，舒服的聆听习惯。' icon={<Palette size={19} />}>
          <SettingsRow label='主题模式'><SegmentedControl options={[{ value: 'light' as ThemeMode, label: '浅色', icon: <Sun size={14} /> }, { value: 'dark' as ThemeMode, label: '深色', icon: <Moon size={14} /> }, { value: 'system' as ThemeMode, label: '系统', icon: <Monitor size={14} /> }]} value={mode} onChange={setMode} /></SettingsRow>
          <SettingsRow label='播放音质' description='下次加载音源时生效；实际编码和码率显示在播放器，音源不提供无损时会说明。'><StyledSelect value={settings.playQuality} onChange={playQuality => setAppSettings({ playQuality: playQuality as AppSettings['playQuality'] })} options={['标准', '高品质', '无损']} /></SettingsRow>
          <SettingsRow label='自动下一首' description='当前歌曲结束后继续播放队列；关闭后播完当前歌曲停止。单曲循环单独生效。'><ToggleSwitch checked={settings.autoPlay} onChange={() => setAppSettings({ autoPlay: !settings.autoPlay })} /></SettingsRow>
          <SettingsRow label='队列结束后推荐续播' description='顺序播放到队尾时获取新的推荐歌曲，需要开启“自动下一首”。'><ToggleSwitch checked={settings.recommendAfterQueue} disabled={!settings.autoPlay} onChange={() => setAppSettings({ recommendAfterQueue: !settings.recommendAfterQueue })} /></SettingsRow>
        </SettingsGroup>
        <SettingsGroup id='downloads' title='下载与本地音乐' description='文件放在哪里，以什么格式保存，由你决定。' icon={<Download size={19} />}>
          <SettingsRow label='下载目录'><div className='settings-path'><span title={directory}>{directory || '默认下载目录'}</span><button type='button' aria-label='打开下载目录' onClick={() => void openDownloadsFolder().catch(error => showToast(friendlyDownloadError(error)))}><FolderOpen size={14} />打开目录</button><button type='button' onClick={() => void changeDownloadDir()}>更改</button></div></SettingsRow>
          <SettingsRow label='下载格式'><StyledSelect value={settings.downloadFormat} onChange={downloadFormat => setAppSettings({ downloadFormat: downloadFormat as 'mp3' | 'm4a' })} options={[{ value: 'mp3', label: 'MP3 · 通用格式' }, { value: 'm4a', label: 'M4A · 原始音频' }]} /></SettingsRow>
          <div className='settings-format-note'><Info size={16} aria-hidden='true' /><div><strong>{settings.downloadFormat === 'mp3' ? 'MP3：更广泛的设备兼容性' : 'M4A：保留原始音频编码'}</strong><p>{settings.downloadFormat === 'mp3' ? '以 320 kbps 导出，写入歌名、歌手、专辑与可用封面。有损转码不会提高原始音质。' : '直接保存原始音频流，无需转码；请确认播放设备支持 M4A。'}</p></div></div>
          <SettingsRow label='本地歌曲名称' description='智能识别会避开数字歌名及与文件名完全冲突的标签，不修改原文件。'><StyledSelect value={settings.localNameSource} onChange={localNameSource => setAppSettings({ localNameSource: localNameSource as AppSettings['localNameSource'] })} options={[{ value: 'smart', label: '智能识别（推荐）' }, { value: 'filename', label: '优先使用文件名' }, { value: 'tags', label: '优先使用音频标签' }]} /></SettingsRow>
          <p className='settings-note'>更改名称来源后，曲库与播放队列会重新读取。FLAC、WAV、MP3、M4A 等本地音频均保留原文件；云端上传也不会转码。</p>
        </SettingsGroup>
        <LyricsSettings />
        <CloudSyncSettings />
        <SettingsGroup id='account' title='账号与数据' description='登录状态与歌单迁移。' icon={<UserRound size={19} />}>
          <div className='settings-account'><div className='settings-account__avatar'>{isLoggedIn && avatar ? <img src={avatar} alt='' width={44} height={44} /> : <UserRound size={22} />}</div><div className='settings-account__body'><span className={isLoggedIn ? 'is-online' : ''}>{isLoggedIn ? '已登录' : '未登录'}</span><strong>{isLoggedIn ? username : 'Bilibili 账号'}</strong></div><button type='button' onClick={isLoggedIn ? logout : () => setShowLogin(true)}>{isLoggedIn ? <LogOut size={14} /> : <LogIn size={14} />}{isLoggedIn ? '退出登录' : '扫码登录'}</button></div>
          <div className='settings-actions is-divided'><button type='button' onClick={exportPlaylists}><FileDown size={14} />导出歌单</button><button type='button' onClick={() => importInputRef.current?.click()}><FileUp size={14} />导入歌单</button><input ref={importInputRef} type='file' accept='application/json,.json' hidden aria-label='导入歌单文件' onChange={event => void importPlaylists(event.target.files?.[0])} />{playlistTransferMessage && <span role='status'>{playlistTransferMessage}</span>}</div>
        </SettingsGroup>
        <SettingsGroup id='about' title='关于 BiliMusic' icon={<Music2 size={19} />}>
          <SettingsRow label='当前版本'><span className='settings-version'>{appVersion ? `BiliMusic v${appVersion}` : 'BiliMusic'}</span></SettingsRow>
          <SettingsRow label='更新来源' description='仅检查此项目的正式 Releases。'><span className='settings-version'>{PROJECT_REPOSITORY}</span></SettingsRow>
          <div className='settings-actions'><button type='button' onClick={() => void checkUpdate()}><RefreshCw size={14} />检查更新</button>{updateAction && <button type='button' onClick={() => updateAction === 'restart' ? window.electronAPI?.quitAndInstall?.() : window.electronAPI?.applyRendererUpdate?.()}><RefreshCw size={14} />{updateAction === 'restart' ? '重启并安装' : '立即重载'}</button>}<button type='button' onClick={() => void window.electronAPI?.openExternal(PROJECT_URL)}><Github size={14} />关于项目</button><button type='button' onClick={() => void window.electronAPI?.openExternal(RELEASES_URL)}><Download size={14} />版本发布页</button>{updateStatus && <span role='status'>{updateStatus}</span>}</div>
        </SettingsGroup>
      </div>
    </div>
  </div></MusicPageShell>
}
