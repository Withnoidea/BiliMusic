export interface CatalogSong {
  id: string
  title: string
  artist: string
  album: string
  duration: number
  coverUrl: string
}

export interface ChartSong extends CatalogSong {
  chartId: string
  chartName: string
  chartUrl: string
  rank: number
  updatedAt: number
}

export interface ChartSnapshot {
  songs: ChartSong[]
  fetchedAt: number
  stale: boolean
  unavailable: string[]
}

export interface RecommendationOrigin {
  stale?: boolean
  chartName: string
  chartUrl: string
  rank: number
  updatedAt: number
  videoTitle: string
  uploader: string
}

export interface ArtworkRequest {
  title: string
  artist: string
  album?: string
  duration: number
}

export interface ArtworkResult {
  dataUrl: string
  source: 'qq' | 'netease'
  title: string
  artist: string
  album: string
}
