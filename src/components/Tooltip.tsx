import { useCallback, useRef, useState, type ReactNode } from 'react'
import { createPortal } from 'react-dom'

export type TooltipSide = 'top' | 'right'
type TooltipPosition = { left: number; top: number }

export function useTooltip(side: TooltipSide = 'top') {
  const [position, setPosition] = useState<TooltipPosition | null>(null)
  const show = useCallback((target: HTMLElement | null) => {
    if (!target) return
    const rect = target.getBoundingClientRect()
    if (side === 'right') {
      setPosition({ left: rect.right + 10, top: rect.top + rect.height / 2 })
    } else {
      setPosition({
        left: Math.max(16, Math.min(window.innerWidth - 16, rect.left + rect.width / 2)),
        top: rect.top - 8,
      })
    }
  }, [side])
  const hide = useCallback(() => setPosition(null), [])
  return { position, show, hide }
}

export function TooltipBubble({ label, position, side = 'top' }: { label: string; position: TooltipPosition | null; side?: TooltipSide }) {
  if (!label || !position) return null
  return createPortal(
    <div className={`app-tooltip app-tooltip--${side}`} role="tooltip" style={{ left: position.left, top: position.top }}>
      {label}
    </div>,
    document.body,
  )
}

export default function Tooltip({ label, side = 'top', children }: { label: string; side?: TooltipSide; children: ReactNode }) {
  const anchorRef = useRef<HTMLSpanElement>(null)
  const { position, show, hide } = useTooltip(side)
  return (
    <>
      <span
        ref={anchorRef}
        className="app-tooltip-anchor"
        onMouseEnter={() => show(anchorRef.current)}
        onMouseLeave={hide}
        onFocusCapture={() => show(anchorRef.current)}
        onBlurCapture={hide}
      >
        {children}
      </span>
      <TooltipBubble label={label} position={position} side={side} />
    </>
  )
}
