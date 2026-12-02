import { useEffect, useRef, useState } from 'react'
import type { Track } from '@/types'
import { useTrackArtwork } from '@/hooks/useTrackArtwork'

export default function TrackArtwork({ track, lazy = true }: { track: Track | null; lazy?: boolean }) {
  const ref = useRef<HTMLSpanElement>(null)
  const [visible, setVisible] = useState(!lazy)
  const artwork = useTrackArtwork(track, visible)
  useEffect(() => {
    if (visible || !ref.current) return
    const observer = new IntersectionObserver(entries => { if (entries.some(entry => entry.isIntersecting)) { setVisible(true); observer.disconnect() } }, { rootMargin: '120px' })
    observer.observe(ref.current)
    return () => observer.disconnect()
  }, [visible])
  return <span className='track-artwork' ref={ref}>{artwork.url && <img src={artwork.url} alt='' loading={lazy ? 'lazy' : 'eager'} decoding='async' onError={artwork.onError} title={artwork.source ? `专辑封面 · ${artwork.source}` : undefined} data-artwork-source={artwork.source || 'embedded'} />}</span>
}
