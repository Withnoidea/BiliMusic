import Foundation
import AVFoundation
import UniformTypeIdentifiers

enum MediaLoaderLogic {
    static let scheme = "bilimusic-media"
    static let maxRedirects = 5
    static let allowedDomains = ["bilivideo.com", "bilivideo.cn", "akamaized.net"]
    static let allowedPorts: Set<Int> = [80, 443, 8082, 4483]

    static func customURL(for upstream: URL, id: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "stream"
        let rawExt = upstream.pathExtension.lowercased()
        let ext = rawExt.allSatisfy({ $0.isLetter || $0.isNumber }) && !rawExt.isEmpty ? rawExt : "m4s"
        components.path = "/\(id)/audio.\(ext)"
        return components.url
    }

    static func loaderID(from url: URL) -> String? {
        guard url.scheme == scheme else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let first = parts.first, !first.isEmpty else { return nil }
        return first
    }

    static func isAllowedHost(_ host: String?) -> Bool {
        guard let raw = host?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return false
        }
        let hostname = raw.hasSuffix(".") ? String(raw.dropLast()) : raw
        return allowedDomains.contains { domain in
            hostname == domain || hostname.hasSuffix("." + domain)
        }
    }

    /// Validates an upstream CDN URL and upgrades plain HTTP to HTTPS.
    static func sanitizedUpstream(_ url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host,
              isAllowedHost(host),
              components.user == nil,
              components.password == nil else {
            return nil
        }
        if let port = components.port, !allowedPorts.contains(port) {
            return nil
        }
        if scheme == "http" {
            components.scheme = "https"
            if components.port == 80 {
                components.port = nil
            }
        }
        return components.url
    }

    static func redirectURL(from url: URL?, hop: Int) -> URL? {
        guard hop > 0, hop <= maxRedirects else { return nil }
        guard let url else { return nil }
        return sanitizedUpstream(url)
    }

    static func rangeHeader(offset: Int64, length: Int, requestsAllToEnd: Bool) -> String {
        let start = max(0, offset)
        if requestsAllToEnd || length <= 0 || length >= Int.max / 2 {
            return "bytes=\(start)-"
        }
        let end = start + Int64(length) - 1
        return "bytes=\(start)-\(end)"
    }

    static func parseContentRange(_ header: String?) -> (start: Int64, end: Int64, total: Int64?)? {
        guard let header else { return nil }
        let cleaned = header.lowercased().replacingOccurrences(of: "bytes", with: "")
        let parts = cleaned.split(separator: "/", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let ranges = parts[0].trimmingCharacters(in: .whitespaces).split(separator: "-", maxSplits: 1)
        guard ranges.count == 2,
              let start = Int64(ranges[0].trimmingCharacters(in: .whitespaces)),
              let end = Int64(ranges[1].trimmingCharacters(in: .whitespaces)) else {
            return nil
        }
        let totalText = parts[1].trimmingCharacters(in: .whitespaces)
        let total = totalText == "*" ? nil : Int64(totalText)
        return (start, end, total)
    }

    static func parseContentRangeTotal(_ header: String?) -> Int64? {
        parseContentRange(header)?.total
    }

    static func contentTypeUTI(mimeType: String?, fileExtension: String) -> String {
        let mime = (mimeType ?? "")
            .split(separator: ";", maxSplits: 1)
            .first
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() } ?? ""
        if !mime.isEmpty, let type = UTType(mimeType: mime), !type.identifier.hasPrefix("dyn.") {
            return type.identifier
        }
        let ext = fileExtension.lowercased()
        if !ext.isEmpty, let type = UTType(filenameExtension: ext), !type.identifier.hasPrefix("dyn.") {
            return type.identifier
        }
        if mime.hasPrefix("audio/") {
            return UTType.audio.identifier
        }
        return UTType.data.identifier
    }
}

/// Loads protected CDN audio for AVPlayer through AVAssetResourceLoader.
/// AVPlayer sees `bilimusic-media://`, while this loader performs ordinary URLSession
/// requests with Referer/User-Agent headers and byte ranges. Cookies are never sent.
final class MediaResourceLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate, @unchecked Sendable {
    let resourceURL: URL
    let queue: DispatchQueue

    private let upstreamURL: URL
    private let upstreamID: String
    private let mediaHeaders: [String: String]
    private let operationQueue: OperationQueue

    private final class LoadingState {
        let request: AVAssetResourceLoadingRequest
        var finished = false
        var cancelled = false

        init(request: AVAssetResourceLoadingRequest) {
            self.request = request
        }
    }

    private final class TaskRecord {
        enum Purpose {
            case contentInfo
            case data
        }

        let purpose: Purpose
        let state: LoadingState
        var isFallback = false
        var task: URLSessionDataTask?
        var redirects = 0
        var ignored = false
        var responded = false
        var statusCode: Int?
        var offset: Int64 = 0
        var remaining = Int.max
        var bytesToSkip: Int64 = 0
        var rangeHeader: String?

        init(purpose: Purpose, state: LoadingState) {
            self.purpose = purpose
            self.state = state
        }
    }

    private var recordsByTask: [Int: TaskRecord] = [:]
    private var recordsByRequest: [ObjectIdentifier: TaskRecord] = [:]

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration, delegate: self, delegateQueue: operationQueue)
    }()

    init?(upstreamURL: URL, headers: [String: String]) {
        guard let safeURL = MediaLoaderLogic.sanitizedUpstream(upstreamURL) else {
            return nil
        }
        let id = UUID().uuidString
        guard let custom = MediaLoaderLogic.customURL(for: safeURL, id: id) else {
            return nil
        }
        let stateQueue = DispatchQueue(label: "BiliMusic.MediaResourceLoader")
        let opQueue = OperationQueue()
        opQueue.maxConcurrentOperationCount = 1
        opQueue.underlyingQueue = stateQueue
        opQueue.name = "BiliMusic.MediaResourceLoader"

        self.resourceURL = custom
        self.queue = stateQueue
        self.operationQueue = opQueue
        self.upstreamURL = safeURL
        self.upstreamID = id
        var cleaned: [String: String] = [:]
        for (key, value) in headers {
            let lowered = key.lowercased()
            if lowered == "cookie" || lowered == "range" || lowered == "accept-encoding" {
                continue
            }
            cleaned[key] = value
        }
        if cleaned["Accept"] == nil {
            cleaned["Accept"] = "audio/*,*/*;q=0.8"
        }
        self.mediaHeaders = cleaned
        super.init()
    }

    func invalidate() {
        queue.async { [weak self] in
            guard let self else { return }
            for record in self.recordsByTask.values {
                record.ignored = true
                record.state.cancelled = true
                record.task?.cancel()
            }
            self.recordsByTask.removeAll()
            self.recordsByRequest.removeAll()
            self.session.invalidateAndCancel()
        }
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest
    ) -> Bool {
        guard let requestURL = loadingRequest.request.url,
              let id = MediaLoaderLogic.loaderID(from: requestURL),
              id == upstreamID else {
            let error = NSError(domain: "MediaResourceLoader", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "无法识别的音频资源地址"
            ])
            loadingRequest.finishLoading(with: error)
            return false
        }
        let state = LoadingState(request: loadingRequest)
        if loadingRequest.contentInformationRequest != nil {
            startContentInfo(state: state, fallback: false)
        } else if loadingRequest.dataRequest != nil {
            startDataTask(state: state)
        } else {
            finish(state, error: nil)
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        let key = ObjectIdentifier(loadingRequest)
        guard let record = recordsByRequest[key] else { return }
        let state = record.state
        state.cancelled = true
        state.finished = true
        record.ignored = true
        record.task?.cancel()
        cleanupRecords(for: state)
        DiagnosticsLog.shared.info("AVPlayer 取消了媒体数据请求")
    }

    // MARK: - Loading pipeline

    private func startContentInfo(state: LoadingState, fallback: Bool) {
        guard !state.finished, !state.cancelled else { return }
        guard state.request.contentInformationRequest != nil else {
            startDataTask(state: state)
            return
        }
        var request = URLRequest(url: upstreamURL)
        request.httpMethod = fallback ? "GET" : "HEAD"
        request.timeoutInterval = 15
        applyHeaders(to: &request)
        if fallback {
            request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        }
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

        let record = TaskRecord(purpose: .contentInfo, state: state)
        record.isFallback = fallback
        let task = session.dataTask(with: request)
        record.task = task
        register(record, task: task)
        task.resume()
        DiagnosticsLog.shared.info("媒体加载：请求音频信息（\(fallback ? "GET Range" : "HEAD")，主机 \(upstreamURL.host ?? "unknown")）")
    }

    private func startDataTask(state: LoadingState) {
        guard !state.finished, !state.cancelled, let dataRequest = state.request.dataRequest else {
            if !state.finished {
                finish(state, error: nil)
            }
            return
        }
        let offset = max(0, dataRequest.requestedOffset)
        let requestsAll = dataRequest.requestsAllDataToEndOfResource
        let length = dataRequest.requestedLength
        let range = MediaLoaderLogic.rangeHeader(offset: offset, length: length, requestsAllToEnd: requestsAll)

        var request = URLRequest(url: upstreamURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        applyHeaders(to: &request)
        request.setValue(range, forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

        let record = TaskRecord(purpose: .data, state: state)
        record.offset = offset
        record.remaining = requestsAll || length <= 0 ? Int.max : length
        record.rangeHeader = range
        let task = session.dataTask(with: request)
        record.task = task
        register(record, task: task)
        task.resume()
    }

    private func applyHeaders(to request: inout URLRequest) {
        for (key, value) in mediaHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }
    }

    private func register(_ record: TaskRecord, task: URLSessionDataTask) {
        recordsByTask[task.taskIdentifier] = record
        recordsByRequest[ObjectIdentifier(record.state.request)] = record
    }

    private func unregisterTask(_ record: TaskRecord) {
        if let task = record.task, recordsByTask[task.taskIdentifier] === record {
            recordsByTask[task.taskIdentifier] = nil
        }
    }

    private func cleanupRecords(for state: LoadingState) {
        let key = ObjectIdentifier(state.request)
        if let record = recordsByRequest[key], record.state === state {
            recordsByRequest[key] = nil
        }
        recordsByTask = recordsByTask.filter { $0.value.state !== state }
    }

    private func finish(_ state: LoadingState, error: Error?) {
        guard !state.finished else { return }
        state.finished = true
        cleanupRecords(for: state)
        guard !state.cancelled else { return }
        if let error {
            state.request.finishLoading(with: error)
        } else {
            state.request.finishLoading()
        }
    }

    private func fail(_ state: LoadingState, message: String, record: TaskRecord?) {
        DiagnosticsLog.shared.error("媒体加载失败：\(message)")
        let error = NSError(domain: "MediaResourceLoader", code: record?.statusCode ?? -2, userInfo: [
            NSLocalizedDescriptionKey: message
        ])
        if let record {
            record.ignored = true
            record.task?.cancel()
            unregisterTask(record)
        }
        finish(state, error: error)
    }

    private func parsedContentInfo(from response: URLResponse) -> (type: String, length: Int64)? {
        guard let http = response as? HTTPURLResponse else { return nil }
        let status = http.statusCode
        guard status == 200 || status == 206 else { return nil }
        let contentRange = MediaLoaderLogic.parseContentRange(http.value(forHTTPHeaderField: "Content-Range"))
        var total: Int64?
        if status == 206 {
            total = contentRange?.total
        } else {
            let expected = http.expectedContentLength
            total = expected > 0 ? expected : contentRange?.total
        }
        guard let length = total, length > 0 else { return nil }
        let mime = http.mimeType ?? http.value(forHTTPHeaderField: "Content-Type")
        guard let mime, !mime.isEmpty else { return nil }
        let type = MediaLoaderLogic.contentTypeUTI(mimeType: mime, fileExtension: upstreamURL.pathExtension)
        return (type, length)
    }

    // MARK: - URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let record = recordsByTask[dataTask.taskIdentifier] else {
            completionHandler(.cancel)
            return
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        record.statusCode = status
        record.responded = true

        switch record.purpose {
        case .contentInfo:
            if let info = parsedContentInfo(from: response) {
                completionHandler(.allow)
                guard let information = record.state.request.contentInformationRequest else {
                    fail(record.state, message: "音频信息请求缺失", record: record)
                    return
                }
                information.contentType = info.type
                information.contentLength = info.length
                information.isByteRangeAccessSupported = true
                record.ignored = true
                record.task?.cancel()
                unregisterTask(record)
                DiagnosticsLog.shared.info("媒体信息：\(info.type)，\(info.length) 字节，HTTP \(status)")
                if record.state.request.dataRequest != nil {
                    startDataTask(state: record.state)
                } else {
                    finish(record.state, error: nil)
                }
                return
            }
            if !record.isFallback {
                completionHandler(.cancel)
                record.ignored = true
                record.task?.cancel()
                unregisterTask(record)
                recordsByRequest.removeValue(forKey: ObjectIdentifier(record.state.request))
                startContentInfo(state: record.state, fallback: true)
            } else {
                completionHandler(.cancel)
                fail(record.state, message: "无法获取音频资源信息（HTTP \(status)）", record: record)
            }

        case .data:
            guard status == 200 || status == 206 else {
                completionHandler(.cancel)
                fail(record.state, message: "音频 CDN 返回 HTTP \(status)", record: record)
                return
            }
            if status == 200, record.offset > 0 {
                record.bytesToSkip = record.offset
            } else if status == 206,
                      let range = MediaLoaderLogic.parseContentRange((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range")),
                      range.start < record.offset {
                record.bytesToSkip = record.offset - range.start
            }
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let record = recordsByTask[dataTask.taskIdentifier],
              record.purpose == .data,
              !record.ignored,
              !record.state.finished,
              !record.state.cancelled else {
            return
        }
        var payload = data
        if record.bytesToSkip > 0 {
            let skip = Int(min(record.bytesToSkip, Int64(payload.count)))
            payload = payload.dropFirst(skip)
            record.bytesToSkip -= Int64(skip)
        }
        guard !payload.isEmpty else { return }
        let take = record.remaining == Int.max ? payload.count : min(record.remaining, payload.count)
        guard take > 0 else { return }
        let chunk = Data(payload.prefix(take))
        record.state.request.dataRequest?.respond(with: chunk)
        if record.remaining != Int.max {
            record.remaining -= take
            if record.remaining <= 0 {
                let task = record.task
                task?.cancel()
                finish(record.state, error: nil)
            }
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let record = recordsByTask[task.taskIdentifier] else { return }
        unregisterTask(record)
        let state = record.state
        guard !record.ignored, !state.finished, !state.cancelled else { return }

        if record.purpose == .contentInfo {
            if !record.isFallback {
                recordsByRequest.removeValue(forKey: ObjectIdentifier(state.request))
                if let error, (error as? URLError)?.code == .cancelled {
                    startContentInfo(state: state, fallback: true)
                } else {
                    startContentInfo(state: state, fallback: true)
                }
            } else {
                let detail = error?.localizedDescription ?? "HTTP \(record.statusCode ?? 0)"
                fail(state, message: "无法获取音频资源信息（\(detail)）", record: record)
            }
            return
        }

        if let error {
            if (error as? URLError)?.code == .cancelled {
                fail(state, message: "音频数据请求已取消", record: record)
            } else {
                fail(state, message: "音频数据加载失败：\(error.localizedDescription)", record: record)
            }
        } else if record.statusCode == nil {
            fail(state, message: "音频数据响应为空", record: record)
        } else {
            finish(state, error: nil)
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let record = recordsByTask[task.taskIdentifier] else {
            completionHandler(nil)
            return
        }
        let nextHop = record.redirects + 1
        guard let allowedURL = MediaLoaderLogic.redirectURL(from: request.url, hop: nextHop) else {
            DiagnosticsLog.shared.error("媒体加载：拒绝重定向（主机 \(request.url?.host ?? "unknown")，第 \(nextHop) 跳）")
            completionHandler(nil)
            return
        }
        record.redirects = nextHop
        var redirected = URLRequest(url: allowedURL)
        redirected.httpMethod = request.httpMethod
        redirected.timeoutInterval = request.timeoutInterval > 0 ? request.timeoutInterval : 30
        applyHeaders(to: &redirected)
        redirected.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if let range = record.rangeHeader {
            redirected.setValue(range, forHTTPHeaderField: "Range")
        }
        completionHandler(redirected)
    }
}
