import { useEffect, useMemo, useState } from 'react'
import { Cloud, Download, Play, RefreshCw, Search } from 'lucide-react'
import { Link } from 'react-router-dom'
import { usePlayer } from '@/contexts/PlayerContext'
import { refreshCloudLibrary, restoreCloudTrack, useCloudLibrary, useCloudTransfer } from '@/services/cloudSync'
import { cloudTrack } from '@/utils/cloudTracks'
import { isSyncing, runSync, SYNC_STATE_EVENT } from '@/utils/sync'
import { filterLocalTracks } from '@/utils/localLibrary'
import { getDownloadedTracks } from '@/services/downloadManager'
import CloudTransferPanel from './CloudTransferPanel'

export default function CloudLibraryPanel({ localCloudIds }: { localCloudIds: Set<string> }) {
  const entries = useCloudLibrary()
  const transfer = useCloudTransfer()
  const player = usePlayer()
  const [query, setQuery] = useState('')
  const [busy, setBusy] = useState(false)
  const [syncing, setSyncing] = useState(isSyncing)
  const [message, setMessage] = useState('')
  const [restored, setRestored] = useState<Awaited<ReturnType<typeof restoreCloudTrack>> | null>(null)
  const [selected, setSelected] = useState<Set<string>>(new Set())
  const [limit, setLimit] = useState(100)
  const tracks = useMemo(() => filterLocalTracks(entries.map(cloudTrack), query, 'all', 'title'), [entries, query])
  const blocked = busy || transfer.running || syncing
  const act = async (task: () => Promise<void>) => {
    if (blocked) return
    setBusy(true); setMessage('')
    try { await task() } catch (error) { setMessage(error instanceof Error ? error.message : String(error)) }
    finally { setBusy(false) }
  }
  useEffect(() => {
    let active = true
    void refreshCloudLibrary().catch(error => { if (active) setMessage(error instanceof Error ? error.message : String(error)) })
    const changed = () => setSyncing(isSyncing())
    window.addEventListener(SYNC_STATE_EVENT, changed)
    return () => { active = false; window.removeEventListener(SYNC_STATE_EVENT, changed) }
  }, [])
  const restore = async (ids: string[]) => {
    let success = 0
    const failures: string[] = []
    for (const id of ids) {
      const entry = entries.find(item => item.id === id)
      if (!entry) continue
      try { setRestored(await restoreCloudTrack(entry)); success++ } catch (error) { failures.push(`${entry.title}：${error instanceof Error ? error.message : String(error)}`) }
    }
    setMessage(`已保存 ${success} 首到本地音乐${failures.length ? `，失败 ${failures.length} 首：${failures.join('；')}` : '，现在可以离线播放'}`)
    setSelected(new Set())
  }
  return <section className='cloud-music' aria-label='云端音乐'>
    <header className='library-section-heading'><div><h2><Cloud size={19} />云端音乐</h2><p>歌单与原音频一起同步。点击即可从云端播放，保存到本机后可离线听。</p></div><Link to='/settings?section=cloud' className='library-text-link'>管理连接</Link></header>
    <div className='library-toolbar'><label className='library-search'><Search size={16} /><input aria-label='搜索云端音乐' type='search' value={query} onChange={event => { setQuery(event.target.value); setLimit(100) }} placeholder='搜索云端歌名、歌手或专辑' /></label><button className='local-library__folder-button' disabled={blocked} onClick={() => void act(async () => { setMessage((await runSync()).message) })}><RefreshCw size={15} />同步歌单与原音频</button><button className='local-library__folder-button' disabled={blocked} onClick={() => void act(async () => { await refreshCloudLibrary() })}>刷新</button></div>
    {message && <p className='local-library__notice' role='status'>{message}</p>}
    {restored && <div className='settings-actions settings-actions--flush'><button onClick={() => player.play(restored)}><Play size={14} />立即播放：{restored.title}</button><button onClick={() => void window.electronAPI?.openPath(restored.filePath.replace(/[/\\][^/\\]+$/, '')).catch(() => setMessage('无法打开保存位置，请检查文件目录'))}>打开保存位置</button></div>}
    <CloudTransferPanel />
    {tracks.length > 0 ? <><div className='library-batch'><label><input type='checkbox' aria-label='选择全部云端歌曲' checked={tracks.length > 0 && tracks.every(track => selected.has(track.cloudId!))} onChange={event => setSelected(event.target.checked ? new Set(tracks.map(track => track.cloudId!)) : new Set())} />已选 {selected.size} 首</label><button disabled={!tracks.length} onClick={() => player.playAll(tracks)}><Play size={14} />播放全部</button><button disabled={blocked || !selected.size} onClick={() => void act(() => restore([...selected]))}><Download size={14} />批量保存到本机</button></div>
      <div className='cloud-music__list'>{tracks.slice(0, limit).map(track => <div className='cloud-music__row' key={track.cloudId}><input type='checkbox' aria-label={`选择 ${track.title}`} checked={selected.has(track.cloudId!)} onChange={event => setSelected(current => { const next = new Set(current); if (event.target.checked) next.add(track.cloudId!); else next.delete(track.cloudId!); return next })} /><button className='cloud-music__play' aria-label={`播放 ${track.title}`} onClick={() => player.playFromList(track, tracks)}><Play size={16} /></button><div><strong>{track.title}</strong><span>{track.artist} · {track.audioFormat} · {(track.cloudSize! / 1024 ** 2).toFixed(1)} MB</span></div><span className='library-source-badge'>{localCloudIds.has(track.cloudId!) ? '本地＋云端' : '仅云端'}</span><button className='local-library__folder-button' disabled={blocked} onClick={() => void act(() => restore([track.cloudId!]))}><Download size={14} />{getDownloadedTracks().some(item => item.cloudId === track.cloudId) ? '重新保存' : '离线保存'}</button></div>)}</div>
      {tracks.length > limit && <button className='local-library__folder-button' onClick={() => setLimit(value => value + 100)}>再显示 {Math.min(100, tracks.length - limit)} 首</button>}</> : <div className='local-library__no-results'><Cloud size={30} /><strong>{query ? '没有找到匹配的云端音乐' : '云端还没有原音频'}</strong><p>在有本地下载的设备上点击“同步歌单与原音频”，再在此设备刷新。</p><Link to='/settings?section=cloud' className='library-text-link'>配置 WebDAV、S3 或同步文件夹</Link></div>}
  </section>
}
