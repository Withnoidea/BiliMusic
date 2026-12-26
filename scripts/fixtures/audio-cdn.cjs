// Exercise Chromium's real redirect handling using only the bundled silent fixture.
const { net } = require('electron')
const fs = require('node:fs')
const path = require('node:path')
const http = require('node:http')
const assert = require('node:assert/strict')

module.exports = async function startAudioCdn({ onRequest, flac } = {}) {
  const silent = fs.readFileSync(path.join(__dirname, '../../tests/fixtures/silence.m4a'))
  const requests = []
  const server = http.createServer((req, res) => {
    requests.push({ path: req.url, method: req.method, range: req.headers.range, cookie: req.headers.cookie,
      referer: req.headers.referer, accept: req.headers.accept })
    res.setHeader('Cache-Control', 'no-store')
    if (req.url === '/redirect') return res.writeHead(302, { Location: 'https://mirror.bilivideo.com/silent.m4a' }).end()
    if (req.url === '/blocked') return res.writeHead(302, { Location: 'https://untrusted.invalid/silent.m4a' }).end()
    if (req.url === '/unavailable') return res.writeHead(403).end()
    const isFlac = req.url.endsWith('.flac') && flac
    const bytes = isFlac ? fs.readFileSync(flac) : silent
    const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range)
    const start = Number(range?.[1] || 0)
    const end = Math.min(Number(range?.[2] || bytes.length - 1), bytes.length - 1)
    if (start > end) return res.writeHead(416).end()
    if (range) res.setHeader('Content-Range', `bytes ${start}-${end}/${bytes.length}`)
    res.writeHead(range ? 206 : 200, {
      'Accept-Ranges': 'bytes', 'Content-Length': end - start + 1, 'Content-Type': isFlac ? 'audio/flac' : 'audio/mp4',
    })
    res.end(bytes.subarray(start, end + 1))
  })
  await new Promise((resolve, reject) => server.once('error', reject).listen(0, '127.0.0.1', resolve))
  server.unref()
  const origin = 'http://127.0.0.1:' + server.address().port
  const request = net.request.bind(net)
  const attempts = []
  net.request = options => {
    const target = new URL(options.url)
    // Electron's net.fetch also delegates unrelated requests to net.request.
    if (!target.hostname.endsWith('.bilivideo.com') && target.hostname !== 'untrusted.invalid') return request(options)
    attempts.push(target.hostname)
    assert.ok(['test.bilivideo.com', 'mirror.bilivideo.com'].includes(target.hostname), 'unexpected audio host')
    assert.equal(options.redirect, 'manual')
    assert.equal(options.credentials, 'omit')
    onRequest?.(target.href)
    assert.equal(options.headers.Referer, 'https://www.bilibili.com')
    // Chromium blocks an HTTPS referrer on HTTP loopback. Map both origins together.
    const headers = { ...options.headers, Referer: origin + '/' }
    return request({ ...options, headers, url: origin + target.pathname + target.search })
  }
  return { origin, attempts, requests, silent }
}
