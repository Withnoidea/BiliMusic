import CloudTransferPanel from '@/components/CloudTransferPanel'
import SelectMenu from '@/components/SelectMenu'
import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { Check, Cloud, CloudDownload, CloudUpload, FolderOpen, HardDrive, RefreshCw, Server, Square, X } from 'lucide-react'
import { useAppSettings } from '@/hooks/useAppSettings'
import { downloadedUploadItems, localUploadItems, restoreCloudTrack } from '@/services/cloudSync'
import { forceDownload, forceUpload, getLastSync, isSyncing, runSync, SYNC_STATE_EVENT, WEBDAV_CONFIGURED_EVENT, type SyncResult } from '@/utils/sync'
import type { CloudAudioEntry, CloudConfigInput, CloudProvider, CloudTransferState, CloudUploadItem } from '@/types/cloud'
import { SettingsGroup, SettingsRow, ToggleSwitch } from './SettingsControls'
import { useDialog } from '@/contexts/DialogContext'

const initial: CloudConfigInput = { provider: 'webdav', endpoint: '', username: '', password: '', bucket: '', region: 'us-east-1', accessKeyId: '', secretAccessKey: '', folder: '' }
const emptyTransfer: CloudTransferState = { running: false, completed: 0, total: 0, current: '', bytes: 0, totalBytes: 0, failed: 0, message: '' }
const providers: { value: CloudProvider; title: string; detail: string; icon: typeof Cloud }[] = [
  { value: 'webdav', title: 'WebDAV', detail: '坚果云 · NAS · Alist', icon: Cloud },
  { value: 's3', title: 'S3 兼容存储', detail: 'AWS S3 · R2 · MinIO', icon: Server },
  { value: 'folder', title: '网盘同步文件夹', detail: 'OneDrive · Dropbox 等', icon: FolderOpen },
]
const itemKey = (item: CloudUploadItem) => item.source + ':' + item.id
const friendly = (error: unknown) => (error instanceof Error ? error.message : String(error)).replace(/^Error invoking remote method '[^']+': (?:Error: )?/, '')
const sizeLabel = (bytes: number) => bytes >= 1024 ** 3 ? `${(bytes / 1024 ** 3).toFixed(2)} GB` : `${(bytes / 1024 ** 2).toFixed(1)} MB`

function Field({ label, name, value, onChange, type = 'text', placeholder }: { label: string; name: string; value: string; onChange: (value: string) => void; type?: string; placeholder?: string }) {
  return <label className='cloud-field' htmlFor={'cloud-' + name}><span>{label}</span><input id={'cloud-' + name} name={'cloud-' + name} type={type} value={value} onChange={event => onChange(event.target.value)} placeholder={placeholder} autoComplete={type === 'password' ? 'new-password' : 'off'} spellCheck={false} /></label>
}

export default function CloudSyncSettings() {
  const api = window.electronAPI?.cloudSync
  const { confirm } = useDialog()
  const { settings, setAppSettings } = useAppSettings()
  const [form, setForm] = useState(initial)
  const [configured, setConfigured] = useState(false)
  const [hasSecret, setHasSecret] = useState(false)
  const [dirty, setDirty] = useState(false)
  const [busy, setBusy] = useState(false)
  const [metadataBusy, setMetadataBusy] = useState(isSyncing())
  const [message, setMessage] = useState('')
  const [transfer, setTransfer] = useState(emptyTransfer)
  const [source, setSource] = useState<'download' | 'library' | 'all'>('download')
  const [items, setItems] = useState<CloudUploadItem[]>(downloadedUploadItems)
  const [selected, setSelected] = useState<Set<string>>(() => new Set(downloadedUploadItems().map(itemKey)))
  const [limit, setLimit] = useState(30)
  const [remote, setRemote] = useState<CloudAudioEntry[] | null>(null)
  const [remoteLimit, setRemoteLimit] = useState(20)
  const [lastSync, setLastSync] = useState(getLastSync())

  useEffect(() => {
    if (!api) return
    let disposed = false
    void api.getConfig().then(info => {
      if (disposed) return
      setForm({ ...initial, ...info, password: '', secretAccessKey: '' })
      setConfigured(info.configured)
      setHasSecret(info.hasSecret)
    }).catch(error => { if (!disposed) setMessage(friendly(error)) })
    void api.getTransfer().then(state => { if (!disposed) setTransfer(state) }).catch(() => {})
    const unsubscribe = api.onProgress(setTransfer)
    const state = () => { setMetadataBusy(isSyncing()); setLastSync(getLastSync()) }
    window.addEventListener(SYNC_STATE_EVENT, state)
    return () => { disposed = true; unsubscribe(); window.removeEventListener(SYNC_STATE_EVENT, state) }
  }, [api])

  const edit = (patch: Partial<CloudConfigInput>) => { setForm(current => ({ ...current, ...patch })); setDirty(true); setMessage(''); setRemote(null) }
  const blocked = busy || transfer.running || metadataBusy
  const ready = Boolean(api && configured && !dirty && !blocked)
  const act = async (task: () => Promise<void>) => {
    if (blocked) return
    setBusy(true)
    try { await task() } catch (error) { setMessage(friendly(error)) }
    finally { setBusy(false) }
  }
  const save = async () => {
    if (!api) throw new Error('请在最新桌面客户端中使用云同步')
    const saved = await api.configure(form)
    setForm({ ...initial, ...saved, password: '', secretAccessKey: '' })
    setConfigured(saved.configured); setHasSecret(saved.hasSecret); setDirty(false)
    window.dispatchEvent(new CustomEvent(WEBDAV_CONFIGURED_EVENT))
    return saved
  }
  const loadSources = async (value = source) => {
    const uploads = value === 'download' ? downloadedUploadItems() : value === 'library' ? await localUploadItems(settings.localNameSource) : [...downloadedUploadItems(), ...await localUploadItems(settings.localNameSource)]
    setItems(uploads); setSelected(new Set(uploads.map(itemKey))); setLimit(30)
    if (!uploads.length) setMessage(value === 'download' ? '已下载音频中还没有歌曲。先下载音乐，或切换为“音乐文件夹”。' : '没有找到音乐，请先在“本地音乐”中选择文件夹。')
    else setMessage(`已找到 ${uploads.length} 首音乐，勾选后上传。`)
  }
  const metadata = async (task: () => Promise<SyncResult>, confirmation?: string) => {
    if (!ready || (confirmation && !await confirm({ title: '覆盖歌单与收藏？', description: confirmation, detail: '音乐文件会保留。请确认选择了正确的同步方向。', confirmLabel: '确认覆盖', tone: 'danger' }))) return
    await act(async () => setMessage((await task()).message))
  }
  const clearConnection = async () => {
    if (!ready || !await confirm({ title: '移除云同步连接？', description: '本机将停止自动同步，云端的音乐、歌单与收藏都会保留。', confirmLabel: '移除连接' })) return
    await act(async () => { await api!.clear(); setConfigured(false); setHasSecret(false); setRemote(null); setForm(initial); setAppSettings({ cloudAutoUpload: false }); window.dispatchEvent(new CustomEvent(WEBDAV_CONFIGURED_EVENT)); setMessage('连接已移除，云端文件已保留') })
  }

  return <SettingsGroup id='cloud' title='云同步' description='把音乐文件、歌单与收藏，带到你的云端。' icon={<Cloud size={19} />}>
    {!api && <p className='settings-note' role='alert'>云同步需要最新版 BiliMusic 桌面客户端。</p>}
    <div className='cloud-providers' role='group' aria-label='云同步方式'>
      {providers.map(({ value, title, detail, icon: Icon }) => <button key={value} type='button' aria-pressed={form.provider === value} disabled={blocked} onClick={() => edit({ provider: value, password: '', secretAccessKey: '' })}><Icon size={20} aria-hidden='true' /><strong>{title}</strong><small>{detail}</small>{form.provider === value && <Check size={14} className='cloud-providers__check' aria-hidden='true' />}</button>)}
    </div>
    <fieldset className='cloud-config' disabled={blocked || !api}>
      <legend className='sr-only'>云同步连接配置</legend>
      {form.provider === 'webdav' && <>
        <Field label='服务地址' name='endpoint' value={form.endpoint} type='url' onChange={endpoint => edit({ endpoint })} placeholder='https://dav.jianguoyun.com/dav/…' />
        <div className='cloud-config__pair'><Field label='账号' name='username' value={form.username} onChange={username => edit({ username })} placeholder='WebDAV 账号…' /><Field label='应用专用密码' name='password' type='password' value={form.password} onChange={password => edit({ password })} placeholder={hasSecret ? '已保存；更换地址或账号后请重新输入…' : '输入应用专用密码…'} /></div>
        <p className='settings-note settings-note--inline'>支持坚果云、NAS 及提供 WebDAV 的服务。服务地址填写根目录，音乐会保存在 bilimusic/audio 中。</p>
      </>}
      {form.provider === 's3' && <>
        <Field label='S3 API 地址' name='s3-endpoint' value={form.endpoint} type='url' onChange={endpoint => edit({ endpoint })} placeholder='https://s3.ap-southeast-1.amazonaws.com…' />
        <div className='cloud-config__pair'><Field label='存储桶 Bucket' name='bucket' value={form.bucket} onChange={bucket => edit({ bucket })} placeholder='music-backup…' /><Field label='区域 Region' name='region' value={form.region} onChange={region => edit({ region })} placeholder='us-east-1…' /></div>
        <div className='cloud-config__pair'><Field label='Access Key ID' name='access-key' value={form.accessKeyId} onChange={accessKeyId => edit({ accessKeyId })} placeholder='输入 Access Key ID…' /><Field label='Secret Access Key' name='secret-key' type='password' value={form.secretAccessKey} onChange={secretAccessKey => edit({ secretAccessKey })} placeholder={hasSecret ? '密钥已保存；更换服务后请重新输入…' : '输入 Secret Access Key…'} /></div>
        <p className='settings-note settings-note--inline'>使用 S3 V4 签名和路径形式的存储桶地址。R2 区域填 auto，MinIO 通常填 us-east-1；密钥需具备对象读、写、删除权限。</p>
      </>}
      {form.provider === 'folder' && <>
        <div className='cloud-folder'><FolderOpen size={24} aria-hidden='true' /><div><strong>选择网盘客户端的同步文件夹</strong><span title={form.folder}>{form.folder || '尚未选择文件夹'}</span></div><button type='button' onClick={() => void act(async () => { const folder = await api!.selectFolder(); if (folder) edit({ folder }) })}>选择文件夹</button></div>
        <p className='settings-note settings-note--inline'>适用于 OneDrive、Dropbox、百度网盘等桌面客户端。BiliMusic 读写此文件夹，云端传输由对应网盘客户端完成；请保持客户端运行并等待同步结束。</p>
      </>}
      {form.provider !== 'folder' && form.endpoint.startsWith('http:') && <p className='settings-note settings-note--warning'>当前地址使用未加密的 HTTP，账号及音频可能在网络上传输明文；建议使用 HTTPS。</p>}
    </fieldset>
    <div className='settings-actions cloud-config__actions'>
      <button type='button' className='is-primary' disabled={blocked || !api} onClick={() => void act(async () => { await save(); setMessage('云同步配置已保存') })}><Check size={14} />保存连接</button>
      <button type='button' disabled={blocked || !api} onClick={() => void act(async () => { if (dirty || !configured) await save(); setMessage((await api!.test()).message) })}><RefreshCw size={14} />测试读写</button>
      <span className={`cloud-connection ${configured && !dirty ? 'is-connected' : ''}`}>{dirty ? '配置已修改，请保存后操作' : configured ? '连接已保存' : '尚未连接'}</span>
    </div>

    <div className='cloud-sync-summary'><Cloud size={27} /><div><h3>歌单＋已下载原音频，一起同步</h3><p>原文件保存在云端 audio 目录，歌单关联内容标识。其他设备连接同一云端后，可直接播放或保存离线副本。</p><small>{lastSync ? `上次同步：${new Date(lastSync).toLocaleString()}` : '尚未完成同步'}</small></div></div>
    <SettingsRow label='同步已下载原音频' description='默认开启：立即同步、下载完成后的自动同步，都会同时上传已下载音乐原文件，不转码。歌单中引用的本地文件也会上传。'><ToggleSwitch checked={settings.cloudSyncAudio} onChange={() => setAppSettings({ cloudSyncAudio: !settings.cloudSyncAudio })} /></SettingsRow>
    <div className='settings-actions'><button type='button' className='is-primary' disabled={!ready} onClick={() => void metadata(runSync)}><RefreshCw size={15} />同步歌单与原音频</button><Link className='library-text-link' to='/local-music?view=cloud'>打开云端音乐</Link></div>
    <details className='cloud-advanced-transfer'><summary>手动选择上传与高级管理</summary>

    <div className='cloud-subsection'><div className='cloud-subsection__heading'><CloudUpload size={17} /><div><h3>音乐文件</h3><p>原格式上传，按音频内容去重，不删除本地或云端歌曲。</p></div></div>
      <div className='cloud-source'><label htmlFor='cloud-source'>上传来源</label><SelectMenu id='cloud-source' value={source} disabled={blocked} onChange={value => { const next = value as typeof source; setSource(next); void act(() => loadSources(next)) }} options={[{ value: 'download', label: '已下载音频' }, { value: 'library', label: '音乐文件夹' }, { value: 'all', label: '全部本地音乐' }]} /><button type='button' disabled={blocked} onClick={() => void act(() => loadSources())}><RefreshCw size={14} />读取列表</button></div>
      {items.length > 0 ? <div className='cloud-selection'>
        <div className='cloud-selection__head'><label><input type='checkbox' checked={selected.size === items.length} disabled={blocked} onChange={event => setSelected(event.target.checked ? new Set(items.map(itemKey)) : new Set())} />全选 · 已选 {selected.size} / {items.length} 首</label><small>仅上传你选择的文件</small></div>
        <div className='cloud-selection__list'>{items.slice(0, limit).map(item => <label key={itemKey(item)}><input type='checkbox' checked={selected.has(itemKey(item))} disabled={blocked} onChange={event => setSelected(current => { const next = new Set(current); if (event.target.checked) next.add(itemKey(item)); else next.delete(itemKey(item)); return next })} /><span><strong>{item.title}</strong><small>{item.artist || '未知艺术家'}</small></span><small>{item.source === 'library' ? '音乐文件夹' : '已下载音频'}</small></label>)}</div>
        {items.length > limit && <button type='button' className='cloud-more' onClick={() => setLimit(value => value + 30)}>再显示 {Math.min(30, items.length - limit)} 首</button>}
      </div> : <div className='cloud-empty'><HardDrive size={23} /><span>先读取本地音乐列表，再选择要上传的歌曲。</span></div>}
      <div className='settings-actions settings-actions--flush'><button type='button' className='is-primary' disabled={!ready || !selected.size} onClick={() => void act(async () => { const state = await api!.upload(items.filter(item => selected.has(itemKey(item)))); setTransfer(state); setRemote(await api!.list()) })}><CloudUpload size={15} />上传所选音乐{selected.size ? ` (${selected.size})` : ''}</button><button type='button' disabled={!transfer.running} onClick={() => void api?.cancel().catch(error => setMessage(friendly(error)))}><Square size={12} />取消传输</button></div>
      <CloudTransferPanel />
      <p className='settings-note'>已下载音频随完整同步自动处理；这里可额外选择音乐文件夹中的歌曲上传。</p>
    </div>

    <div className='cloud-subsection'><div className='cloud-subsection__heading'><CloudDownload size={17} /><div><h3>云端曲库</h3><p>查看已上传的音乐，下载时会校验文件完整性。</p></div><button type='button' disabled={!ready} onClick={() => void act(async () => { setRemote(await api!.list()); setRemoteLimit(20) })}><RefreshCw size={14} />刷新曲库</button></div>
      {remote && (remote.length ? <><div className='cloud-library'>{remote.slice(0, remoteLimit).map(entry => <div key={entry.id}><span><strong>{entry.title}</strong><small>{entry.artist} · {entry.key.split('.').pop()?.toUpperCase()} · {sizeLabel(entry.size)}</small></span><button type='button' disabled={!ready} aria-label={`下载 ${entry.title}`} onClick={() => void act(async () => { await restoreCloudTrack(entry); setMessage('已保存并加入本地音乐，现在可以离线播放。') })}><CloudDownload size={14} />下载</button></div>)}</div>{remote.length > remoteLimit && <button className='cloud-more' type='button' onClick={() => setRemoteLimit(value => value + 20)}>再显示 20 首</button>}</> : <p className='settings-note settings-note--inline'>云端曲库还是空的，上传几首音乐开始使用。</p>)}
    </div>

    <div className='cloud-subsection'><div className='cloud-subsection__heading'><RefreshCw size={17} /><div><h3>歌单与收藏</h3><p>自动合并各设备的歌单、收藏及删除记录。</p></div></div>
      <div className='settings-actions settings-actions--flush'><button type='button' disabled={!ready} onClick={() => metadata(runSync)}><RefreshCw size={14} />立即同步</button>{lastSync && <small>上次同步：{new Date(lastSync).toLocaleString()}</small>}</div>
      <details className='cloud-advanced'><summary>覆盖与连接管理</summary><p>覆盖操作仅影响歌单与收藏，不会删除音乐文件。</p><div className='settings-actions settings-actions--flush'><button type='button' disabled={!ready} onClick={() => void metadata(forceUpload, '将使用本机歌单与收藏覆盖云端记录，是否继续？')}>以本地覆盖云端</button><button type='button' disabled={!ready} onClick={() => void metadata(forceDownload, '将使用云端歌单与收藏覆盖本机记录，是否继续？')}>以云端覆盖本地</button><button type='button' disabled={!ready} onClick={() => void clearConnection()}><X size={14} />移除连接</button></div></details>
    </div>
    </details>
    {message && <p className='settings-feedback' role='status' aria-live='polite'>{message}</p>}
  </SettingsGroup>
}
