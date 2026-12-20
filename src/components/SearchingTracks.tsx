import { Loader2 } from 'lucide-react'
import TrackSkeleton from '@/components/TrackSkeleton'

export default function SearchingTracks({ found, rows = 6 }: { found?: number; rows?: number }) {
  return (
    <div className="chart-searching-wrap">
      <div className="chart-searching" role="status" aria-live="polite">
        <span className="chart-searching__icon"><Loader2 size={18} className="spin" /></span>
        <div className="chart-searching__text">
          <strong>正在搜索匹配 B 站歌曲</strong>
          <span>{found ? `已找到 ${found} 首可用歌曲，正在继续搜索…` : '正在筛选公开榜单并核对歌名、歌手与时长…'}</span>
        </div>
        <span className="chart-searching__bar" aria-hidden="true"><i /></span>
      </div>
      <TrackSkeleton rows={rows} />
    </div>
  )
}
