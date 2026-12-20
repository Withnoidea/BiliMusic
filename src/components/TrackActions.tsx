import { downloadSingleTrack, friendlyDownloadError } from '@/services/downloadManager'
import { Download, ExternalLink } from 'lucide-react'
import { usePlayer } from '@/contexts/PlayerContext'
import AddToPlaylistButton from '@/components/AddToPlaylistButton'
import Tooltip from '@/components/Tooltip'
import type { Track } from '@/types'

/**
 * 歌曲行内操作：下载音轨 / 添加至歌单 / 跳转 B 站原视频
 *
 * 点击歌曲本身 = 立即播放；这些按钮才执行附加操作。
 * 外层 stopPropagation，避免触发所在行/卡片的点击播放。
 */
export default function TrackActions({ track, size = 16 }: { track: Track; size?: number }) {
  const player = usePlayer()
  const videoUrl = track.videoUrl || (track.bvid ? `https://www.bilibili.com/video/${track.bvid}` : '')

  return (
    <div
      className="track-actions"
      style={{ display: 'flex', alignItems: 'center', gap: 2, flexShrink: 0 }}
      onClick={(e) => e.stopPropagation()}
    >
      <ActionButton
        title="下载音轨"
        onClick={() => {
          player.showToast('已加入下载队列，可在本地音乐的“下载任务”中查看进度')
          void downloadSingleTrack(track).catch(error => player.showToast(friendlyDownloadError(error)))
        }}
        icon={<Download size={size} />}
      />
      <AddToPlaylistButton track={track} size={size} />
      {videoUrl && (
        <ActionButton
          title="在原视频中查看"
          onClick={() => {
            if (window.electronAPI?.openExternal) void window.electronAPI.openExternal(videoUrl)
            else window.open(videoUrl, '_blank', 'noopener,noreferrer')
          }}
          icon={<ExternalLink size={size} />}
        />
      )}
    </div>
  )
}

function ActionButton({ title, onClick, icon }: {
  title: string
  onClick: () => void
  icon: React.ReactNode
}) {
  return (
    <Tooltip label={title}>
      <button
        type="button"
        onClick={onClick}
        aria-label={title}
        className="track-action-button"
      >
        {icon}
      </button>
    </Tooltip>
  )
}
