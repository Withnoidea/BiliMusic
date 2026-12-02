export type CloudProvider = 'webdav' | 's3' | 'folder'

export interface CloudConfigInput {
  provider: CloudProvider
  endpoint: string
  username: string
  password: string
  bucket: string
  region: string
  accessKeyId: string
  secretAccessKey: string
  folder: string
}

export interface CloudConfigInfo extends Omit<CloudConfigInput, 'password' | 'secretAccessKey'> {
  configured: boolean
  hasSecret: boolean
  configId: string
}

export interface CloudWriteCondition {
  etag?: string
  createOnly?: boolean
  overwrite?: boolean
  configId?: string
}

export interface CloudTextResult {
  ok: boolean
  status: number
  etag: string | null
  content: string | null
  configId?: string
  message?: string
}

export interface CloudUploadItem {
  metadataUpdatedAt?: string
  source: 'download' | 'library'
  id: string
  filename?: string
  directory?: string
  title: string
  artist: string
  album?: string
  duration: number
}

export interface CloudAudioEntry {
  metadataUpdatedAt?: string
  id: string
  key: string
  filename: string
  title: string
  artist: string
  album?: string
  duration: number
  size: number
  uploadedAt: string
  trackIds?: string[]
}

export interface CloudTransferState {
  running: boolean
  completed: number
  total: number
  current: string
  bytes: number
  totalBytes: number
  failed: number
  message: string
  errors?: Array<{ id: string; title: string; message: string; item?: CloudUploadItem }>
  phase?: 'upload' | 'download'
  startedAt?: number
  currentBytes?: number
  currentTotal?: number
}

export interface CloudApi {
  getConfig: () => Promise<CloudConfigInfo>
  configure: (input: CloudConfigInput) => Promise<CloudConfigInfo>
  clear: () => Promise<void>
  selectFolder: () => Promise<string | null>
  test: () => Promise<{ ok: boolean; message: string }>
  get: (key: 'sync.json') => Promise<CloudTextResult>
  put: (key: 'sync.json', content: string, condition: CloudWriteCondition) => Promise<CloudTextResult>
  list: () => Promise<CloudAudioEntry[]>
  audioUrl: (id: string) => Promise<string>
  upload: (items: CloudUploadItem[]) => Promise<CloudTransferState>
  restore: (id: string, directory?: string) => Promise<{ filePath: string; filename: string; size: number }>
  cancel: () => Promise<void>
  getTransfer: () => Promise<CloudTransferState>
  onProgress: (callback: (state: CloudTransferState) => void) => () => void
}
