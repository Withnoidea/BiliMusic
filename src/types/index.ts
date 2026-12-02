import type { RecommendationOrigin } from './musicCatalog'

export interface Track {
  recommendation?: RecommendationOrigin
  id: string
  title: string
  album?: string
  artist: string
  coverUrl: string
  duration: number
  videoUrl: string
  bvid: string
  // 音乐中心曲目的顶层 avid+cid：当 bvid 稿件不存在（-404）时回退直取音乐流
  aid?: string | number
  cid?: string | number
  playCount: number
  isLiked: boolean
  likedAt?: string // 收藏时间，供云同步按 like/unlike 时间合并
  isLocal?: boolean
  localAudioUrl?: string
  lyricSearchQuery?: string
  audioFormat?: string
  metadataWarning?: string
  fileKey?: string
  downloadId?: string
  localSource?: 'folder' | 'download' | 'both'
  cloudId?: string
  cloudFilename?: string
  cloudSize?: number
  audioQualityLabel?: string
  displayUpdatedAt?: string
}

export interface Playlist {
  id: string
  name: string
  description?: string
  coverUrl: string
  tracks: Track[]
  createdAt: string
  updatedAt: string
}

// 删除墓碑：双向同步时区分「在此端删除」与「此端从未有过」，避免删除项被对端复活
export interface Tombstone {
  id: string
  deletedAt: string
}

export type ThemeMode = 'light' | 'dark' | 'system'
export type RepeatMode = 'none' | 'one' | 'all'
export type SidebarState = 'expanded' | 'collapsed' | 'auto'

export interface AppSettings {
  sidebarState: SidebarState
  playQuality: '标准' | '高品质' | '无损'
  downloadQuality: '标准' | '高品质' | '无损'
  downloadFormat: 'mp3' | 'm4a'
  downloadDir: string
  autoPlay: boolean
  showLyrics: boolean
  localNameSource: 'smart' | 'filename' | 'tags'
  lyricFontSize: number
  lyricAlignment: 'left' | 'center'
  lyricBlur: boolean
  lyricTranslation: boolean
  cloudAutoUpload: boolean
  cloudSyncAudio: boolean
  recommendAfterQueue: boolean
  libraryDensity: 'comfortable' | 'compact'
}

export type NavItem = {
  icon: string
  label: string
  path: string
}

export interface UserInfo {
  isLogin: boolean
  mid: number
  uname: string
  face: string
  vipType: number
  vipStatus: number
}
