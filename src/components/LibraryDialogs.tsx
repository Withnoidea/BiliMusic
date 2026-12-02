import { useState } from 'react'
import { FolderOpen, ListMusic, Music2 } from 'lucide-react'
import AppDialog from './AppDialog'
import { loadPlaylists, savePlaylists } from '@/utils/storage'
import type { Track } from '@/types'

export function LibraryFoldersDialog({ folders, onClose, onChanged }: { folders: string[]; onClose: () => void; onChanged: () => Promise<void> }) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const act = async (task: () => Promise<unknown>) => { setBusy(true); setError(''); try { await task(); await onChanged() } catch (error) { setError(error instanceof Error ? error.message : String(error)) } finally { setBusy(false) } }
  return <AppDialog title='管理音乐文件夹' description='可以添加多个位置。移除只会停止扫描，原文件会保留。' icon={<FolderOpen size={21} />} onClose={onClose} footer={<><button onClick={onClose}>完成</button><button className='is-primary' disabled={busy} onClick={() => void act(() => window.electronAPI!.localMusic!.addFolder())}>添加文件夹</button></>}><div className='library-folders'>{folders.map(folder => <div key={folder}><span title={folder}>{folder}</span><button disabled={busy} onClick={() => void act(() => window.electronAPI!.localMusic!.replaceFolder(folder))}>重新定位</button><button disabled={busy} onClick={() => void act(() => window.electronAPI!.localMusic!.removeFolder(folder))}>移除</button></div>)}</div>{!folders.length && <p>还没有音乐文件夹。添加后会自动扫描，并监听文件变化。</p>}{error && <p role='alert'>{error}</p>}</AppDialog>
}

export function TrackNameDialog({ track, onClose, onSave }: { track: Track; onClose: () => void; onSave: (title: string, artist: string) => Promise<void> }) {
  const [title, setTitle] = useState(track.title)
  const [artist, setArtist] = useState(track.artist)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const save = async () => { if (!title.trim() || busy) return; setBusy(true); try { await onSave(title.trim(), artist.trim()); onClose() } catch (error) { setError(error instanceof Error ? error.message : String(error)); setBusy(false) } }
  return <AppDialog title='修正歌曲信息' description='仅调整 BiliMusic 显示与云端曲目信息，不改动原文件、文件名或音频标签。' icon={<Music2 size={21} />} onClose={onClose} footer={<><button onClick={onClose}>取消</button><button className='is-primary' disabled={busy || !title.trim()} onClick={() => void save()}>保存显示信息</button></>}><label className='playlist-field'><span>歌名</span><input data-autofocus value={title} maxLength={500} onChange={event => setTitle(event.target.value)} /></label><label className='playlist-field'><span>歌手</span><input value={artist} maxLength={500} onChange={event => setArtist(event.target.value)} /></label><p className='settings-note'>{track.metadataWarning || (track.cloudFilename ? `原文件：${track.cloudFilename}` : '原音频会完整保留。')}</p>{error && <p role='alert'>{error}</p>}</AppDialog>
}

export function BatchPlaylistDialog({ tracks, onClose }: { tracks: Track[]; onClose: () => void }) {
  const [playlists] = useState(loadPlaylists)
  const [id, setId] = useState(playlists[0]?.id || '')
  const save = () => { savePlaylists(loadPlaylists().map(playlist => playlist.id === id ? { ...playlist, tracks: [...new Map([...playlist.tracks, ...tracks].map(track => [track.id, track])).values()], updatedAt: new Date().toISOString() } : playlist)); onClose() }
  return <AppDialog title='批量加入歌单' description={`将所选 ${tracks.length} 首音乐加入歌单，相同曲目会自动去重。`} icon={<ListMusic size={21} />} onClose={onClose} footer={<><button onClick={onClose}>取消</button><button className='is-primary' disabled={!id} onClick={save}>加入歌单</button></>}><label className='playlist-field'><span>目标歌单</span><select data-autofocus value={id} onChange={event => setId(event.target.value)} aria-label='目标歌单'>{playlists.map(playlist => <option key={playlist.id} value={playlist.id}>{playlist.name}</option>)}</select></label>{!playlists.length && <p>请先在“所有歌单”中新建一个歌单。</p>}</AppDialog>
}
