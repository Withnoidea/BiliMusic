import { ListPlus } from 'lucide-react'
import { useAddToPlaylist } from '@/contexts/AddToPlaylistContext'
import Tooltip from '@/components/Tooltip'
import type { Track } from '@/types'

export default function AddToPlaylistButton({ track, size = 16 }: { track: Track; size?: number }) {
  const { openAddToPlaylist } = useAddToPlaylist()

  return (
    <Tooltip label="添加至歌单">
      <button
        type="button"
        className="track-action-button"
        aria-label="添加至歌单"
        onClick={(e) => {
          e.stopPropagation()
          openAddToPlaylist(track)
        }}
      >
        <ListPlus size={size} />
      </button>
    </Tooltip>
  )
}
