const { EventEmitter } = require('node:events')
const { Readable } = require('node:stream')

// ClientRequest emits 'redirect' instead of yielding a 3xx IncomingMessage.
module.exports = function electronRequest(route) {
  return options => {
    const controller = new AbortController()
    const request = new EventEmitter()
    let incoming
    request.abort = () => {
      if (controller.signal.aborted) return
      controller.abort()
      incoming?.destroy()
      request.emit('abort')
    }
    request.end = async () => {
      try {
        const response = await route(options.url, { ...options, signal: controller.signal })
        if (controller.signal.aborted) return
        if (response.status >= 300 && response.status < 400) {
          request.emit('redirect', response.status, options.method, response.headers.get('location'))
          return
        }
        incoming = response.body ? Readable.fromWeb(response.body) : Readable.from([])
        incoming.statusCode = response.status
        incoming.headers = Object.fromEntries(response.headers)
        request.emit('response', incoming)
      } catch (error) { request.emit('error', error) }
    }
    return request
  }
}
