export type AudioQuality = '标准' | '高品质' | '无损'
export interface AudioStream { id?: number; bandwidth: number; baseUrl: string; mimeType?: string; codecs?: string }

function isLossless(stream: AudioStream) {
  return stream.id === 30251 || /flac|alac/i.test((stream.mimeType || '') + (stream.codecs || ''))
}

// Standard stays at the lowest bitrate. Other settings can step down after each
// representation exhausts its mirrors. At equal bitrates prefer AAC for Chromium.
export function orderedAudioStreams<T extends AudioStream>(streams: T[], quality: AudioQuality): T[] {
  const ordinary = streams.filter(stream => !isLossless(stream))
  const ranked = quality === '无损' || !ordinary.length ? [...streams] : ordinary
  const isAac = (stream: AudioStream) => /mp4a|aac/i.test(stream.codecs || '')
  ranked.sort((a, b) => Number(isLossless(b)) - Number(isLossless(a))
    || (quality === '标准' ? a.bandwidth - b.bandwidth : b.bandwidth - a.bandwidth)
    || Number(isAac(b)) - Number(isAac(a)))
  return quality === '标准' ? ranked.slice(0, 1) : ranked
}

export function selectAudioStream<T extends AudioStream>(streams: T[], quality: AudioQuality = '高品质'): T {
  const [selected] = orderedAudioStreams(streams, quality)
  if (!selected) throw new Error('音源未提供可播放的音频')
  return selected
}

export function audioQualityLabel(stream: AudioStream, requested: AudioQuality) {
  const lossless = isLossless(stream)
  const codec = stream.codecs || ''
  const format = /alac/i.test(codec) ? 'ALAC' : lossless ? 'FLAC' : /mp4a/i.test(codec) ? 'AAC' : /ec-3|eac3/i.test(codec) ? 'E-AC-3' : codec ? codec.toUpperCase() : stream.mimeType?.split('/')[1]?.toUpperCase() || '音频'
  return `${format} · ${Math.round(stream.bandwidth / 1000)} kbps${requested === '无损' && !lossless ? '（音源未提供无损）' : ''}`
}

export function availableAudioStreams<T extends AudioStream>(dash?: { audio?: T[]; flac?: { audio?: T | null } | null; dolby?: { audio?: T[] | null } | null }): T[] {
  return [...(dash?.audio || []), ...(dash?.flac?.audio ? [dash.flac.audio] : []), ...(dash?.dolby?.audio || [])]
}
