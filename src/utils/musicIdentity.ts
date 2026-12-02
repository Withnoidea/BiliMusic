export interface SongIdentity { title: string; artist: string; duration: number }

export function musicText(value: string): string {
  return String(value || '').replace(/<[^>]*>/g, '').replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#39;/g, "'")
    .normalize('NFKC').toLocaleLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '')
    .replace(/[^\p{L}\p{N}]+/gu, ' ').trim().replace(/\s+/g, ' ')
}

export function songTitle(value: string): string {
  return musicText(value.replace(/\([^)]*(?:feat\.?|ft\.?)\s[^)]*\)/gi, '').replace(/\b(?:official|music video|lyrics?|audio|hd|4k|8k|mv)\b/gi, '').replace(/官方|动态歌词|歌词版|高音质|无损|完整版|纯享版/g, ''))
}

function containsIdentity(text: string, identity: string): boolean {
  if (!identity) return false
  if (/[\u3400-\u9fff\u3040-\u30ff\uac00-\ud7af]/.test(identity)) return identity.replace(/\s/g, '').length >= 2 && text.replace(/\s/g, '').includes(identity.replace(/\s/g, ''))
  return (' ' + text + ' ').includes(' ' + identity + ' ')
}

export function sameArtist(expected: string, actual: string): boolean {
  const artists = expected.split(/\s*(?:\/|、|&|,|，|\bfeat\.?\s|\bft\.?\s)\s*/i).map(musicText).filter(value => value.length >= 2)
  const text = musicText(actual)
  return artists.some(artist => containsIdentity(text, artist))
}

const VERSION_GROUPS = [/\blive\b|现场|演唱会/i, /\bcover\b|翻唱|翻自|弹唱/i, /\bremix\b|混音|加速|降速|变速|升调|降调|slowed|sped up/i, /伴奏|纯享伴奏|instrumental|karaoke/i, /钢琴版|吉他版|piano version|guitar version/i]
const NON_SONG = /教程|教学|解说|歌曲解析|音乐分析|乐评|反应|reaction|盘点|排行榜|首歌|合集|完整专辑|歌单|小时|循环|串烧|连播|连环|片段|预告|trailer|mashup|medley|full album|舞蹈教学|开箱|评测/i

/** Strict admission for chart recommendations; popularity can never rescue a wrong song. */
export function scoreSongVideo(song: SongIdentity, video: { title: string; artist: string; duration: number }): number | null {
  if (!song.title || !song.artist || NON_SONG.test(video.title)) return null
  if (!containsIdentity(musicText(video.title), songTitle(song.title))) return null
  if (!sameArtist(song.artist, video.title + ' ' + video.artist)) return null
  if (VERSION_GROUPS.some(pattern => pattern.test(song.title) !== pattern.test(video.title))) return null
  if (!Number.isFinite(video.duration) || video.duration < 30 || video.duration > 900 || !song.duration) return null
  const difference = Math.abs(song.duration - video.duration)
  const tolerance = Math.max(8, Math.min(22, song.duration * .08))
  if (difference > tolerance) return null
  return 90 - difference / tolerance * 10 + (/官方|\bofficial\b|\bMV\b/i.test(video.title) ? 5 : 0)
}

/** Album artwork needs an exact song title and an artist, even when duration is absent. */
export function scoreArtworkSong(song: SongIdentity, candidate: SongIdentity): number | null {
  if (!songTitle(song.title) || songTitle(song.title) !== songTitle(candidate.title) || !sameArtist(song.artist, candidate.artist)) return null
  if (VERSION_GROUPS.some(pattern => pattern.test(song.title) !== pattern.test(candidate.title))) return null
  const difference = song.duration && candidate.duration ? Math.abs(song.duration - candidate.duration) : 0
  if (difference > Math.max(8, Math.min(18, song.duration * .06))) return null
  return 100 - difference
}
