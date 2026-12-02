import { useState } from 'react'
import { refreshCloudLibrary, useCloudTransfer } from '@/services/cloudSync'
import { isSyncing, runSync } from '@/utils/sync'
import type { CloudUploadItem } from '@/types/cloud'

const size = (value: number) => value >= 1024 ** 3 ? (value / 1024 ** 3).toFixed(2) + ' GB' : (value / 1024 ** 2).toFixed(1) + ' MB'
export default function CloudTransferPanel() {
  const transfer = useCloudTransfer()
  const [message, setMessage] = useState('')
  const [retrying, setRetrying] = useState(false)
  if (!transfer.running && !transfer.message && !message) return null
  const elapsed = Math.max(1, (Date.now() - (transfer.startedAt || Date.now())) / 1000)
  const speed = transfer.bytes / elapsed
  const current = Math.min(1, (transfer.currentBytes || 0) / Math.max(1, transfer.currentTotal || 0))
  const progress = transfer.phase === 'download' ? transfer.bytes : transfer.completed + transfer.failed + (transfer.running ? Math.min(0.99, current) : 0)
  const retry = async () => {
    const api = window.electronAPI?.cloudSync
    if (!api || retrying || transfer.running || isSyncing()) return
    const items = (transfer.errors || []).map(error => error.item).filter((item): item is CloudUploadItem => Boolean(item))
    if (!items.length) return
    setRetrying(true)
    try {
      const state = await api.upload(items)
      await refreshCloudLibrary(api)
      const result = await runSync({ uploadAudio: false })
      setMessage(state.failed ? state.message : result.message)
    } catch (error) { setMessage(error instanceof Error ? error.message : String(error)) }
    finally { setRetrying(false) }
  }
  return <div className='cloud-transfer' role='status' aria-live='polite'>
    <div><span>{transfer.running ? transfer.current + ' · ' + transfer.message : transfer.message}</span><strong>{transfer.completed} / {transfer.total}</strong></div>
    <progress max={Math.max(1, transfer.phase === 'download' ? transfer.totalBytes : transfer.total)} value={progress} aria-label='云端传输进度' />
    <small>{transfer.phase === 'download' ? '已接收' : '已传输'} {size(transfer.bytes)}{transfer.running && transfer.currentTotal ? ' · 本首 ' + size(transfer.currentBytes || 0) + ' / ' + size(transfer.currentTotal) : ''}{speed > 0 ? ' · ' + size(speed) + '/s' : ''}{speed > 0 && transfer.running && transfer.currentTotal ? ' · 本首约剩余 ' + Math.max(0, Math.ceil((transfer.currentTotal - (transfer.currentBytes || 0)) / speed)) + ' 秒' : ''}</small>
    {transfer.running && <button onClick={() => void window.electronAPI?.cloudSync?.cancel().catch(() => setMessage('取消失败，请稍后重试'))}>取消传输</button>}
    {transfer.errors?.length ? <details><summary>{transfer.errors.length} 首未完成，查看原因</summary>{transfer.errors.map(error => <p key={error.id}>{error.title}：{error.message}</p>)}<button disabled={retrying || transfer.running || isSyncing()} onClick={() => void retry()}>只重试失败项</button></details> : null}
    {message && <p>{message}</p>}
  </div>
}
