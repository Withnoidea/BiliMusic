import { ipcMain, net } from 'electron'
import { assertTrustedSender } from './security'

const QQ_ENDPOINT = 'https://www.oiapi.net/api/QQMusicLyric'
const LRCLIB_ENDPOINT = 'https://lrclib.net/api'

export interface OiapiSong {
  name: string
  singer: string[]
  album: string
  mid: string
  id: string | number
  album_mid: string
  duration: number
  image: string
  provider?: 'qq' | 'lrclib'
  instrumental?: boolean
}

export interface OiapiLyricData {
  content?: string
  conteng?: string
  base64?: string
  cache?: boolean
  instrumental?: boolean
}

const lyricCache = new Map<string, { expires: number; value: OiapiLyricData }>()
const searchRequests = new Map<string, Promise<OiapiSong[]>>()

function isObject(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === 'object'
}

async function fetchJson(url: string): Promise<any> {
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), 5000)
  try {
    const response = await net.fetch(url, {
      signal: controller.signal,
      headers: { Accept: 'application/json', 'User-Agent': 'BiliMusic (https://github.com/Withnoidea/BiliMusic)' },
    })
    if (!response.ok) throw new Error(`歌词服务返回 ${response.status}`)
    return await response.json()
  } finally {
    clearTimeout(timer)
  }
}

function rememberLyrics(id: string, value: OiapiLyricData) {
  if (lyricCache.size >= 200) lyricCache.delete(lyricCache.keys().next().value!)
  lyricCache.set(id, { expires: Date.now() + 10 * 60 * 1000, value })
}

async function searchQQ(keyword: string, page: number, limit: number): Promise<OiapiSong[]> {
  const url = new URL(QQ_ENDPOINT)
  for (const [key, value] of Object.entries({ keyword, page, limit, type: 'json' })) url.searchParams.set(key, String(value))
  const json = await fetchJson(url.toString())
  if (json?.code !== 1) throw new Error('QQ 歌词服务暂时不可用')
  const rows = Array.isArray(json.data) ? json.data : json.data?.items
  if (!Array.isArray(rows)) return []
  return rows.filter((item): item is OiapiSong => isObject(item) && typeof item.name === 'string' && Boolean(item.id))
    .map(item => ({ ...item, provider: 'qq' }))
}

async function searchLrclib(keyword: string, limit: number): Promise<OiapiSong[]> {
  const url = new URL(`${LRCLIB_ENDPOINT}/search`)
  url.searchParams.set('q', keyword)
  const rows = await fetchJson(url.toString())
  if (!Array.isArray(rows)) throw new Error('备用歌词服务返回了无效数据')
  return rows.filter(item => Number.isSafeInteger(item?.id) && typeof item.trackName === 'string').slice(0, limit).map(item => {
    const id = `lrclib:${item.id}`
    rememberLyrics(id, { content: item.syncedLyrics || item.plainLyrics || '', instrumental: item.instrumental === true })
    return {
      id, name: item.trackName, singer: [item.artistName || ''], album: item.albumName || '',
      mid: '', album_mid: '', duration: Number(item.duration) || 0, image: '', provider: 'lrclib' as const,
      instrumental: item.instrumental === true,
    }
  })
}

export function registerLyricsApiHandlers() {
  ipcMain.handle('lyrics:search', async (event, keyword: string, page = 1, limit = 10): Promise<OiapiSong[]> => {
    assertTrustedSender(event)
    if (typeof keyword !== 'string' || keyword.length > 200) throw new Error('请输入有效的歌名或歌手')
    const query = keyword.trim()
    if (!query) return []
    if (!Number.isInteger(page) || page < 1 || page > 50 || !Number.isInteger(limit) || limit < 1 || limit > 30) throw new Error('无效的歌词搜索范围')
    const key = `${query}:${page}:${limit}`
    const pending = searchRequests.get(key)
    if (pending) return pending
    const request = Promise.allSettled([searchQQ(query, page, limit), searchLrclib(query, limit)]).then(results => {
      if (results.every(result => result.status === 'rejected')) throw new Error('暂时无法连接歌词服务，请稍后重试')
      return results.flatMap(result => result.status === 'fulfilled' ? result.value : [])
    })
    searchRequests.set(key, request)
    try {
      return await request
    } finally {
      if (searchRequests.get(key) === request) searchRequests.delete(key)
    }
  })

  ipcMain.handle('lyrics:get', async (event, id: string | number, format = 'lrc'): Promise<OiapiLyricData | null> => {
    assertTrustedSender(event)
    const songId = String(id || '').trim()
    if (!/^(?:lrclib:)?\d{1,20}$/.test(songId) || !['lrc', 'qrc', 'ksc'].includes(format)) throw new Error('无效的歌词编号')
    const cached = lyricCache.get(songId)
    if (cached && cached.expires > Date.now()) return cached.value
    if (songId.startsWith('lrclib:')) {
      const data = await fetchJson(`${LRCLIB_ENDPOINT}/get/${songId.slice('lrclib:'.length)}`)
      const result = { content: data?.syncedLyrics || data?.plainLyrics || '', instrumental: data?.instrumental === true }
      rememberLyrics(songId, result)
      return result
    }
    const url = new URL(QQ_ENDPOINT)
    for (const [key, value] of Object.entries({ id: songId, format, type: 'json' })) url.searchParams.set(key, value)
    const json = await fetchJson(url.toString())
    if (!json || json.code !== 1) return null
    let content = ''
    if (typeof json.data === 'string') content = json.data
    else if (isObject(json.data)) {
      const data = json.data
      if (typeof data.content === 'string') content = data.content
      else if (typeof data.conteng === 'string') content = data.conteng
      else if (typeof data.lyric === 'string') content = data.lyric
      else if (typeof data.base64 === 'string') content = Buffer.from(data.base64, 'base64').toString('utf8')
    }
    if (!content && typeof json.message === 'string' && /\[\d+:\d+/.test(json.message)) content = json.message
    if (!content) return null
    const result = { content }
    rememberLyrics(songId, result)
    return result
  })
}
