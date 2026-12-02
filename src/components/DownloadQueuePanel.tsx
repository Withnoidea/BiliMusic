import { Download, RefreshCw, Trash2 } from 'lucide-react'
import { usePlayer } from '@/contexts/PlayerContext'
import { downloadSingleTrack, friendlyDownloadError, removeDownloadJob, useDownloadQueue } from '@/services/downloadManager'

export default function DownloadQueuePanel() {
  const jobs = useDownloadQueue().filter(job => job.state !== 'completed')
  const { showToast } = usePlayer()
  const report = (error: unknown) => showToast(friendlyDownloadError(error))
  return <section className='local-download-tasks' aria-label='下载任务'><header><h2>下载任务</h2><span>下载完成后会自动加入本地音乐</span></header>{jobs.length ? <div className='download-jobs'>{jobs.map(job => <div className='download-job' key={job.id}><div className='download-job__copy'><strong>{job.track.title}</strong><span>{job.state === 'failed' ? job.error : job.state === 'queued' ? '等待下载 · 最多同时下载 2 首' : job.state === 'transcoding' ? '正在转码 MP3 · 写入封面与标签…' : job.state === 'resolving' ? '正在获取音频…' : job.percent === null ? '正在下载 · 大小未知' : `正在下载 ${Math.floor(job.percent)}%`}</span></div>{job.state === 'failed' ? <><button className='local-library__folder-button' type='button' onClick={() => void downloadSingleTrack(job.track).catch(report)}><RefreshCw size={14} />重试</button><button type='button' className='track-action-button' title='移除失败任务' aria-label={`移除 ${job.track.title} 下载任务`} onClick={() => void removeDownloadJob(job.id).catch(report)}><Trash2 size={16} /></button></> : <><progress aria-label={`${job.track.title} 下载进度`} max={100} value={job.percent ?? undefined} /><button type='button' className='track-action-button' title='取消下载' aria-label={`取消 ${job.track.title} 下载任务`} onClick={() => void removeDownloadJob(job.id).catch(report)}><Trash2 size={16} /></button></>}</div>)}</div> : <div className='local-download-tasks__empty'><Download size={30} strokeWidth={1.4} /><strong>没有进行中的下载</strong><span>在搜索、收藏或歌单中下载音乐，这里会显示进度。</span></div>}</section>
}
