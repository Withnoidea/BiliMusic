import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from 'react'
import { Info, Trash2 } from 'lucide-react'
import AppDialog from '@/components/AppDialog'

interface ConfirmOptions {
  title: string
  description: string
  confirmLabel?: string
  cancelLabel?: string
  detail?: string
  tone?: 'default' | 'danger'
}

const DialogContext = createContext<{ confirm: (options: ConfirmOptions) => Promise<boolean> } | null>(null)

export function DialogProvider({ children }: { children: ReactNode }) {
  const [request, setRequest] = useState<ConfirmOptions | null>(null)
  const resolver = useRef<((accepted: boolean) => void) | null>(null)
  const confirm = useCallback((options: ConfirmOptions) => {
    if (resolver.current) return Promise.resolve(false)
    return new Promise<boolean>(resolve => { resolver.current = resolve; setRequest(options) })
  }, [])
  const close = useCallback((accepted: boolean) => {
    const resolve = resolver.current
    resolver.current = null
    setRequest(null)
    resolve?.(accepted)
  }, [])
  useEffect(() => () => { resolver.current?.(false); resolver.current = null }, [])
  return <DialogContext.Provider value={{ confirm }}>{children}{request && <AppDialog title={request.title} description={request.description} tone={request.tone} icon={request.tone === 'danger' ? <Trash2 size={21} /> : <Info size={21} />} onClose={() => close(false)} footer={<><button type='button' data-autofocus onClick={() => close(false)}>{request.cancelLabel || '取消'}</button><button type='button' className={request.tone === 'danger' ? 'is-danger' : 'is-primary'} onClick={() => close(true)}>{request.confirmLabel || '确认'}</button></>}>
    {request.detail && <div className='app-dialog__detail'>{request.detail}</div>}
  </AppDialog>}</DialogContext.Provider>
}

export function useDialog() {
  const value = useContext(DialogContext)
  if (!value) throw new Error('DialogProvider is required')
  return value
}
