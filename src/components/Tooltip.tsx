import { useCallback, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react'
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
  const bubbleRef = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    const bubble = bubbleRef.current
    if (!bubble || !position) return
    if (side === 'top') {
      const half = bubble.offsetWidth / 2
      bubble.style.left = `${Math.max(8 + half, Math.min(window.innerWidth - 8 - half, position.left))}px`
    } else if (position.left + bubble.offsetWidth > window.innerWidth - 8) {
      bubble.style.left = `${Math.max(8, window.innerWidth - 8 - bubble.offsetWidth)}px`
    }
  }, [position, side, label])
  if (!label || !position) return null
  return createPortal(
    <div ref={bubbleRef} className={`app-tooltip app-tooltip--${side}`} role="tooltip" style={{ left: position.left, top: position.top }}>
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

// 原生 title 属性统一接管为 .app-tooltip 提示框：鼠标悬停或键盘聚焦时展示同款样式，
// 避免一部分图标是系统白色提示框、另一部分是自定义提示框。
const titleLabels = new WeakMap<Element, string>()

function adoptTitle(element: Element): string | null {
  const value = element.getAttribute('title')
  if (value === null) return null
  const label = value.trim()
  if (label) titleLabels.set(element, value)
  else titleLabels.delete(element)
  element.removeAttribute('title')
  return label ? value : null
}

function adoptTitles(root: ParentNode) {
  if (root instanceof Element) adoptTitle(root)
  root.querySelectorAll?.('[title]').forEach(adoptTitle)
}

type GlobalTitleTooltipState = { label: string; left: number; top: number; side: 'top' | 'bottom' }

export function GlobalTitleTooltip() {
  const [tooltip, setTooltip] = useState<GlobalTitleTooltipState | null>(null)
  const activeRef = useRef<Element | null>(null)
  const bubbleRef = useRef<HTMLDivElement>(null)

  useLayoutEffect(() => {
    const bubble = bubbleRef.current
    if (!bubble || !tooltip) return
    const half = bubble.offsetWidth / 2
    bubble.style.left = `${Math.max(8 + half, Math.min(window.innerWidth - 8 - half, tooltip.left))}px`
  }, [tooltip])

  useEffect(() => {
    const hide = () => {
      activeRef.current = null
      setTooltip(null)
    }
    const findTitled = (node: EventTarget | null) => {
      let element = node instanceof Element ? node : null
      while (element) {
        if (titleLabels.has(element)) return element
        element = element.parentElement
      }
      return null
    }
    const show = (element: Element | null) => {
      if (!element || !element.isConnected) { hide(); return }
      const label = titleLabels.get(element)
      if (!label) { hide(); return }
      const rect = element.getBoundingClientRect()
      if (rect.width === 0 && rect.height === 0) { hide(); return }
      const side: 'top' | 'bottom' = rect.top < 44 ? 'bottom' : 'top'
      activeRef.current = element
      setTooltip({
        label,
        side,
        left: Math.max(12, Math.min(window.innerWidth - 12, rect.left + rect.width / 2)),
        top: side === 'top' ? rect.top - 8 : rect.bottom + 8,
      })
    }
    const onMouseOver = (event: MouseEvent) => {
      const element = findTitled(event.target)
      if (element) show(element)
      else if (activeRef.current) hide()
    }
    const onMouseOut = (event: MouseEvent) => {
      const active = activeRef.current
      if (!active) return
      const next = event.relatedTarget
      if (next instanceof Node && (active.contains(next) || findTitled(next) === active)) return
      hide()
    }
    const onFocusIn = (event: FocusEvent) => show(findTitled(event.target))
    const onScroll = () => { if (activeRef.current) hide() }
    const observer = new MutationObserver(records => {
      for (const record of records) {
        if (record.type === 'attributes' && record.attributeName === 'title') {
          const element = record.target as Element
          const label = adoptTitle(element)
          if (label && activeRef.current === element) setTooltip(current => current ? { ...current, label } : current)
        } else if (record.type === 'childList') {
          record.addedNodes.forEach(node => { if (node.nodeType === 1) adoptTitles(node as Element) })
        }
      }
    })
    adoptTitles(document)
    observer.observe(document.documentElement, { subtree: true, childList: true, attributes: true, attributeFilter: ['title'] })
    document.addEventListener('mouseover', onMouseOver, true)
    document.addEventListener('mouseout', onMouseOut, true)
    document.addEventListener('focusin', onFocusIn, true)
    document.addEventListener('focusout', hide, true)
    document.addEventListener('mousedown', hide, true)
    document.addEventListener('click', hide, true)
    document.addEventListener('scroll', onScroll, true)
    window.addEventListener('resize', hide)
    window.addEventListener('blur', hide)
    return () => {
      observer.disconnect()
      document.removeEventListener('mouseover', onMouseOver, true)
      document.removeEventListener('mouseout', onMouseOut, true)
      document.removeEventListener('focusin', onFocusIn, true)
      document.removeEventListener('focusout', hide, true)
      document.removeEventListener('mousedown', hide, true)
      document.removeEventListener('click', hide, true)
      document.removeEventListener('scroll', onScroll, true)
      window.removeEventListener('resize', hide)
      window.removeEventListener('blur', hide)
    }
  }, [])

  if (!tooltip) return null
  const multiline = tooltip.label.includes('\n')
  return createPortal(
    <div
      ref={bubbleRef}
      className={`app-tooltip app-tooltip--${tooltip.side}${multiline ? ' app-tooltip--multiline' : ''}`}
      role="tooltip"
      style={{ left: tooltip.left, top: tooltip.top }}
    >
      {tooltip.label}
    </div>,
    document.body,
  )
}
