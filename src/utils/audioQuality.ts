export type AudioQuality = '标准' | '高品质' | '无损'
export interface AudioStream { id?: number; bandwidth: number; baseUrl: string; mimeType?: string; codecs?: string }

export function selectAudioStream<T extends AudioStream>(streams: T[], quality: AudioQuality = '高品质'): T {
  if (!streams.length) throw new Error('音源未提供可播放的音频')
  const lossless = streams.filter(stream => stream.id === 30251 || /flac|alac/i.test((stream.mimeType || '') + (stream.codecs || '')))
  const ordinary = streams.filter(stream => !lossless.includes(stream))
  const pool = quality === '无损' && lossless.length ? lossless : ordinary.length ? ordinary : streams
  return [...pool].sort((a, b) => quality === '标准' ? a.bandwidth - b.bandwidth : b.bandwidth - a.bandwidth)[0]
}

export function audioQualityLabel(stream: AudioStream, requested: AudioQuality) {
  const lossless = stream.id === 30251 || /flac|alac/i.test((stream.mimeType || '') + (stream.codecs || ''))
  const codec = stream.codecs || ''
  const format = /alac/i.test(codec) ? 'ALAC' : lossless ? 'FLAC' : /mp4a/i.test(codec) ? 'AAC' : /ec-3|eac3/i.test(codec) ? 'E-AC-3' : codec ? codec.toUpperCase() : stream.mimeType?.split('/')[1]?.toUpperCase() || '音频'
  return `${format} · ${Math.round(stream.bandwidth / 1000)} kbps${requested === '无损' && !lossless ? '（音源未提供无损）' : ''}`
}

export function availableAudioStreams<T extends AudioStream>(dash?: { audio?: T[]; flac?: { audio?: T | null } | null; dolby?: { audio?: T[] | null } | null }): T[] {
  return [...(dash?.audio || []), ...(dash?.flac?.audio ? [dash.flac.audio] : []), ...(dash?.dolby?.audio || [])]
}
