import { CloudUpload, Download } from 'lucide-react'
import { useNavigate } from 'react-router-dom'
import { useCloudTransfer } from '@/services/cloudSync'
import { useDownloadQueue } from '@/services/downloadManager'

export default function TransferStatus() {
  const cloud = useCloudTransfer()
  const jobs = useDownloadQueue().filter(job => job.state !== 'completed')
  const navigate = useNavigate()
  if (!cloud.running && !cloud.failed && !jobs.length) return null
  return <button className='transfer-status' onClick={() => navigate('/local-music?view=' + (cloud.running || cloud.failed ? 'cloud' : 'tasks'))} aria-label='查看传输任务'>{cloud.running || cloud.failed ? <CloudUpload size={16} /> : <Download size={16} />}<span>{cloud.running ? `云端传输 ${cloud.completed}/${cloud.total}` : cloud.failed ? `${cloud.failed} 首云端传输未完成` : `${jobs.length} 个下载任务`}</span>{jobs.length > 0 && cloud.running && <small>下载 {jobs.length}</small>}</button>
}
