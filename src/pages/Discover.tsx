import { useEffect, useState, useCallback, useRef } from 'react'
import { Disc3, Play, RefreshCw, TrendingUp } from 'lucide-react'
import { usePlayer } from '@/contexts/PlayerContext'
import { getMusicFeed, type VideoInfo } from '@/services/api'
import { markMusicFeedSeen, nextFeedSeed, seenTrackIds } from '@/services/recommendationSession'
import type { Track } from '@/types'
import SelectMenu from '@/components/SelectMenu'
import SearchingTracks from '@/components/SearchingTracks'
import {
  ActionButton,
  EmptyLibrary,
  FeaturedGrid,
  FeaturedTrackCard,
  MusicHero,
  MusicPageShell,
  MusicSection,
  TrackList,
  TrackListRow,
} from '@/components/AppleMusicPage'

function videoToTrack(video: VideoInfo): Track {
  return {
    id: video.bvid,
    title: video.title,
    artist: video.ownerName,
    coverUrl: video.pic,
    duration: video.duration,
    videoUrl: `https://www.bilibili.com/video/${video.bvid}`,
    bvid: video.bvid,
    aid: video.aid,
    cid: video.cid,
    album: video.album,
    recommendation: video.recommendation,
    playCount: video.stat?.view || 0,
    isLiked: false,
  }
}

export default function Discover() {
  const [tracks, setTracks] = useState<VideoInfo[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const player = usePlayer()
  const [batch, setBatch] = useState(0)
  const [chartId, setChartId] = useState('')
  const [matched, setMatched] = useState(0)
  const requestId = useRef(0)
  const controller = useRef<AbortController | null>(null)
  const sourceLabel = '公开音乐榜单'

  useEffect(() => {
    void loadMusicRanking()
    return () => { ++requestId.current; controller.current?.abort() }
  }, [batch, chartId])

  async function loadMusicRanking() {
    const request = ++requestId.current
    controller.current?.abort()
    controller.current = new AbortController()
    setLoading(true)
    setMatched(0)
    setError(null)
    try {
      const data = await getMusicFeed({
        mode: 'discover', chartId, signal: controller.current.signal, seed: nextFeedSeed(), seenTrackIds, limit: 18,
        onProgress: count => { if (request === requestId.current) setMatched(count) },
      })
      if (request === requestId.current) { markMusicFeedSeen(data); setTracks(data) }
    } catch (e: unknown) {
      if (request === requestId.current) setError(e instanceof Error ? e.message : '加载失败')
    } finally {
      if (request === requestId.current) setLoading(false)
    }
  }

  const handlePlayAll = useCallback(() => {
    const playlist = tracks.map(videoToTrack)
    if (playlist.length > 0) player.playAll(playlist)
  }, [tracks, player])

  const handlePlayOne = useCallback((video: VideoInfo) => {
    player.playFromList(videoToTrack(video), tracks.map(videoToTrack))
  }, [player, tracks])

  const featured = tracks.slice(0, 3)
  const list = tracks.slice(3)
  const heroImage = featured[0]?.pic

  return (
    <MusicPageShell>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12 }}>
        <div className='chart-selector'>
          <span>榜单</span>
          <SelectMenu
            ariaLabel='发现榜单'
            value={chartId}
            onChange={setChartId}
            options={[
              { value: '', label: '全部榜单' },
              { value: 'netease-hot', label: '网易云热歌榜' },
              { value: 'netease-new', label: '网易云新歌榜' },
              { value: 'qq-hot', label: 'QQ音乐热歌榜' },
            ]}
          />
        </div>
        <ActionButton tone="subtle" disabled={loading} onClick={() => setBatch(value => value + 1)}>
          <RefreshCw size={16} className={loading ? 'spin' : ''} /> {loading ? '搜索中' : '换一换 / 刷新'}
        </ActionButton>
      </div>
      <MusicHero
        compact
        eyebrow={sourceLabel}
        title="榜单发现"
        subtitle="从网易云、QQ音乐公开榜单选歌，匹配 B站单曲。核对歌名、歌手、版本与时长，只展示可确认的结果。"
        image={heroImage}
        tone="pink"
        action={(
          <ActionButton onClick={handlePlayAll} disabled={loading || tracks.length === 0}>
            <Play size={17} fill="currentColor" />
            播放全部
          </ActionButton>
        )}
      />

      {loading ? (
        <SearchingTracks found={matched} />
      ) : error ? (
        <EmptyLibrary
          icon={<RefreshCw size={38} />}
          title="加载失败"
          subtitle={error}
        />
      ) : (
        <>
          <MusicSection title="榜单精选" icon={<TrendingUp size={22} />}>
            <FeaturedGrid>
              {featured.map((video, index) => {
                const track = videoToTrack(video)
                return (
                  <FeaturedTrackCard
                    key={video.bvid}
                    track={track}
                    index={index + 1}
                    isCurrent={player.currentTrack?.id === video.bvid}
                    onPlay={() => handlePlayOne(video)}
                  />
                )
              })}
            </FeaturedGrid>
          </MusicSection>

          <MusicSection title={sourceLabel} icon={<Disc3 size={22} />}>
            <TrackList>
              {list.map((video, index) => {
                const track = videoToTrack(video)
                return (
                  <TrackListRow
                    key={video.bvid}
                    track={track}
                    index={featured.length + index + 1}
                    isCurrent={player.currentTrack?.id === video.bvid}
                    isPlaying={player.isPlaying}
                    onPlay={() => handlePlayOne(video)}
                  />
                )
              })}
            </TrackList>
          </MusicSection>
        </>
      )}
    </MusicPageShell>
  )
}
