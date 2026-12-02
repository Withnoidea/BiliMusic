import { useId, useLayoutEffect, useRef, type ReactNode } from 'react'
import { createPortal } from 'react-dom'
import { X } from 'lucide-react'

export default function AppDialog({ title, description, icon, onClose, children, footer, tone = 'default', className = '' }: {
  title: string; description?: string; icon?: ReactNode; onClose: () => void; children?: ReactNode; footer?: ReactNode; tone?: 'default' | 'danger'; className?: string
}) {
  const ref = useRef<HTMLDialogElement>(null)
  const titleId = useId()
  const descriptionId = useId()
  useLayoutEffect(() => {
    const dialog = ref.current
    const previous = document.activeElement as HTMLElement | null
    if (!dialog) return
    dialog.showModal()
    dialog.querySelector<HTMLElement>('[data-autofocus]')?.focus({ preventScroll: true })
    return () => {
      if (dialog.open) dialog.close()
      if (previous?.isConnected) previous.focus({ preventScroll: true })
    }
  }, [])
  return createPortal(<dialog ref={ref} className={`app-dialog ${tone === 'danger' ? 'app-dialog--danger' : ''} ${className}`} aria-labelledby={titleId} aria-describedby={description ? descriptionId : undefined}
    onCancel={event => { event.preventDefault(); onClose() }} onClick={event => {
      if (event.target !== event.currentTarget) return
      const bounds = event.currentTarget.getBoundingClientRect()
      if (event.clientX < bounds.left || event.clientX > bounds.right || event.clientY < bounds.top || event.clientY > bounds.bottom) onClose()
    }}>
    <div className='app-dialog__header'>
      {icon && <div className='app-dialog__icon' aria-hidden='true'>{icon}</div>}
      <div className='app-dialog__heading'><h2 id={titleId}>{title}</h2>{description && <p id={descriptionId}>{description}</p>}</div>
      <button className='app-dialog__close' type='button' aria-label='关闭弹窗' onClick={onClose}><X size={18} /></button>
    </div>
    {children && <div className='app-dialog__body'>{children}</div>}
    {footer && <div className='app-dialog__footer'>{footer}</div>}
  </dialog>, document.body)
}
