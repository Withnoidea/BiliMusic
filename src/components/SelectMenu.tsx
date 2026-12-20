import { Check, ChevronDown } from 'lucide-react'
import { useEffect, useRef, useState } from 'react'

export interface SelectMenuOption {
  value: string
  label: string
}

export default function SelectMenu({
  value,
  options,
  onChange,
  ariaLabel,
  ariaLabelledBy,
  className = '',
  align = 'start',
  disabled = false,
  id,
  autoFocus = false,
}: {
  value: string
  options: Array<string | SelectMenuOption>
  onChange: (value: string) => void
  ariaLabel?: string
  ariaLabelledBy?: string
  className?: string
  align?: 'start' | 'end'
  disabled?: boolean
  id?: string
  autoFocus?: boolean
}) {
  const normalized = options.map(option => typeof option === 'string' ? { value: option, label: option } : option)
  const selected = normalized.find(option => option.value === value) || normalized[0]
  const [open, setOpen] = useState(false)
  const rootRef = useRef<HTMLDivElement>(null)
  const triggerRef = useRef<HTMLButtonElement>(null)

  useEffect(() => {
    setOpen(false)
  }, [disabled])

  useEffect(() => {
    if (!open) return
    const closeOutside = (event: MouseEvent) => {
      if (!rootRef.current?.contains(event.target as Node)) setOpen(false)
    }
    const closeEscape = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setOpen(false)
        triggerRef.current?.focus()
      }
    }
    document.addEventListener('mousedown', closeOutside)
    document.addEventListener('keydown', closeEscape)
    return () => {
      document.removeEventListener('mousedown', closeOutside)
      document.removeEventListener('keydown', closeEscape)
    }
  }, [open])

  return (
    <div ref={rootRef} className={`select-menu ${open ? 'is-open' : ''} ${className}`.trim()}>
      <button
        ref={triggerRef}
        id={id}
        type="button"
        className="select-menu__trigger"
        aria-haspopup="listbox"
        aria-expanded={open}
        aria-label={ariaLabel}
        aria-labelledby={ariaLabelledBy}
        disabled={disabled}
        data-autofocus={autoFocus ? '' : undefined}
        autoFocus={autoFocus}
        onClick={() => setOpen(current => !current)}
        onKeyDown={event => {
          if (event.key === 'ArrowDown' || event.key === 'ArrowUp') {
            event.preventDefault()
            setOpen(true)
          }
        }}
      >
        <span className="select-menu__value">{selected?.label ?? ''}</span>
        <ChevronDown size={14} className="select-menu__chevron" aria-hidden="true" />
      </button>
      {open && (
        <div
          className={`select-menu__popover select-menu__popover--${align}`}
          role="listbox"
          aria-label={ariaLabel}
          aria-labelledby={ariaLabelledBy}
        >
          {normalized.map(option => {
            const active = option.value === selected?.value
            return (
              <button
                key={option.value}
                type="button"
                role="option"
                aria-selected={active}
                className={`select-menu__option ${active ? 'is-selected' : ''}`}
                onClick={() => {
                  onChange(option.value)
                  setOpen(false)
                  triggerRef.current?.focus()
                }}
              >
                <span>{option.label}</span>
                {active && <Check size={14} aria-hidden="true" />}
              </button>
            )
          })}
        </div>
      )}
    </div>
  )
}
