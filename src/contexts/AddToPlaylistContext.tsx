import { Check, Music } from 'lucide-react'
import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from 'react'
import AppDialog from '@/components/AppDialog'
import { addTrackToPlaylist, loadPlaylists, PLAYLISTS_CHANGED_EVENT } from '@/utils/storage'
import type { Playlist, Track } from '@/types'

interface AddToPlaylistContextValue { openAddToPlaylist: (track: Track) => void }
const AddToPlaylistContext = createContext<AddToPlaylistContextValue | null>(null)

export function AddToPlaylistProvider({ children }: { children: ReactNode }) {
  const [track, setTrack] = useState<Track | null>(null)
  const [playlists, setPlaylists] = useState<Playlist[]>(() => loadPlaylists())
  const [addedId, setAddedId] = useState<string | null>(null)
  const timer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  useEffect(() => {
    const sync = () => setPlaylists(loadPlaylists())
    window.addEventListener(PLAYLISTS_CHANGED_EVENT, sync)
    window.addEventListener('storage', sync)
    return () => { clearTimeout(timer.current); window.removeEventListener(PLAYLISTS_CHANGED_EVENT, sync); window.removeEventListener('storage', sync) }
  }, [])
  const close = useCallback(() => { clearTimeout(timer.current); setTrack(null); setAddedId(null) }, [])
  const openAddToPlaylist = useCallback((next: Track) => {
    clearTimeout(timer.current); setPlaylists(loadPlaylists()); setAddedId(null); setTrack(next)
  }, [])
  const choose = useCallback((playlist: Playlist) => {
    if (!track) return
    addTrackToPlaylist(playlist.id, track)
    setAddedId(playlist.id)
    clearTimeout(timer.current)
    timer.current = setTimeout(close, 520)
  }, [close, track])
  return <AddToPlaylistContext.Provider value={{ openAddToPlaylist }}>{children}{track && <AppDialog title='添加至歌单' description='为这首歌选择一个收藏位置。' icon={<Music size={21} />} onClose={close}>
    <div className='add-playlist-track'><div>{track.coverUrl ? <img src={track.coverUrl} alt='' /> : <Music size={20} />}</div><span><strong>{track.title}</strong><small>{track.artist}</small></span></div>
    <div className='add-playlist-list'>{playlists.length === 0 ? <div className='add-playlist-empty'>还没有歌单，请先在侧边栏新建歌单。</div> : playlists.map(playlist => {
      const added = playlist.tracks.some(item => item.id === track.id) || addedId === playlist.id
      return <button key={playlist.id} type='button' onClick={() => choose(playlist)}><span><strong>{playlist.name}</strong><small>{playlist.tracks.length} 首歌曲</small></span>{added && <Check size={16} />}</button>
    })}</div>
  </AppDialog>}</AddToPlaylistContext.Provider>
}

export function useAddToPlaylist() {
  const context = useContext(AddToPlaylistContext)
  if (!context) throw new Error('useAddToPlaylist must be used within AddToPlaylistProvider')
  return context
}
