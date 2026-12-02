import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { AlertCircle, ChevronDown, Clock3, FolderOpen, HardDrive, Music2, Play, RefreshCw, Search, X } from 'lucide-react'
import { usePlayer } from '@/contexts/PlayerContext'
import { ActionButton, EmptyLibrary, MusicPageShell, TrackList, TrackListRow } from '@/components/AppleMusicPage'
import { filterLocalTracks, formatLibraryDuration } from '@/utils/localLibrary'
import type { LocalLibrarySort } from '@/utils/localLibrary'
import type { Track } from '@/types'

const PAGE_SIZE = 100

export default function LocalMusic() {
  const player = usePlayer()
  const [folder, setFolder] = useState<string | null>(null)
  const [tracks, setTracks] = useState<Track[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [warnings, setWarnings] = useState<string[]>([])
  const [query, setQuery] = useState('')
  const [format, setFormat] = useState('all')
  const [sort, setSort] = useState<LocalLibrarySort>('title')
  const [visibleLimit, setVisibleLimit] = useState(PAGE_SIZE)
  const requestRef = useRef(0)

  const applyLibrary = useCallback((library: { folder: string | null; tracks: Track[]; scanWarnings: string[] }) => {
    setFolder(library.folder)
    setTracks(library.tracks)
    setWarnings(library.scanWarnings || [])
    setVisibleLimit(PAGE_SIZE)
  }, [])

  const refresh = useCallback(async () => {
    const request = ++requestRef.current
    setLoading(true)
    setError('')
    try {
      const api = window.electronAPI?.localMusic
      if (!api) throw new Error('请在 BiliMusic 桌面版中选择本地音乐文件夹。')
      const library = await api.list()
      if (request === requestRef.current) applyLibrary(library)
    } catch (loadError) {
      if (request === requestRef.current) setError(loadError instanceof Error ? loadError.message : '无法读取曲库，请检查文件夹权限或磁盘连接。')
    } finally {
      if (request === requestRef.current) setLoading(false)
    }
  }, [applyLibrary])

  useEffect(() => {
    void refresh()
    return () => { requestRef.current++ }
  }, [refresh])

  const chooseFolder = async () => {
    const api = window.electronAPI?.localMusic
    if (!api) { setError('请在 BiliMusic 桌面版中选择本地音乐文件夹。'); return }
    const request = ++requestRef.current
    setLoading(true)
    setError('')
    try {
      const library = await api.selectFolder(folder || undefined)
      if (library && request === requestRef.current) {
        applyLibrary(library)
        setQuery('')
        setFormat('all')
      }
    } catch (loadError) {
      if (request === requestRef.current) setError(loadError instanceof Error ? loadError.message : '无法打开文件夹，请重新选择。')
    } finally {
      if (request === requestRef.current) setLoading(false)
    }
  }

  const filtered = useMemo(() => filterLocalTracks(tracks, query, format, sort), [tracks, query, format, sort])
  const formats = useMemo(() => [...new Set(tracks.map(track => track.audioFormat).filter((value): value is string => Boolean(value)))].sort(), [tracks])
  const totalDuration = useMemo(() => tracks.reduce((total, track) => total + (Number.isFinite(track.duration) && track.duration > 0 ? track.duration : 0), 0), [tracks])
  const currentLocalTrack = player.currentTrack?.isLocal ? player.currentTrack : null
  const clearFilters = () => { setQuery(''); setFormat('all'); setVisibleLimit(PAGE_SIZE) }

  return <MusicPageShell>
    <section className='local-library' aria-label='本地音乐曲库' aria-busy={loading}>
      <header className='local-library__hero'>
        <div className='local-library__identity'>
          <div className='local-library__record' aria-hidden='true'>
            {currentLocalTrack?.coverUrl ? <img src={currentLocalTrack.coverUrl} alt='' /> : <Music2 size={29} strokeWidth={1.4} />}
          </div>
          <div>
            <p className='local-library__eyebrow'><HardDrive size={12} /> 文件夹曲库</p>
            <h1>本地音乐</h1>
            <p className='local-library__description'>直接播放你的音频文件，支持本地与在线歌词。</p>
            <div className='local-library__stats' aria-live='polite'>
              <span><strong>{tracks.length}</strong> 首歌曲</span>
              <span><Clock3 size={13} />{totalDuration > 0 ? formatLibraryDuration(totalDuration) : loading ? '正在读取音频信息' : '等待你的音乐'}</span>
            </div>
          </div>
        </div>
        {tracks.length > 0
          ? <ActionButton disabled={loading || !filtered.length} onClick={() => player.playAll(filtered)}><Play size={15} fill='currentColor' />播放全部{filtered.length !== tracks.length ? ` (${filtered.length})` : ''}</ActionButton>
          : <ActionButton disabled={loading} onClick={() => void chooseFolder()}><FolderOpen size={16} />选择音乐文件夹</ActionButton>}
      </header>

      {folder && <div className='local-library__folder'>
        <FolderOpen size={17} />
        <span title={folder}>{folder}</span>
        <button type='button' disabled={loading} onClick={() => void chooseFolder()}>更换文件夹</button>
        <button type='button' className='local-library__refresh' aria-label='刷新本地曲库' title='重新扫描文件夹并读取音频信息' disabled={loading} onClick={() => void refresh()}><RefreshCw size={15} className={loading ? 'spin' : ''} /></button>
      </div>}

      {error && <div role='alert' className='local-library__notice local-library__notice--error'><AlertCircle size={17} /><span>{error}</span><button type='button' disabled={loading} onClick={() => void refresh()}>重试</button></div>}
      {warnings.map(warning => <div key={warning} role='status' className='local-library__notice'><AlertCircle size={16} /><span>{warning}</span></div>)}

      {tracks.length > 0 && <div className='local-library__tools'>
        <div className='local-library__search'>
          <Search size={16} aria-hidden='true' />
          <input aria-label='搜索本地音乐' placeholder='搜索曲名、歌手或专辑' value={query} onChange={event => { setQuery(event.target.value); setVisibleLimit(PAGE_SIZE) }} onKeyDown={event => { if (event.key === 'Escape') { setQuery(''); setVisibleLimit(PAGE_SIZE) } }} />
          {query && <button type='button' aria-label='清除本地音乐搜索' onClick={() => { setQuery(''); setVisibleLimit(PAGE_SIZE) }}><X size={15} /></button>}
        </div>
        <label className='local-library__sort'>
          <span className='sr-only'>本地音乐排序</span>
          <select aria-label='本地音乐排序' value={sort} onChange={event => { setSort(event.target.value as LocalLibrarySort); setVisibleLimit(PAGE_SIZE) }}>
            <option value='title'>按曲名排序</option><option value='artist'>按歌手排序</option><option value='album'>按专辑排序</option><option value='duration'>时长从长到短</option>
          </select>
          <ChevronDown size={14} aria-hidden='true' />
        </label>
      </div>}

      {formats.length > 1 && <div className='local-library__filters' role='group' aria-label='按音频格式筛选'>
        {['all', ...formats].map(value => <button key={value} type='button' aria-pressed={format === value} onClick={() => { setFormat(value); setVisibleLimit(PAGE_SIZE) }}>{value === 'all' ? '全部格式' : value}</button>)}
      </div>}

      {loading && tracks.length === 0 ? <div className='local-library__loading' role='status'><RefreshCw size={20} className='spin' /><strong>正在读取你的音乐</strong><span>解析曲名、歌手、专辑与真实时长…</span></div>
        : tracks.length === 0 ? <EmptyLibrary icon={<Music2 size={36} />} title={folder ? '这个文件夹里还没有音乐' : '让你的收藏，在这里相遇'} subtitle='支持 MP3、M4A、FLAC、WAV、AAC、OGG 和 OPUS；同名 LRC 无需联网即可显示。' />
          : filtered.length === 0 ? <div className='local-library__no-results'><Search size={28} /><strong>没有找到匹配的音乐</strong><p>试试其他歌名、歌手或专辑，或清除格式筛选。</p><button type='button' onClick={clearFilters}>清除筛选</button></div>
            : <>
              <div className='local-library__columns' aria-hidden='true'><span>曲目 · {filtered.length}</span><span><Clock3 size={12} /> 时长</span><span>格式</span></div>
              <TrackList>{filtered.slice(0, visibleLimit).map((track, index) => <TrackListRow key={track.id} index={index + 1} track={track} isCurrent={player.currentTrack?.id === track.id} isPlaying={player.isPlaying} onPlay={() => player.playFromList(track, filtered)} extra={<span className='local-library__format' title={`音频格式：${track.audioFormat || '音频'}`}>{track.audioFormat || '音频'}</span>} />)}</TrackList>
              <footer className='local-library__footer'><span>{filtered.length !== tracks.length ? `找到 ${filtered.length} 首 / 共 ${tracks.length} 首` : `共 ${tracks.length} 首歌曲`}{filtered.length > visibleLimit ? ` · 已显示 ${visibleLimit} 首` : ''}</span>{filtered.length > visibleLimit && <button type='button' onClick={() => setVisibleLimit(value => value + PAGE_SIZE)}>再显示 {Math.min(PAGE_SIZE, filtered.length - visibleLimit)} 首</button>}</footer>
            </>}
    </section>
  </MusicPageShell>
}
