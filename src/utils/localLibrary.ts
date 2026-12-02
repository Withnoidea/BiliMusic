import type { Track } from '@/types'

export type LocalLibrarySort = 'title' | 'artist' | 'album' | 'duration'

const collator = new Intl.Collator('zh-CN', { numeric: true, sensitivity: 'base' })

export function filterLocalTracks(tracks: Track[], query: string, format: string, sort: LocalLibrarySort): Track[] {
  const keywords = query.normalize('NFKC').toLocaleLowerCase().trim().split(/\s+/).filter(Boolean)
  return tracks.filter(track => {
    if (format !== 'all' && track.audioFormat !== format) return false
    const searchable = [track.title, track.artist, track.album, track.lyricSearchQuery].filter(Boolean).join(' ').normalize('NFKC').toLocaleLowerCase()
    return keywords.every(keyword => searchable.includes(keyword))
  }).sort((left, right) => {
    const tie = collator.compare(left.title, right.title) || collator.compare(left.id, right.id)
    if (sort === 'duration') return (right.duration || 0) - (left.duration || 0) || tie
    if (sort === 'artist') return collator.compare(left.artist, right.artist) || tie
    if (sort === 'album') return collator.compare(left.album || '\uffff', right.album || '\uffff') || tie
    return tie
  })
}

export function formatLibraryDuration(seconds: number): string {
  const total = Math.max(0, Math.floor(seconds))
  if (total < 60) return `${total} 秒`
  const minutes = Math.floor(total / 60)
  if (minutes < 60) return `${minutes} 分钟`
  const remaining = minutes % 60
  return `${Math.floor(minutes / 60)} 小时${remaining ? ` ${remaining} 分钟` : ''}`
}
