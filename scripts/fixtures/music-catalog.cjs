// Shared public-catalog fixtures for unrelated regression suites; no live music-service calls.
module.exports = function catalogFixture(input, cover = '') {
  const url = String(input)
  if (url.includes('music.163.com/api/v6/playlist/detail')) {
    const prefix = url.includes('3779629') ? 'New' : 'Hot'
    const songs = Array.from({ length: 80 }, (_, i) => ({ id: (prefix === 'New' ? 1000 : 1) + i, name: `${prefix} Song ${i}`, ar: [{ name: 'QA Singer' }], al: { name: 'QA Album', picUrl: cover }, dt: 200000 }))
    return Response.json({ code: 200, playlist: { updateTime: Date.now(), tracks: songs } })
  }
  if (url.includes('fcg_v8_toplist_cp.fcg')) return Response.json({ code: 0, date: '2026-12-03', songlist: Array.from({ length: 80 }, (_, i) => ({ data: { songid: i + 1, songname: 'QQ Song ' + i, singer: [{ name: 'QA Singer' }], albumname: 'QA Album', interval: 200 } })) })
  if (url.includes('/soso/fcgi-bin/client_search_cp')) return Response.json({ code: 0, data: { song: { list: [] } } })
  if (url.includes('music.163.com/api/search/get')) return Response.json({ code: 200, result: { songs: [] } })
  return null
}
