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
    private let session: URLSession
    private let decoder: JSONDecoder
    private var wbiCache: WbiKeys?

    private struct WbiKeys {
        let imgKey: String
        let subKey: String
        let fetchedAt: Date
    }

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 30
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.urlCache = nil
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

    func searchVideos(keyword: String, page: Int = 1, pageSize: Int = 20) async throws -> SearchPage<BiliSearchVideo> {
        let query = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return SearchPage(items: [], page: 1, totalPages: 1, totalResults: 0)
        }
        let safePage = max(1, page)
        let data: BiliSearchData<BiliSearchVideo> = try await payload(
            path: "/x/web-interface/wbi/search/type",
            params: [
                "search_type": "video",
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
        var cid = track.cid?.nilIfEmpty
        let bvid = track.bvid?.nilIfEmpty
        if cid == nil, let bvid {
            let detail = try await fetchVideoDetail(bvid: bvid)
            cid = detail.cid?.nonEmpty ?? detail.pages?.first?.cid?.nonEmpty
        }
        guard let cidValue = cid else {
            throw BiliError.noAudioStream
        }

        let playData: BiliPlayURLData
        do {
            if let bvid {
                playData = try await fetchPlayURL(bvid: bvid, cid: cidValue)
            } else if let aid = track.aid?.nilIfEmpty {
                playData = try await fetchPlayURL(aid: aid, cid: cidValue)
            } else {
                throw BiliError.noAudioStream
            }
        } catch {
            if let aid = track.aid?.nilIfEmpty, bvid != nil {
                playData = try await fetchPlayURL(aid: aid, cid: cidValue)
            } else {
                throw error
            }
        }

        let dash = playData.dash
        let streams = AudioStreamSelector.availableStreams(
            audio: dash?.audio,
            flac: dash?.flac?.audio,
            dolby: dash?.dolby?.audio
        )
        let selected = try AudioStreamSelector.select(streams: streams, quality: quality)
        guard let url = Formatters.normalizeHTTPS(selected.url) else {
            throw BiliError.noAudioStream
        }
        let backups = selected.backupURLs.compactMap { Formatters.normalizeHTTPS($0) }
        return ResolvedAudio(
            url: url,
            backupURLs: backups,
            headers: BiliHeaders.media,
            qualityLabel: selected.qualityLabel,
            isLosslessFallback: selected.isLosslessFallback,
            format: selected.format
        )
    }

    // MARK: - Request pipeline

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

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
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
        switch http.statusCode {
        case 412, 429:
            throw BiliError.rateLimited
        case 404:
            throw BiliError.notFound
        case 200..<300:
            break
        default:
            throw BiliError.server(http.statusCode, "请求失败（\(http.statusCode)）")
        }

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
