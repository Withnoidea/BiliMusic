import type { Track } from '@/types'
import { loadFavoriteTracks, loadPlaylists, saveFavoriteTracks, savePlaylists } from './storage'

export function reconcileLocalMetadata(tracks: Track[]) {
  const byId = new Map(tracks.map(track => [track.id, track]))
  const refresh = (track: Track) => {
    const latest = track.isLocal ? byId.get(track.id) : undefined
    return latest ? { ...track, ...latest, isLiked: track.isLiked, likedAt: track.likedAt } : track
  }
  const favorites = loadFavoriteTracks()
  const nextFavorites = favorites.map(refresh)
  if (JSON.stringify(favorites) !== JSON.stringify(nextFavorites)) saveFavoriteTracks(nextFavorites)
  const playlists = loadPlaylists()
  const nextPlaylists = playlists.map(playlist => ({ ...playlist, tracks: playlist.tracks.map(refresh) }))
  if (JSON.stringify(playlists) !== JSON.stringify(nextPlaylists)) savePlaylists(nextPlaylists)
  return refresh
}
