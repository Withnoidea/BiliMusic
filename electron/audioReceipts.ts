import { app } from 'electron'
import { createHash, randomUUID } from 'node:crypto'
import fs from 'node:fs/promises'
import path from 'node:path'

export const audioReceiptPath = (file: string) => path.join(app.getPath('userData'), 'audio-receipts', createHash('sha256').update(file).digest('hex') + '.json')

/** Only call after the saved original has passed length and SHA-256 validation. */
export async function writeAudioReceipt(file: string, size: number, sha256: string) {
  const target = audioReceiptPath(file)
  await fs.mkdir(path.dirname(target), { recursive: true })
  const temporary = target + '.' + randomUUID() + '.tmp'
  try { await fs.writeFile(temporary, JSON.stringify({ size, sha256 }), { flag: 'wx' }); await fs.rename(temporary, target) }
  finally { await fs.rm(temporary, { force: true }).catch(() => {}) }
}
