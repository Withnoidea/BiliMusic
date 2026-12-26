import { app } from 'electron'
import fs from 'node:fs/promises'
import path from 'node:path'

interface PlaybackDiagnostic {
  stage: string
  reason: string
  attempt?: number
  status?: number
}

const stages = new Set(['stream', 'download', 'resolve', 'metadata', 'start', 'playback'])
const reasons = new Set([
  'redirect-blocked', 'redirect-limit', 'http', 'network', 'timeout', 'invalid-content', 'truncated',
  'decode', 'unsupported', 'aborted', 'not-allowed', 'api', 'unavailable', 'stalled', 'unknown',
])
const maxBytes = 256 * 1024
let pending = Promise.resolve()
let queued = 0

// Never serialize caller-supplied objects, URLs, track names or error strings.
export function logPlaybackDiagnostic(event: PlaybackDiagnostic): Promise<void> {
  if (!stages.has(event?.stage) || !reasons.has(event.reason) || queued >= 32) return Promise.resolve()
  const { stage, reason, status, attempt } = event
  const line = JSON.stringify({
    time: new Date().toISOString(), stage, reason,
    status: typeof status === 'number' && Number.isInteger(status) && Math.abs(status) <= 99999 ? status : undefined,
    attempt: typeof attempt === 'number' && Number.isInteger(attempt) && attempt >= 1 && attempt <= 99 ? attempt : undefined,
  }) + '\n'
  queued++
  pending = pending.then(async () => {
    const file = path.join(app.getPath('userData'), 'playback.log')
    const stat = await fs.stat(file).catch(() => null)
    if (stat && stat.size + line.length > maxBytes) await fs.rename(file, file + '.1')
    await fs.appendFile(file, line, { mode: 0o600 })
  }).catch(() => { /* Diagnostics must never interrupt playback. */ }).finally(() => { queued-- })
  return pending
}
