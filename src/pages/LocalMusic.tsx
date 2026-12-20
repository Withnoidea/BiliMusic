import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { AlertCircle, Clock3, CloudUpload, Download, FolderOpen, HardDrive, MoreHorizontal, Music2, Play, RefreshCw, Search, Trash2, X } from 'lucide-react'
import { useSearchParams } from 'react-router-dom'
import { usePlayer } from '@/contexts/PlayerContext'
import { useDialog } from '@/contexts/DialogContext'
import { ActionButton, EmptyLibrary, MusicPageShell, TrackList, TrackListRow } from '@/components/AppleMusicPage'
import DownloadQueuePanel from '@/components/DownloadQueuePanel'
import AddToPlaylistButton from '@/components/AddToPlaylistButton'
import AppDialog from '@/components/AppDialog'
import SelectMenu from '@/components/SelectMenu'
import Tooltip from '@/components/Tooltip'
import TrackArtwork from '@/components/TrackArtwork'
import CloudLibraryPanel from '@/components/CloudLibraryPanel'
import { BatchPlaylistDialog, LibraryFoldersDialog, TrackNameDialog } from '@/components/LibraryDialogs'
import { downloadedUploadItems, localUploadItems, refreshCloudLibrary, useCloudLibrary } from '@/services/cloudSync'
import { cloudEntryFor } from '@/utils/cloudTracks'
import { runSync } from '@/utils/sync'
import { loadFavoriteTracks, loadPlaylists, saveFavoriteTracks, savePlaylists } from '@/utils/storage'
import { filterLocalTracks, formatLibraryDuration, mergeLocalMusic } from '@/utils/localLibrary'
import type { LocalLibrarySort } from '@/utils/localLibrary'
import type { Track } from '@/types'
import { useAppSettings } from '@/hooks/useAppSettings'
import { downloadSingleTrack, friendlyDownloadError, getDownloadedTracks, getDownloadsFolderPath, openDownloadsFolder, removeDownloadedTrack, saveDownloadedTracks, useDownloadQueue } from '@/services/downloadManager'

const PAGE_SIZE = 100
type Library = { folder: string | null; folders?: string[]; tracks: Track[]; scanWarnings: string[]; downloads?: Array<{ id: string; fileKey: string }> }

export default function LocalMusic() {
  const [params, setParams] = useSearchParams()
  const player = usePlayer()
  const { confirm } = useDialog()
  const { settings, setAppSettings } = useAppSettings()
  const [folder, setFolder] = useState<string | null>(null)
  const [folders, setFolders] = useState<string[]>([])
  const [managing, setManaging] = useState(false)
  const [selected, setSelected] = useState<Set<string>>(new Set())
  const [selecting, setSelecting] = useState(false)
  const [playlistDialog, setPlaylistDialog] = useState(false)
  const [editing, setEditing] = useState<Track | null>(null)
  const [contextTrack, setContextTrack] = useState<Track | null>(null)
  const [uploading, setUploading] = useState(false)
  const cloudEntries = useCloudLibrary()
  const [folderTracks, setFolderTracks] = useState<Track[]>([])
  const [downloads, setDownloads] = useState(getDownloadedTracks)
  const [available, setAvailable] = useState<Array<{ id: string; fileKey: string }>>([])
  const [downloadDirectory, setDownloadDirectory] = useState('')
  const [source, setSource] = useState<'all' | 'folder' | 'download' | 'tasks' | 'cloud'>(params.get('view') === 'cloud' ? 'cloud' : params.get('view') === 'tasks' ? 'tasks' : 'all')
  const [loading, setLoading] = useState(true)
  const [deleting, setDeleting] = useState(false)
  const [error, setError] = useState('')
  const [warnings, setWarnings] = useState<string[]>([])
  const [query, setQuery] = useState('')
  const [format, setFormat] = useState('all')
  const [sort, setSort] = useState<LocalLibrarySort>('title')
  const [visibleLimit, setVisibleLimit] = useState(PAGE_SIZE)
  const jobs = useDownloadQueue()
  const activeJobs = jobs.filter(job => job.state !== 'completed')
  const requestRef = useRef(0)

  const applyLibrary = useCallback((library: Library) => {
    setFolder(library.folder)
    setFolders(library.folders || (library.folder ? [library.folder] : []))
    setFolderTracks(library.tracks)
    setAvailable(library.downloads || [])
    setWarnings(library.scanWarnings || [])
    setVisibleLimit(PAGE_SIZE)
    window.dispatchEvent(new CustomEvent('bilimusic:local-library-updated', { detail: library.tracks }))
  }, [])

  const refresh = useCallback(async (force = false) => {
    const request = ++requestRef.current
    setLoading(true)
    setError('')
    try {
      const api = window.electronAPI?.localMusic
      if (!api) throw new Error('请在 BiliMusic 桌面版中管理本地音乐。')
      const saved = getDownloadedTracks()
      setDownloads(saved)
      const files = saved.map(track => ({ id: track.id, filename: track.localFilename, directory: track.filePath?.replace(/[/\\][^/\\]+$/, ''), size: track.fileSize }))
      const library = await api.list(settings.localNameSource, files, force)
      if (request === requestRef.current) applyLibrary(library)
    } catch (loadError) {
      if (request === requestRef.current) setError(friendlyDownloadError(loadError))
    } finally {
      if (request === requestRef.current) setLoading(false)
    }
  }, [applyLibrary, settings.localNameSource])

  useEffect(() => {
    void refresh()
    const changed = () => void refresh()
    window.addEventListener('bilimusic_downloads_changed', changed)
    const unsubscribe = window.electronAPI?.localMusic?.onChanged?.(changed)
    return () => { requestRef.current++; unsubscribe?.(); window.removeEventListener('bilimusic_downloads_changed', changed) }
  }, [refresh])
  useEffect(() => {
    const view = params.get('view')
    setSource(view === 'cloud' || view === 'tasks' || view === 'folder' || view === 'download' ? view : 'all')
  }, [params])
  useEffect(() => {
    void getDownloadsFolderPath().then(setDownloadDirectory).catch(() => setDownloadDirectory('下载目录不可用，请到设置中更改'))
  }, [settings.downloadDir])

  const chooseFolder = async () => {
    if (loading) return
    if (folders.length) { setManaging(true); return }
    try {
      const library = await window.electronAPI?.localMusic?.addFolder()
      if (library) { setQuery(''); setFormat('all'); await refresh() }
    } catch (loadError) { setError(friendlyDownloadError(loadError)) }
  }

  const tracks = useMemo(() => mergeLocalMusic(folderTracks, downloads, available).map(track => { const cloud = cloudEntryFor(track, cloudEntries); return cloud ? { ...track, cloudId: cloud.id, cloudFilename: cloud.filename, cloudSize: cloud.size } : track }), [folderTracks, downloads, available, cloudEntries])
  const downloaded = useMemo(() => tracks.filter(track => track.downloadId), [tracks])
  const sourceTracks = useMemo(() => source === 'folder' ? tracks.filter(track => track.localSource !== 'download') : source === 'download' ? downloaded : tracks, [source, tracks, downloaded])
  const filtered = useMemo(() => filterLocalTracks(sourceTracks, query, format, sort), [sourceTracks, query, format, sort])
  const formats = useMemo(() => [...new Set(sourceTracks.map(track => track.audioFormat).filter((value): value is string => Boolean(value)))].sort(), [sourceTracks])
  const totalDuration = useMemo(() => tracks.reduce((total, track) => total + (Number.isFinite(track.duration) && track.duration > 0 ? track.duration : 0), 0), [tracks])
  const currentLocalTrack = player.currentTrack?.isLocal ? player.currentTrack : null
  const clearFilters = () => { setQuery(''); setFormat('all'); setVisibleLimit(PAGE_SIZE) }
  const selectedTracks = filtered.filter(track => selected.has(track.id))
  const missing = downloads.filter(track => !available.some(item => item.id === track.id))
  const remove = async (track?: Track, selection?: Track[]) => {
    if (deleting) return
    const ids = track?.downloadId ? [track.downloadId] : (selection || downloaded).flatMap(item => item.downloadId ? [item.downloadId] : [])
    if (!ids.length) return
    const accepted = await confirm({
      title: track ? '删除本地文件？' : '清理已下载音频？',
      description: track ? '这首歌曲的下载文件将从设备中删除，需要时可重新下载。' : `将删除 ${ids.length} 首已下载音频，需要时可重新下载。`,
      detail: track ? `《${track.title}》 · ${track.artist}\n收藏和歌单记录会保留。` : '仅清理 BiliMusic 下载的文件。音乐文件夹中的其他文件、收藏与歌单记录会保留。',
      confirmLabel: track ? '删除文件' : '清理音频', cancelLabel: '保留文件', tone: 'danger',
    })
    if (!accepted) return
    setDeleting(true)
    try { for (const id of new Set(ids)) await removeDownloadedTrack(id); player.showToast(track ? '本地文件已删除' : '已下载音频已清理') }
    catch (removeError) { player.showToast(friendlyDownloadError(removeError)) }
    finally { setDeleting(false); setSelected(new Set()); await refresh() }
  }

  const upload = async (selection: Track[]) => {
    if (uploading) return
    setUploading(true)
    try {
      const api = window.electronAPI?.cloudSync
      if (!api || !(await api.getConfig()).configured) throw new Error('请先在设置的云同步中保存连接')
      const ids = new Set(selection.map(track => track.id))
      const downloadIds = new Set(selection.map(track => track.downloadId).filter(Boolean))
      const items = [...downloadedUploadItems().filter(item => ids.has(item.id) || downloadIds.has(item.id)), ...(await localUploadItems(settings.localNameSource)).filter(item => ids.has(item.id))]
      if (!items.length) throw new Error('所选歌曲的原文件暂时不可用')
      const result = await api.upload(items)
      await refreshCloudLibrary()
      if (result.failed) throw new Error(result.message)
      player.showToast((await runSync()).message)
    } catch (error) { player.showToast(friendlyDownloadError(error)) }
    finally { setUploading(false) }
  }
  const rename = async (title: string, artist: string) => {
    if (!editing) return
    const displayUpdatedAt = new Date().toISOString()
    if (editing.id.startsWith('local-')) await window.electronAPI?.localMusic?.setDisplay(editing.id, title, artist)
    else saveDownloadedTracks(getDownloadedTracks().map(track => track.id === (editing.downloadId || editing.id) ? { ...track, title, artist, displayUpdatedAt } : track))
    const update = (track: Track) => track.id === editing.id || (editing.cloudId && track.cloudId === editing.cloudId) ? { ...track, title, artist, displayUpdatedAt } : track
    saveFavoriteTracks(loadFavoriteTracks().map(update))
    savePlaylists(loadPlaylists().map(playlist => playlist.tracks.some(track => update(track) !== track) ? { ...playlist, tracks: playlist.tracks.map(update), updatedAt: displayUpdatedAt } : playlist))
    await refresh(true)
  }

  return <MusicPageShell>
    <section className='local-library' data-density={settings.libraryDensity} aria-label='本地音乐曲库' aria-busy={loading}>
      <header className='local-library__hero'>
        <div className='local-library__identity'>
          <div className='local-library__artwork' aria-hidden='true'><Music2 size={31} strokeWidth={1.5} /><TrackArtwork track={currentLocalTrack || tracks[0] || null} lazy={false} /></div>
          <div><p className='local-library__eyebrow'><HardDrive size={12} /> 你的离线音乐库</p><h1>本地音乐</h1><p className='local-library__description'>文件夹与已下载歌曲，统一管理，随时聆听。</p>
            <div className='local-library__stats' aria-live='polite'><span><strong>{tracks.length}</strong> 首歌曲</span><span><Clock3 size={13} />{totalDuration > 0 ? formatLibraryDuration(totalDuration) : loading ? '正在读取音频信息' : '等待你的音乐'}</span></div>
          </div>
        </div>
        <div className='local-library__hero-actions'>{tracks.length > 0 && source !== 'tasks' && source !== 'cloud' && <ActionButton disabled={loading || !filtered.length} onClick={() => player.playAll(filtered)}><Play size={15} fill='currentColor' />播放全部{filtered.length !== tracks.length ? ` (${filtered.length})` : ''}</ActionButton>}<button className='local-library__folder-button' type='button' disabled={loading} onClick={() => void chooseFolder()}><FolderOpen size={15} />{folder ? '管理文件夹' : '添加音乐文件夹'}</button></div>
      </header>
      <div className='local-library__tabs' role='group' aria-label='本地音乐来源'>
        {[{ value: 'all' as const, label: '全部音乐', count: tracks.length }, { value: 'folder' as const, label: '文件夹', count: folderTracks.length }, { value: 'download' as const, label: '已下载', count: downloaded.length }, { value: 'cloud' as const, label: '云端音乐', count: cloudEntries.length }, { value: 'tasks' as const, label: '下载任务', count: activeJobs.length }].map(tab => <button type='button' key={tab.value} aria-pressed={source === tab.value} onClick={() => { setSource(tab.value); setParams({ view: tab.value }, { replace: true }); clearFilters(); setSelected(new Set()) }}>{tab.label}<span>{tab.count}</span></button>)}
      </div>
      {source === 'tasks' ? <DownloadQueuePanel /> : source === 'cloud' ? <CloudLibraryPanel localCloudIds={new Set(tracks.flatMap(track => track.cloudId ? [track.cloudId] : []))} /> : <>
        <div className='local-library__locations'>
          {folder && source !== 'download' && <div className='local-library__folder'><FolderOpen size={17} /><span title={folders.join('\n')}>{folders.length > 1 ? `${folders.length} 个音乐文件夹` : folder.split(/[/\\]/).pop()}</span><button type='button' disabled={loading} onClick={() => setManaging(true)}>管理位置</button><button type='button' className='local-library__refresh' aria-label='刷新本地曲库' title='重新扫描文件夹并读取音频信息' disabled={loading} onClick={() => void refresh(true)}><RefreshCw size={15} className={loading ? 'spin' : ''} /></button></div>}
          {(source === 'download' || (!folder && downloads.length > 0)) && <div className='local-library__folder'><Download size={17} /><span title={downloadDirectory}>{downloadDirectory || '下载目录'}</span><button type='button' onClick={() => void openDownloadsFolder().catch(openError => player.showToast(friendlyDownloadError(openError)))}>打开目录</button>{downloaded.length > 0 && <button type='button' disabled={deleting} className='local-library__clear' onClick={() => void remove()}><Trash2 size={14} />清理已下载音频</button>}</div>}
        </div>
        {error && <div role='alert' className='local-library__notice local-library__notice--error'><AlertCircle size={17} /><span>{error}</span><button type='button' disabled={loading} onClick={() => void refresh()}>重试</button></div>}
        {warnings.map(warning => <div key={warning} role='status' className='local-library__notice'><AlertCircle size={16} /><span>{warning}</span></div>)}
        {missing.length > 0 && <details className='library-missing'><summary>{missing.length} 个下载记录的文件暂时不可用，查看或修复</summary>{missing.slice(0, 50).map(track => <div key={track.id}><span>{track.title}</span><button disabled={loading} onClick={() => void downloadSingleTrack(track).then(() => refresh(true)).catch(error => player.showToast(friendlyDownloadError(error)))}>{track.cloudId ? '从云端恢复' : '重新下载'}</button></div>)}<p>记录和歌单仍保留；音乐文件夹位置改变时，可在“管理位置”中重新定位。</p></details>}
        {tracks.length > 0 && <div className='library-batch'><button type='button' aria-pressed={selecting} onClick={() => { setSelecting(value => !value); setSelected(new Set()) }}>{selecting ? '退出多选' : '多选管理'}</button><button type='button' aria-pressed={settings.libraryDensity === 'compact'} onClick={() => setAppSettings({ libraryDensity: settings.libraryDensity === 'compact' ? 'comfortable' : 'compact' })} className='library-density-toggle'>{settings.libraryDensity === 'compact' ? '舒适列表' : '紧凑列表'}</button>{selecting && <><label><input type='checkbox' aria-label='选择全部本地歌曲' checked={filtered.length > 0 && filtered.every(track => selected.has(track.id))} onChange={event => setSelected(event.target.checked ? new Set(filtered.map(track => track.id)) : new Set())} />已选 {selectedTracks.length} 首</label><button disabled={!selectedTracks.length} onClick={() => setPlaylistDialog(true)}>加入歌单</button><button disabled={uploading || !selectedTracks.length} onClick={() => void upload(selectedTracks)}><CloudUpload size={14} />上传云端</button><button disabled={deleting || !selectedTracks.some(track => track.downloadId)} onClick={() => void remove(undefined, selectedTracks)}>删除下载副本</button></>}</div>}
        {tracks.some(track => track.metadataWarning) && <div role='status' className='local-library__notice'><AlertCircle size={16} /><span>{tracks.filter(track => track.metadataWarning).length} 首歌曲的标签与文件名不一致，已使用文件名。可在设置的“下载与本地音乐”中更改名称来源。</span></div>}
        {tracks.length > 0 && <div className='local-library__tools'><div className='local-library__search'><Search size={16} aria-hidden='true' /><input aria-label='搜索本地音乐' placeholder='搜索曲名、歌手或专辑' value={query} onChange={event => { setQuery(event.target.value); setVisibleLimit(PAGE_SIZE) }} onKeyDown={event => { if (event.key === 'Escape') { setQuery(''); setVisibleLimit(PAGE_SIZE) } }} />{query && <button type='button' aria-label='清除本地音乐搜索' onClick={clearFilters}><X size={15} /></button>}</div>
          <div className='local-library__sort'><SelectMenu ariaLabel='本地音乐排序' align='end' value={sort} onChange={value => { setSort(value as LocalLibrarySort); setVisibleLimit(PAGE_SIZE) }} options={[{ value: 'title', label: '按曲名排序' }, { value: 'artist', label: '按歌手排序' }, { value: 'album', label: '按专辑排序' }, { value: 'duration', label: '时长从长到短' }]} /></div></div>}
        {formats.length > 1 && <div className='local-library__filters' role='group' aria-label='按音频格式筛选'>{['all', ...formats].map(value => <button key={value} type='button' aria-pressed={format === value} onClick={() => { setFormat(value); setVisibleLimit(PAGE_SIZE) }}>{value === 'all' ? '全部格式' : value}</button>)}</div>}
        {loading && tracks.length === 0 ? <div className='local-library__loading' role='status'><RefreshCw size={20} className='spin' /><strong>正在读取你的音乐</strong><span>扫描文件夹与已下载音频…</span></div>
          : sourceTracks.length === 0 ? <EmptyLibrary icon={<Music2 size={36} />} title={source === 'download' ? '还没有已下载的音乐' : folder ? '这里还没有音乐' : '把你的音乐，带到这里'} subtitle={source === 'download' ? '在搜索或歌单中下载歌曲，完成后会自动加入本地音乐。' : '添加音乐文件夹，或下载几首喜欢的歌；同一个文件只显示一次。'} />
            : filtered.length === 0 ? <div className='local-library__no-results'><Search size={28} /><strong>没有找到匹配的音乐</strong><p>试试其他歌名、歌手或专辑，或清除格式筛选。</p><button type='button' onClick={clearFilters}>清除筛选</button></div>
              : <><div className='local-library__columns' aria-hidden='true'><span>曲目 · {filtered.length}</span><span><Clock3 size={12} /> 时长</span><span>操作</span></div>
                <TrackList>{filtered.slice(0, visibleLimit).map((track, index) => <TrackListRow key={track.id} index={index + 1} track={track} isCurrent={player.currentTrack?.id === track.id} isPlaying={player.isPlaying} onPlay={() => { if (selecting) setSelected(current => { const next = new Set(current); if (next.has(track.id)) next.delete(track.id); else next.add(track.id); return next }); else player.playFromList(track, filtered) }} onContextMenu={event => { event.preventDefault(); setContextTrack(track) }} leading={selecting ? <input type='checkbox' aria-label={`选择 ${track.title}`} checked={selected.has(track.id)} onClick={event => event.stopPropagation()} onChange={event => setSelected(current => { const next = new Set(current); if (event.target.checked) next.add(track.id); else next.delete(track.id); return next })} /> : undefined} extra={<><span className='local-library__format' title={track.cloudId ? '本地＋云端' : '仅本地'}>{track.cloudId ? '云✓' : track.audioFormat || '音频'}</span><AddToPlaylistButton track={track} size={14} /><Tooltip label='更多操作'><button type='button' className='track-action-button' aria-label={`${track.title} 的更多操作`} onClick={event => { event.stopPropagation(); setContextTrack(track) }}><MoreHorizontal size={16} /></button></Tooltip>{track.downloadId && <Tooltip label='删除本地音轨'><button type='button' disabled={deleting} className='track-action-button' aria-label={`删除 ${track.title} 的下载文件`} onClick={event => { event.stopPropagation(); void remove(track) }}><Trash2 size={15} /></button></Tooltip>}</>} />)}</TrackList>
                <footer className='local-library__footer'><span>{filtered.length !== sourceTracks.length ? `找到 ${filtered.length} 首 / 共 ${sourceTracks.length} 首` : `共 ${sourceTracks.length} 首歌曲`}{filtered.length > visibleLimit ? ` · 已显示 ${visibleLimit} 首` : ''}</span>{filtered.length > visibleLimit && <button type='button' onClick={() => setVisibleLimit(value => value + PAGE_SIZE)}>再显示 {Math.min(PAGE_SIZE, filtered.length - visibleLimit)} 首</button>}</footer></>}
      </>}
    </section>
    {managing && <LibraryFoldersDialog folders={folders} onClose={() => setManaging(false)} onChanged={() => refresh(true)} />}
    {playlistDialog && <BatchPlaylistDialog tracks={selectedTracks} onClose={() => { setPlaylistDialog(false); setSelecting(false); setSelected(new Set()) }} />}
    {editing && <TrackNameDialog track={editing} onClose={() => setEditing(null)} onSave={rename} />}
    {contextTrack && <AppDialog title={contextTrack.title} description={contextTrack.artist} icon={<Music2 size={21} />} onClose={() => setContextTrack(null)}><div className='library-track-menu'><button onClick={() => { player.playFromList(contextTrack, filtered); setContextTrack(null) }}><Play size={16} />立即播放</button><button onClick={() => { setEditing(contextTrack); setContextTrack(null) }}>修正显示歌名与歌手</button><button disabled={uploading} onClick={() => { void upload([contextTrack]); setContextTrack(null) }}><CloudUpload size={16} />上传原音频到云端</button><button onClick={() => { const item = contextTrack; setContextTrack(null); if (item.id.startsWith('local-')) void window.electronAPI?.localMusic?.showFile(item.id).catch(error => player.showToast(friendlyDownloadError(error))); else { const file = getDownloadedTracks().find(track => track.id === (item.downloadId || item.id)); const directory = file?.filePath?.replace(/[/\\][^/\\]+$/, ''); if (directory) void window.electronAPI?.openPath(directory).catch(error => player.showToast(friendlyDownloadError(error))) } }}><FolderOpen size={16} />打开文件位置</button></div></AppDialog>}
  </MusicPageShell>
}
