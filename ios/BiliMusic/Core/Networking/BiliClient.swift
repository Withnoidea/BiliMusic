import Foundation

enum BiliHeaders {
    static let referer = "https://www.bilibili.com"
    static let origin = "https://www.bilibili.com"
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    static let all: [String: String] = [
        "Referer": referer,
        "Origin": origin,
        "User-Agent": userAgent,
        "Accept": "application/json, text/plain, */*"
    ]
    static let media: [String: String] = [
        "Referer": referer,
        "User-Agent": userAgent,
        "Accept": "*/*"
    ]
}

struct SearchPage<Item: Sendable>: Sendable {
    let items: [Item]
    let page: Int
    let totalPages: Int
    let totalResults: Int
}

actor BiliClient {
    private let baseURLString = "https://api.bilibili.com"
    private let passportURLString = "https://passport.bilibili.com"
    private let session: URLSession
    private let decoder: JSONDecoder
    private let cookieStore: CookieStoring
    private var wbiCache: WbiKeys?

    private struct WbiKeys {
        let imgKey: String
        let subKey: String
        let fetchedAt: Date
    }

    init(session: URLSession? = nil, cookieStore: CookieStoring = EmptyCookieStore()) {
        self.cookieStore = cookieStore
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 30
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.urlCache = nil
            configuration.httpShouldSetCookies = false
            configuration.httpCookieStorage = nil
            configuration.httpCookieAcceptPolicy = .never
            self.session = URLSession(configuration: configuration)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder
    }

    // MARK: - Public API

    func fetchNav() async throws -> BiliNavInfo {
        let envelope: BiliEnvelope<BiliNavData> = try await requestEnvelope(
            path: "/x/web-interface/nav",
            allowNonZeroCode: true
        )
        guard let data = envelope.data, let wbi = data.wbiImg else {
            throw BiliError.decoding("无法获取签名密钥")
        }
        let imgKey = WBISigner.key(fromURL: wbi.imgUrl ?? "")
        let subKey = WBISigner.key(fromURL: wbi.subUrl ?? "")
        guard !imgKey.isEmpty, !subKey.isEmpty else {
            throw BiliError.decoding("签名密钥无效")
        }
        return BiliNavInfo(
            isLogin: data.isLogin ?? false,
            mid: data.mid?.intValue,
            uname: data.uname ?? "",
            face: Formatters.normalizeCoverURL(data.face),
            imgKey: imgKey,
            subKey: subKey
        )
    }

    // MARK: - Login

    func generateQrCode() async throws -> QRCodeLoginInfo {
        guard let url = passportURL(path: "/x/passport-login/web/qrcode/generate") else {
            throw BiliError.decoding("无法生成二维码请求")
        }
        let (data, _) = try await performPassportRequest(url: url, timeout: 15, followRedirects: true)
        let envelope: BiliEnvelope<BiliQrGenerateData> = try decodeEnvelope(data)
        try validate(code: envelope.code, message: envelope.message)
        guard let info = envelope.data,
              let link = info.url?.nilIfEmpty,
              let key = info.qrcodeKey?.nilIfEmpty else {
            throw BiliError.decoding("二维码生成失败，请稍后重试")
        }
        return QRCodeLoginInfo(url: link, key: key)
    }

    func pollQrCode(qrcodeKey: String) async throws -> QRCodePollOutcome {
        let key = qrcodeKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.count <= 512 else {
            throw BiliError.decoding("无效的二维码")
        }
        guard let url = passportURL(
            path: "/x/passport-login/web/qrcode/poll",
            params: ["qrcode_key": key]
        ) else {
            throw BiliError.decoding("无法生成扫码状态请求")
        }
        let (data, response) = try await performPassportRequest(url: url, timeout: 15, followRedirects: false)
        let envelope: BiliQrPollEnvelope
        do {
            envelope = try decoder.decode(BiliQrPollEnvelope.self, from: data)
        } catch {
            throw BiliError.decoding("扫码状态响应无效，请重试")
        }
        if let outerCode = envelope.code, outerCode != 0 {
            try validate(code: outerCode, message: envelope.message)
        }
        let innerCode = envelope.code == 0 ? (envelope.data?.code ?? -1) : -1
        let message = envelope.data?.message?.nilIfEmpty ?? envelope.message?.nilIfEmpty ?? ""
        let status: QRCodePollStatus
        switch innerCode {
        case 86101, 86100:
            status = .waiting
        case 86090:
            status = .scanned
        case 86038:
            status = .expired
        case 0:
            status = .confirmed
        default:
            status = .failed
        }
        return QRCodePollOutcome(
            status: status,
            message: message,
            loginURL: envelope.data?.url,
            setCookieHeaders: extractSetCookieHeaders(from: response)
        )
    }

    func fetchLoginStatus() async throws -> BiliLoginStatus {
        guard let cookieHeader = cookieStore.cookieHeader(for: "api.bilibili.com"),
              cookieHeader.contains("SESSDATA="),
              cookieHeader.contains("DedeUserID=") else {
            return .loggedOut
        }
        let envelope: BiliEnvelope<BiliNavData> = try await requestEnvelope(
            path: "/x/web-interface/nav",
            allowNonZeroCode: true
        )
        if envelope.code == -101 {
            return .loggedOut
        }
        if envelope.code != 0 {
            try validate(code: envelope.code, message: envelope.message)
        }
        guard let data = envelope.data, data.isLogin == true else {
            return .loggedOut
        }
        let uid = data.mid?.value ?? ""
        guard !uid.isEmpty else {
            return .loggedOut
        }
        return BiliLoginStatus(
            isLoggedIn: true,
            uid: uid,
            uname: data.uname ?? "",
            face: Formatters.normalizeCoverURL(data.face)
        )
    }

    func fetchComprehensiveRank(ps: Int = 30) async throws -> [BiliMusicCenterItem] {
        let data: BiliMusicCenterListData = try await payload(
            path: "/x/centralization/interface/music/comprehensive/web/rank",
            params: ["pn": "1", "ps": String(max(1, ps))]
        )
        return data.list ?? []
    }

    func fetchNewMusic() async throws -> [BiliMusicCenterItem] {
        let data: BiliMusicCenterListData = try await payload(
            path: "/x/centralization/interface/new/music"
        )
        return data.list ?? []
    }

    func fetchRecommendVideos(seed: Int, ps: Int = 30) async throws -> [BiliRecommendVideo] {
        let safeSeed = max(1, seed)
        let data: BiliRecommendData = try await payload(
            path: "/x/web-interface/index/top/rcmd",
            params: [
                "ps": String(min(50, max(1, ps))),
                "fresh_type": "3",
                "fresh_idx": String(safeSeed),
                "fresh_idx_1h": String(safeSeed),
                "feed_version": "V8"
            ]
        )
        return data.item ?? []
    }

    func fetchMusicRanking(source: MusicRankingSource, page: Int = 1, pageSize: Int = 20) async throws -> [BiliRankingItem] {
        let safePage = max(1, page)
        let safeSize = min(50, max(1, pageSize))
        if source == .latest {
            let data: BiliNewListData = try await payload(
                path: "/x/web-interface/newlist",
                params: ["rid": "3", "pn": String(safePage), "ps": String(safeSize)]
            )
            return data.archives ?? []
        }
        let data: BiliRankingRegionData = try await payload(
            path: "/x/web-interface/ranking/region",
            params: [
                "rid": source == .original ? "28" : "3",
                "day": "3",
                "original": source == .original ? "1" : "0"
            ]
        )
        let start = (safePage - 1) * safeSize
        guard start < data.items.count else { return [] }
        return Array(data.items.dropFirst(start).prefix(safeSize))
    }

    func searchVideos(
        keyword: String,
        page: Int = 1,
        pageSize: Int = 20,
        tids: Int? = nil,
        order: String? = nil,
        duration: Int? = nil
    ) async throws -> SearchPage<BiliSearchVideo> {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return SearchPage(items: [], page: 1, totalPages: 1, totalResults: 0)
        }
        let safePage = max(1, page)
        var params: [String: String] = [
            "search_type": "video",
            "keyword": query,
            "page": String(safePage),
            "page_size": String(min(50, max(1, pageSize)))
        ]
        if let tids {
            params["tids"] = String(tids)
        }
        if let order, !order.isEmpty {
            params["order"] = order
        }
        if let duration {
            params["duration"] = String(duration)
        }
        let data: BiliSearchData<BiliSearchVideo> = try await payload(
            path: "/x/web-interface/wbi/search/type",
            params: params,
            signed: true
        )
        return SearchPage(
            items: data.result ?? [],
            page: safePage,
            totalPages: max(1, data.numPages?.intValue ?? 1),
            totalResults: data.numResults?.intValue ?? 0
        )
    }

    func searchUsers(keyword: String, page: Int = 1, pageSize: Int = 20) async throws -> SearchPage<BiliSearchUser> {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return SearchPage(items: [], page: 1, totalPages: 1, totalResults: 0)
        }
        let safePage = max(1, page)
        let data: BiliSearchData<BiliSearchUser> = try await payload(
            path: "/x/web-interface/wbi/search/type",
            params: [
                "search_type": "bili_user",
                "keyword": query,
                "page": String(safePage),
                "page_size": String(min(50, max(1, pageSize)))
            ],
            signed: true
        )
        return SearchPage(
            items: data.result ?? [],
            page: safePage,
            totalPages: max(1, data.numPages?.intValue ?? 1),
            totalResults: data.numResults?.intValue ?? 0
        )
    }

    func fetchVideoDetail(bvid: String) async throws -> BiliVideoDetailData {
        try await payload(path: "/x/web-interface/view", params: ["bvid": bvid])
    }

    func fetchVideoDuration(bvid: String) async throws -> Double {
        let detail = try await fetchVideoDetail(bvid: bvid)
        let top = Formatters.parseDuration(detail.duration?.value)
        if top > 0 {
            return top
        }
        return Formatters.parseDuration(detail.pages?.first?.duration?.value)
    }

    func fetchPlayURL(bvid: String, cid: String) async throws -> BiliPlayURLData {
        try await payload(
            path: "/x/player/playurl",
            params: [
                "bvid": bvid,
                "cid": cid,
                "qn": "0",
                "fnver": "0",
                "fnval": "16",
                "fourk": "1"
            ]
        )
    }

    func fetchPlayURL(aid: String, cid: String) async throws -> BiliPlayURLData {
        try await payload(
            path: "/x/player/playurl",
            params: [
                "avid": aid,
                "cid": cid,
                "qn": "0",
                "fnver": "0",
                "fnval": "16",
                "fourk": "1"
            ]
        )
    }

    func resolveAudio(track: Track, quality: AudioQuality) async throws -> ResolvedAudio {
        guard let first = try await resolveAudioCandidates(track: track, quality: quality).first else {
            throw BiliError.noAudioStream
        }
        return first
    }

    /// Resolves the authoritative cid via `view` first, then returns the preferred
    /// stream followed by fallback qualities (AAC alternatives in particular).
    func resolveAudioCandidates(track: Track, quality: AudioQuality) async throws -> [ResolvedAudio] {
        let bvid = track.bvid?.nilIfEmpty
        let fallbackAid = track.aid?.nilIfEmpty
        var cid = track.cid?.nilIfEmpty

        if let bvid {
            do {
                let detail = try await fetchVideoDetail(bvid: bvid)
                if let detailCID = detail.cid?.nonEmpty ?? detail.pages?.first?.cid?.nonEmpty {
                    cid = detailCID
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // The cached/top-level cid is only a fallback when `view` is unavailable.
                if cid == nil {
                    throw error
                }
            }
        }
        guard let cidValue = cid else {
            throw BiliError.noAudioStream
        }

        var playData: BiliPlayURLData
        var usedAidFallback = false
        do {
            if let bvid {
                playData = try await fetchPlayURL(bvid: bvid, cid: cidValue)
            } else if let aid = fallbackAid {
                playData = try await fetchPlayURL(aid: aid, cid: cidValue)
                usedAidFallback = true
            } else {
                throw BiliError.noAudioStream
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard let aid = fallbackAid, bvid != nil else {
                throw error
            }
            playData = try await fetchPlayURL(aid: aid, cid: cidValue)
            usedAidFallback = true
        }

        if !usedAidFallback, let aid = fallbackAid, bvid != nil,
           availableStreams(from: playData).isEmpty {
            do {
                playData = try await fetchPlayURL(aid: aid, cid: cidValue)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Keep the empty response; the error below becomes noAudioStream.
            }
        }

        let streams = availableStreams(from: playData)
        let selected = try AudioStreamSelector.orderedCandidates(streams: streams, quality: quality)
        let resolved = selected.compactMap { item -> ResolvedAudio? in
            guard let url = Formatters.normalizeHTTPS(item.url) else { return nil }
            let backups = item.backupURLs.compactMap { Formatters.normalizeHTTPS($0) }
            return ResolvedAudio(
                url: url,
                backupURLs: backups,
                headers: BiliHeaders.media,
                qualityLabel: item.qualityLabel,
                isLosslessFallback: item.isLosslessFallback,
                format: item.format
            )
        }
        guard !resolved.isEmpty else {
            throw BiliError.noAudioStream
        }
        return resolved
    }

    private func availableStreams(from data: BiliPlayURLData) -> [AudioStream] {
        AudioStreamSelector.availableStreams(
            audio: data.dash?.audio,
            flac: data.dash?.flac?.audio,
            dolby: data.dash?.dolby?.audio
        )
    }

    // MARK: - Request pipeline

    private func passportURL(path: String, params: [String: String] = [:]) -> URL? {
        let query = params.keys.sorted().map { key in
            "\(WBISigner.encodeURIComponent(key))=\(WBISigner.encodeURIComponent(params[key] ?? ""))"
        }.joined(separator: "&")
        return URL(string: passportURLString + path + (query.isEmpty ? "" : "?" + query))
    }

    private func performPassportRequest(
        url: URL,
        timeout: TimeInterval,
        followRedirects: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        for (key, value) in BiliHeaders.all {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("https://passport.bilibili.com/login", forHTTPHeaderField: "Referer")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            if followRedirects {
                (data, response) = try await session.data(for: request)
            } else {
                (data, response) = try await session.data(
                    for: request,
                    delegate: NoRedirectURLSessionDelegate()
                )
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw BiliError.network
        }
        guard let http = response as? HTTPURLResponse else {
            throw BiliError.network
        }
        try validateHTTPStatus(http.statusCode)
        return (data, http)
    }

    private func decodeEnvelope<T: Decodable & Sendable>(_ data: Data) throws -> BiliEnvelope<T> {
        do {
            return try decoder.decode(BiliEnvelope<T>.self, from: data)
        } catch {
            throw BiliError.decoding("返回数据格式异常")
        }
    }

    private func extractSetCookieHeaders(from response: HTTPURLResponse) -> [String] {
        var values: [String] = []
        for (key, value) in response.allHeaderFields {
            if let keyString = key as? String, keyString.caseInsensitiveCompare("Set-Cookie") == .orderedSame {
                if let text = value as? String {
                    values.append(text)
                }
            }
        }
        if values.isEmpty, let single = response.value(forHTTPHeaderField: "Set-Cookie") {
            values.append(single)
        }
        return values
    }

    private func validateHTTPStatus(_ statusCode: Int) throws {
        switch statusCode {
        case 412, 429:
            throw BiliError.rateLimited
        case 404:
            throw BiliError.notFound
        case 200..<300:
            return
        default:
            throw BiliError.server(statusCode, "请求失败（\(statusCode)）")
        }
    }

    private func wbiKeys() async throws -> WbiKeys {
        if let cached = wbiCache, Date().timeIntervalSince(cached.fetchedAt) < 6 * 3600 {
            return cached
        }
        let nav = try await fetchNav()
        let keys = WbiKeys(imgKey: nav.imgKey, subKey: nav.subKey, fetchedAt: Date())
        wbiCache = keys
        return keys
    }

    private func makeURL(path: String, params: [String: String], signed: Bool) async throws -> URL {
        let query: String
        if signed {
            let keys = try await wbiKeys()
            query = WBISigner.signedQuery(
                params: params,
                imgKey: keys.imgKey,
                subKey: keys.subKey,
                now: Date()
            )
        } else {
            query = params.keys.sorted().map { key in
                "\(WBISigner.encodeURIComponent(key))=\(WBISigner.encodeURIComponent(params[key] ?? ""))"
            }.joined(separator: "&")
        }
        let address = baseURLString + path + (query.isEmpty ? "" : "?" + query)
        guard let url = URL(string: address) else {
            throw BiliError.decoding("无法生成请求地址")
        }
        return url
    }

    private func payload<T: Decodable & Sendable>(
        path: String,
        params: [String: String] = [:],
        signed: Bool = false
    ) async throws -> T {
        let envelope: BiliEnvelope<T> = try await requestEnvelope(
            path: path,
            params: params,
            signed: signed
        )
        guard let data = envelope.data else {
            throw BiliError.decoding("返回数据为空")
        }
        return data
    }

    private func requestEnvelope<T: Decodable & Sendable>(
        path: String,
        params: [String: String] = [:],
        signed: Bool = false,
        allowNonZeroCode: Bool = false
    ) async throws -> BiliEnvelope<T> {
        let url = try await makeURL(path: path, params: params, signed: signed)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        for (key, value) in BiliHeaders.all {
            request.setValue(value, forHTTPHeaderField: key)
        }
        let cookieHeader = url.host?.lowercased() == "api.bilibili.com"
            ? cookieStore.cookieHeader(for: "api.bilibili.com")
            : nil
        if let cookieHeader {
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        }

        let data: Data
        let response: URLResponse
        do {
            if cookieHeader != nil {
                (data, response) = try await session.data(for: request, delegate: ApiRedirectDelegate())
            } else {
                (data, response) = try await session.data(for: request)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw BiliError.network
        }

        guard let http = response as? HTTPURLResponse else {
            throw BiliError.network
        }
        try validateHTTPStatus(http.statusCode)

        let envelope: BiliEnvelope<T>
        do {
            envelope = try decoder.decode(BiliEnvelope<T>.self, from: data)
        } catch {
            throw BiliError.decoding("返回数据格式异常")
        }
        if !allowNonZeroCode {
            try validate(code: envelope.code, message: envelope.message)
        }
        return envelope
    }

    private func validate(code: Int, message: String?) throws {
        switch code {
        case 0:
            return
        case -101:
            throw BiliError.notLoggedIn
        case -352:
            throw BiliError.riskControl
        case -404:
            throw BiliError.notFound
        default:
            throw BiliError.server(code, message ?? "")
        }
    }
}

private final class NoRedirectURLSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// Keeps API credentials scoped to api.bilibili.com when a redirect is followed.
private final class ApiRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var updated = request
        let isAPIHost = updated.url?.host?.lowercased() == "api.bilibili.com"
        if !isAPIHost {
            updated.setValue(nil, forHTTPHeaderField: "Cookie")
        }
        for (key, value) in BiliHeaders.all {
            updated.setValue(value, forHTTPHeaderField: key)
        }
        completionHandler(updated)
    }
}
