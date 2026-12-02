import type { Track } from '@/types'
import type { CloudAudioEntry } from '@/types/cloud'

export function cloudEntryFor(track: Pick<Track, 'id' | 'cloudId'>, entries: CloudAudioEntry[]) {
  return entries.filter(entry => entry.trackIds?.includes(track.id)).sort((a, b) => b.uploadedAt.localeCompare(a.uploadedAt))[0]
    || entries.find(entry => entry.id === track.cloudId)
}

export function cloudTrack(entry: CloudAudioEntry): Track {
  return { id: 'cloud-' + entry.id, title: entry.title, artist: entry.artist, album: entry.album, displayUpdatedAt: entry.metadataUpdatedAt,
    duration: entry.duration, coverUrl: '', videoUrl: '', bvid: '', playCount: 0, isLiked: false, isLocal: true,
    cloudId: entry.id, cloudFilename: entry.filename, cloudSize: entry.size, audioFormat: entry.key.split('.').pop()?.toUpperCase() }
}

/** Device paths and protocol tokens are never portable to another computer. */
export function portableTrack(track: Track, entries: CloudAudioEntry[]): Track {
  const result = { ...track } as Track & Record<string, unknown>
  for (const key of ['localAudioUrl', 'fileKey', 'downloadId', 'localSource', 'filePath', 'localFilename', 'fileSize', 'downloadedAt']) delete result[key]
  if (/^(?:bilimusic-|file:)/.test(result.coverUrl || '')) result.coverUrl = ''
  const entry = cloudEntryFor(track, entries)
  return entry ? { ...result, cloudId: entry.id, cloudFilename: entry.filename, cloudSize: entry.size } : result
}

export function hydrateTrack(track: Track, local: Track[]): Track {
  const saved = local.find(item => item.id === track.id || (track.cloudId && item.cloudId === track.cloudId))
  return saved ? { ...track, localAudioUrl: saved.localAudioUrl, fileKey: saved.fileKey, downloadId: saved.downloadId, localSource: saved.localSource, cloudId: track.cloudId || saved.cloudId, coverUrl: track.coverUrl || saved.coverUrl } : track
}
