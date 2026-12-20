import { useEffect, useState, useCallback, useRef } from 'react'
import { Flame, Play, RefreshCw, Sparkles } from 'lucide-react'
import { usePlayer } from '@/contexts/PlayerContext'
import { getMusicFeed, type VideoInfo } from '@/services/api'
import { markMusicFeedSeen, nextFeedSeed, seenTrackIds } from '@/services/recommendationSession'
import { loadRecentTracks } from '@/utils/storage'
import type { Track } from '@/types'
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

function songToTrack(s: VideoInfo): Track {
  return {
    id: s.bvid,
    title: s.title,
    artist: s.ownerName,
    album: s.album,
    recommendation: s.recommendation,
    coverUrl: s.pic,
    duration: s.duration,
    videoUrl: `https://www.bilibili.com/video/${s.bvid}`,
    bvid: s.bvid,
    aid: s.aid,
    cid: s.cid,
    playCount: s.stat.view,
    isLiked: false,
  }
}

export default function Recommend() {
  const [recommendedSongs, setRecommendedSongs] = useState<VideoInfo[]>([])
  const [featuredSongs, setFeaturedSongs] = useState<VideoInfo[]>([])
  const [loading, setLoading] = useState(true)
  const [matched, setMatched] = useState(0)
  const [error, setError] = useState<string | null>(null)
  const player = usePlayer()

  const [batch, setBatch] = useState(0)
  const requestId = useRef(0)
  useEffect(() => {
    const request = ++requestId.current
    const controller = new AbortController()
    setLoading(true)
    setMatched(0)
    setError(null)
    void getMusicFeed({
      mode: 'recommend', signal: controller.signal, seed: nextFeedSeed(), seenTrackIds, recentTracks: loadRecentTracks(), limit: 18,
      onProgress: count => { if (request === requestId.current) setMatched(count) },
    })
      .then(data => {
        if (request !== requestId.current) return
        // Only the committed, visible batch counts as seen (not stale requests).
        markMusicFeedSeen(data)
        setFeaturedSongs(data.slice(0, 3))
        setRecommendedSongs(data.slice(3))
      })
      .catch((reason: unknown) => {
        if (request === requestId.current) setError(reason instanceof Error ? reason.message : '推荐加载失败，请重试')
      })
      .finally(() => { if (request === requestId.current) setLoading(false) })
    return () => { ++requestId.current; controller.abort() }
  }, [batch])

  const handlePlay = useCallback((song: VideoInfo, list: VideoInfo[]) => {
    player.playFromList(songToTrack(song), list.map(songToTrack))
  }, [player])

  const handlePlayAll = useCallback((songs: VideoInfo[]) => {
    if (songs.length === 0) return
    player.playAll(songs.map(songToTrack))
  }, [player])

  const heroSong = featuredSongs[0] || recommendedSongs[0]
  const featured = featuredSongs.slice(0, 3)
  const recommendations = recommendedSongs.slice(0, 18)

  return (
    <MusicPageShell>
      <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12 }}>
        <span className="text-caption">榜单选曲 · 优先你最近听过的歌手</span>
        <ActionButton tone="subtle" disabled={loading} onClick={() => setBatch(value => value + 1)}>
          <RefreshCw size={16} className={loading ? 'spin' : ''} /> {loading ? '搜索中' : '换一换 / 刷新'}
        </ActionButton>
      </div>
      <MusicHero
        compact
        eyebrow="For You"
        title="推荐"
        subtitle="在公开热歌、新歌榜中寻找你可能喜欢的歌曲。只收录歌名、歌手、版本与时长匹配的 B站单曲。"
        image={heroSong?.pic}
        tone="red"
        action={(
          <ActionButton onClick={() => handlePlayAll([...featuredSongs, ...recommendedSongs])} disabled={loading || (!recommendedSongs.length && !featuredSongs.length)}>
            <Play size={17} fill="currentColor" />
            播放推荐
          </ActionButton>
        )}
      />

      {loading ? (
        <SearchingTracks found={matched} />
      ) : error ? (
        <EmptyLibrary icon={<RefreshCw size={38} />} title="加载失败" subtitle={error} />
      ) : (
        <>
          <MusicSection title="为你精选" icon={<Sparkles size={22} />}>
            <FeaturedGrid>
              {featured.map((song, index) => {
                const track = songToTrack(song)
                return (
                  <FeaturedTrackCard
                    key={song.bvid}
                    track={{ ...track, playCount: 0 }}
                    index={index + 1}
                    isCurrent={player.currentTrack?.id === song.bvid}
                    onPlay={() => handlePlay(song, featuredSongs)}
                  />
                )
              })}
            </FeaturedGrid>
          </MusicSection>

          <MusicSection title="猜你喜欢" icon={<Flame size={22} />}>
            <TrackList>
              {recommendations.map((song, index) => {
                const track = songToTrack(song)
                return (
                  <TrackListRow
                    key={song.bvid}
                    track={track}
                    index={index + 1}
                    isCurrent={player.currentTrack?.id === song.bvid}
                    isPlaying={player.isPlaying}
                    onPlay={() => handlePlay(song, recommendedSongs)}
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
