import path from 'node:path'

export type LocalNameSource = 'smart' | 'filename' | 'tags'

const normalize = (value: string) => value.normalize('NFKC').toLocaleLowerCase().replace(/[\s\p{P}\p{S}]/gu, '')
const related = (left: string, right: string) => {
  const a = normalize(left)
  const b = normalize(right)
  return Boolean(a && b && (a === b || (Math.min(a.length, b.length) > 2 && (a.includes(b) || b.includes(a)))))
}

export function localTrackIdentity(filename: string, tags?: { title?: string; artist?: string } | null, source: LocalNameSource = 'smart') {
  const tagTitle = tags?.title?.trim() || ''
  const tagArtist = tags?.artist?.trim() || ''
  const raw = path.basename(filename, path.extname(filename)).trim()
  const appDownload = /_(?:BV[a-z0-9]+|av\d+|local-[a-f0-9]+|music[-_]\d+(?:[-_]\d+)?)$/i.test(raw)
  const withoutId = raw.replace(/_(?:BV[a-z0-9]+|av\d+|local-[a-f0-9]+|music[-_]\d+(?:[-_]\d+)?|[a-f0-9]{10})$/i, '')
  const basename = (/^\d+$/.test(tagTitle) && withoutId.startsWith(tagTitle + ' ')
    ? withoutId : withoutId.replace(/^\d{1,3}[.\s_-]+(?=\D)/, '')).trim()
  const parts = basename.split(/\s+[-–—]\s+/)
  const named = parts.length > 1
  const reversed = named && (appDownload || (related(parts[0], tagTitle) && related(parts.slice(1).join(' - '), tagArtist)))
  const fileTitle = (named ? reversed ? parts[0] : parts.slice(1).join(' - ') : basename).trim() || path.basename(filename)
  const fileArtist = named ? (reversed ? parts.slice(1).join(' - ') : parts[0]).trim() : ''
  const numericTag = /^\d+(?:\s*[/.-]\s*\d+)?$/.test(tagTitle) && !/^\d+$/.test(fileTitle)
  const conflictingTags = named && tagTitle && tagArtist && !related(fileTitle, tagTitle) && !related(fileArtist, tagArtist)
  const useFilename = source === 'filename' || (source === 'smart' && (numericTag || conflictingTags))
  return {
    title: useFilename ? fileTitle : tagTitle || fileTitle,
    artist: useFilename ? fileArtist || tagArtist || '未知艺术家' : tagArtist || fileArtist || '未知艺术家',
    ignoreAlbum: source === 'filename' || (source === 'smart' && Boolean(conflictingTags)),
    metadataWarning: source === 'smart' && (numericTag || conflictingTags)
      ? numericTag ? '文件内歌名是数字，已使用文件名。' : '文件标签与文件名不一致，已使用文件名；可在设置中更改名称来源。'
      : undefined,
  }
}
