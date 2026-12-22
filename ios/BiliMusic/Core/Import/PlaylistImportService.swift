import Foundation

typealias PlaylistVideoSearch = @Sendable (String) async throws -> [BiliSearchVideo]

actor PlaylistImportService {
    private static let chromeUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
    private static let neteaseHeaders: [String: String] = [
        "Referer": "https://music.163.com",
        "User-Agent": chromeUA,
        "Accept": "application/json, text/plain, */*"
    ]
    private static let qqBrowserHeaders: [String: String] = [
        "User-Agent": chromeUA,
        "Referer": "https://y.qq.com/",
        "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        "Accept-Language": "zh-CN,zh;q=0.9"
    ]
    private static let qqAPIHeaders: [String: String] = [
        "User-Agent": chromeUA,
        "Referer": "https://y.qq.com/",
        "Accept-Language": "zh-CN,zh;q=0.9"
    ]

    private let client: BiliClient
    private let externalSession: URLSession
    private let searchProvider: PlaylistVideoSearch?
    private let decoder: JSONDecoder

    private var paused = false
    private var cancelled = false
    private var resumeWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        client: BiliClient,
        externalSession: URLSession? = nil,
        searchProvider: PlaylistVideoSearch? = nil
    ) {
        self.client = client
        self.searchProvider = searchProvider
        if let externalSession {
            self.externalSession = externalSession
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false
            configuration.httpCookieStorage = nil
            configuration.httpCookieAcceptPolicy = .never
            configuration.urlCache = nil
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 40
            self.externalSession = URLSession(configuration: configuration)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder
    }

    // MARK: - Pause / cancel

    func pause() {
        paused = true
    }

    func resume() {
        paused = false
        resumeAllWaiters()
    }

    func cancelMatching() {
        cancelled = true
        paused = false
        resumeAllWaiters()
    }

    private func resumeAllWaiters() {
        let waiters = resumeWaiters
        resumeWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func waitWhilePaused() async -> Bool {
        while paused && !cancelled && !Task.isCancelled {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                resumeWaiters.append(continuation)
            }
        }
        return !(cancelled || Task.isCancelled)
    }

    // MARK: - Fetching external playlists

    func fetchPlaylist(link: PlaylistImportLink) async throws -> ExternalPlaylist {
        switch link.source {
        case .netease:
            guard isNumeric(link.identifier) else { throw PlaylistImportError.invalidLink }
            return try await fetchNeteasePlaylist(id: link.identifier)
        case .qq:
            let id = isNumeric(link.identifier) ? link.identifier : try await resolveQQShareKey(link.identifier)
            return try await fetchQQPlaylist(id: id)
        }
    }

    private func fetchNeteasePlaylist(id: String) async throws -> ExternalPlaylist {
        guard let detailURL = URL(string: "https://music.163.com/api/v6/playlist/detail?id=\(id)&n=1000") else {
            throw PlaylistImportError.invalidLink
        }
        let detailData = try await externalFetch(url: detailURL, method: "GET", headers: Self.neteaseHeaders, body: nil)
        let detail: NeteasePlaylistDetailResponse
        do {
            detail = try decoder.decode(NeteasePlaylistDetailResponse.self, from: detailData)
        } catch {
            throw PlaylistImportError.fetch("网易云歌单解析失败：无法解析响应")
        }
        if let code = detail.code, code != 200 {
            throw PlaylistImportError.fetch("网易云歌单获取失败：\(detail.msg ?? detail.message ?? "未知错误")")
        }
        guard let playlist = detail.playlist else {
            throw PlaylistImportError.fetch("网易云歌单获取失败：歌单不存在")
        }

        let trackIDs = (playlist.trackIds ?? []).compactMap { item -> Int? in
            guard let value = item.id?.value else { return nil }
            return Int(value)
        }
        let initialSongs = playlist.tracks ?? []

        var allSongs: [NeteaseSong] = initialSongs
        var seenIDs = Set(initialSongs.compactMap { $0.id?.value })
        if trackIDs.isEmpty || initialSongs.count < trackIDs.count {
            let missing = trackIDs.filter { !seenIDs.contains(String($0)) }
            for batchStart in stride(from: 0, to: missing.count, by: 200) {
                try Task.checkCancellation()
                let batch = Array(missing[batchStart..<min(batchStart + 200, missing.count)])
                guard !batch.isEmpty else { continue }
                let payload = batch.map { ["id": $0] }
                guard let jsonData = try? JSONSerialization.data(withJSONObject: payload, options: []),
                      let json = String(data: jsonData, encoding: .utf8),
                      let url = URL(string: "https://music.163.com/api/v3/song/detail") else {
                    continue
                }
                let body = Data("c=\(WBISigner.encodeURIComponent(json))".utf8)
                var headers = Self.neteaseHeaders
                headers["Content-Type"] = "application/x-www-form-urlencoded"
                let songData = try await externalFetch(url: url, method: "POST", headers: headers, body: body)
                guard let songResponse = try? decoder.decode(NeteaseSongDetailResponse.self, from: songData) else {
                    continue
                }
                for song in songResponse.songs ?? [] {
                    if let songID = song.id?.value {
                        guard !seenIDs.contains(songID) else { continue }
                        seenIDs.insert(songID)
                    }
                    allSongs.append(song)
                }
            }
        }

        var tracks: [PlaylistImportSong] = []
        for song in allSongs {
            let name = (song.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let artist = (song.ar ?? song.artists ?? [])
                .compactMap { $0.name?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " / ")
            let album = (song.al?.name ?? song.album?.name)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let milliseconds = Double((song.dt ?? song.duration)?.value ?? "") ?? 0
            tracks.append(
                PlaylistImportSong(
                    name: name,
                    artist: artist,
                    album: album?.isEmpty == true ? nil : album,
                    duration: milliseconds > 0 ? milliseconds / 1000 : nil,
                    externalID: song.id?.value,
                    source: .netease
                )
            )
        }
        tracks = Array(tracks.prefix(PlaylistImportParser.maxTracksPerPlaylist))
        guard !tracks.isEmpty else {
            throw PlaylistImportError.emptyPlaylist
        }
        let name = playlist.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let descriptionText = playlist.description?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ExternalPlaylist(
            source: .netease,
            sourceID: id,
            name: (name?.isEmpty == false ? name : nil) ?? "网易云歌单",
            coverURL: Formatters.normalizeCoverURL(playlist.coverImgUrl),
            detail: descriptionText?.isEmpty == true ? nil : descriptionText,
            tracks: tracks
        )
    }

    private func resolveQQShareKey(_ key: String) async throws -> String {
        let encodedKey = WBISigner.encodeURIComponent(key)
        for host in ["c.y.qq.com", "c6.y.qq.com", "i.y.qq.com", "m.y.qq.com"] {
            guard let url = URL(string: "https://\(host)/base/fcgi-bin/u?__=\(encodedKey)") else { continue }
            do {
                let (data, response) = try await externalFetchWithResponse(
                    url: url,
                    method: "GET",
                    headers: Self.qqBrowserHeaders,
                    body: nil
                )
                let finalURL = response.url?.absoluteString ?? url.absoluteString
                if let id = extractQQPlaylistID(from: finalURL) {
                    return id
                }
                let body = String(decoding: data, as: UTF8.self)
                if let target = extractQQRedirectTarget(fromHTML: body),
                   let id = extractQQPlaylistID(from: target) {
                    return id
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }
        throw PlaylistImportError.fetch("无法解析QQ音乐分享链接：链接可能已失效或需要登录。请改用歌单页面链接或直接粘贴歌单ID。")
    }

    private func fetchQQPlaylist(id: String) async throws -> ExternalPlaylist {
        guard let firstURL = URL(string: "https://c.y.qq.com/qzone/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg?type=1&json=1&utf8=1&onlysong=0&disstid=\(id)&format=json") else {
            throw PlaylistImportError.invalidLink
        }
        let firstData = try await externalFetch(url: firstURL, method: "GET", headers: Self.qqAPIHeaders, body: nil)
        let response: QQPlaylistResponse = try parseQQJSON(QQPlaylistResponse.self, from: firstData)
        guard let cd = response.cdlist?.first else {
            throw PlaylistImportError.fetch("QQ音乐歌单获取失败：可能需要登录或歌单不存在")
        }

        var songs = cd.songlist ?? []
        let total = Int(cd.songnum?.value ?? "") ?? Int(cd.totalSongNum?.value ?? "") ?? songs.count
        let targetCount = max(total, songs.count)
        var seen = Set(songs.map(qqSongKey))
        var begin = songs.count
        while begin < targetCount {
            try Task.checkCancellation()
            let pageURLString = "https://c.y.qq.com/v8/fcg-bin/fcg_v8_playlist_cp.fcg?type=1&json=1&utf8=1&onlysong=0&newsong=1&format=json&platform=yqq&hostUin=0&needNewCode=0&id=\(id)&disstid=\(id)&song_begin=\(begin)&song_num=100"
            guard let pageURL = URL(string: pageURLString) else { break }
            do {
                let pageData = try await externalFetch(url: pageURL, method: "GET", headers: Self.qqAPIHeaders, body: nil)
                let pageResponse: QQPlaylistResponse = try parseQQJSON(QQPlaylistResponse.self, from: pageData)
                let pageSongs = pageResponse.cdlist?.first?.songlist ?? []
                if pageSongs.isEmpty { break }
                var added = 0
                for song in pageSongs {
                    let key = qqSongKey(song)
                    if !key.isEmpty, seen.contains(key) { continue }
                    if !key.isEmpty { seen.insert(key) }
                    songs.append(song)
                    added += 1
                }
                if added == 0 { break }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                break
            }
            begin += 100
        }

        var tracks: [PlaylistImportSong] = []
        var seenKeys = Set<String>()
        for song in songs {
            let name = (song.songname ?? song.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let artist = (song.singer ?? [])
                .compactMap { $0.name?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " / ")
            let key = qqSongKey(song)
            let dedupeKey = key.isEmpty ? "\(name)|\(artist)|\(song.albumname ?? "")" : key
            guard !seenKeys.contains(dedupeKey) else { continue }
            seenKeys.insert(dedupeKey)
            let album = (song.albumname ?? song.album?.name)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let seconds = Double(song.interval?.value ?? "")
            tracks.append(
                PlaylistImportSong(
                    name: name,
                    artist: artist,
                    album: album?.isEmpty == true ? nil : album,
                    duration: (seconds ?? 0) > 0 ? seconds : nil,
                    externalID: key.isEmpty ? nil : key,
                    source: .qq
                )
            )
        }
        tracks = Array(tracks.prefix(PlaylistImportParser.maxTracksPerPlaylist))
        guard !tracks.isEmpty else {
            throw PlaylistImportError.emptyPlaylist
        }
        let name = cd.dissname?.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = cd.desc?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ExternalPlaylist(
            source: .qq,
            sourceID: id,
            name: (name?.isEmpty == false ? name : nil) ?? "QQ音乐歌单",
            coverURL: Formatters.normalizeCoverURL(cd.logo),
            detail: detail?.isEmpty == true ? nil : detail,
            tracks: tracks
        )
    }

    private func qqSongKey(_ song: QQSong) -> String {
        if let mid = song.songmid?.trimmingCharacters(in: .whitespacesAndNewlines), !mid.isEmpty { return mid }
        if let mid = song.mid?.trimmingCharacters(in: .whitespacesAndNewlines), !mid.isEmpty { return mid }
        if let id = song.songid?.value.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty { return id }
        if let id = song.id?.value.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty { return id }
        return ""
    }

    private func parseQQJSON<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        if let direct = try? decoder.decode(type, from: data) {
            return direct
        }
        guard let text = String(data: data, encoding: .utf8),
              let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end else {
            throw PlaylistImportError.fetch("QQ音乐歌单解析失败：无法解析响应")
        }
        let slice = String(text[start...end])
        guard let jsonData = slice.data(using: .utf8),
              let parsed = try? decoder.decode(type, from: jsonData) else {
            throw PlaylistImportError.fetch("QQ音乐歌单解析失败：无法解析响应")
        }
        return parsed
    }

    private func extractQQPlaylistID(from text: String) -> String? {
        let patterns = [
            #"/(?:playlist|disstid)/(\d{4,})"#,
            #"(?:disstid|dissid|playlist_id)[=&](\d{4,})"#,
            #"[?&]id=(\d{4,})"#
        ]
        for pattern in patterns {
            if let value = firstCapture(pattern, in: text) {
                return value
            }
        }
        return nil
    }

    private func extractQQRedirectTarget(fromHTML html: String) -> String? {
        let patterns = [
            #"content=["'][^"']*url=([^"'>\s]+)"#,
            #"window\.location\.(?:href|replace)\s*=\s*['"]([^'"]+)"#,
            #"(https?://[^'"<\s]*(?:playlist|disstid)[^'"<\s]*)"#
        ]
        for pattern in patterns {
            if let value = firstCapture(pattern, in: html, options: [.caseInsensitive]) {
                return value
            }
        }
        return nil
    }

    private func firstCapture(
        _ pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let nsText = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: nsText.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        let range = match.range(at: 1)
        guard range.location != NSNotFound, range.length > 0 else { return nil }
        return nsText.substring(with: range)
    }

    private func externalFetch(
        url: URL,
        method: String,
        headers: [String: String],
        body: Data?
    ) async throws -> Data {
        let (data, _) = try await externalFetchWithResponse(url: url, method: method, headers: headers, body: body)
        return data
    }

    private func externalFetchWithResponse(
        url: URL,
        method: String,
        headers: [String: String],
        body: Data?
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = body
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await externalSession.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw PlaylistImportError.fetch("网络请求失败：\(error.localizedDescription)")
        }
        guard let http = response as? HTTPURLResponse else {
            throw PlaylistImportError.fetch("网络请求失败：响应无效")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw PlaylistImportError.fetch("外部歌单服务返回 HTTP \(http.statusCode)")
        }
        return (data, http)
    }

    private func isNumeric(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy(\.isNumber)
    }

    // MARK: - Matching

    func searchManualCandidates(query: String, song: PlaylistImportSong) async throws -> [PlaylistMatchCandidate] {
        try await searchAndScore(query: query, song: song)
    }

    func match(
        songs: [PlaylistImportSong],
        timing: PlaylistImportTiming = PlaylistImportTiming(),
        onEvent: @escaping @Sendable (PlaylistImportEvent) async -> Void
    ) async -> [PlaylistImportItem] {
        paused = false
        cancelled = false
        resumeWaiters.removeAll()

        var items = songs.enumerated().map { PlaylistImportItem(index: $0.offset, song: $0.element) }
        let total = songs.count
        await onEvent(.started(total: total))
        guard total > 0 else {
            await onEvent(.progress(PlaylistImportProgress(phase: .finished)))
            return items
        }

        var progress = PlaylistImportProgress(total: total, phase: .searching)
        var currentDelay = timing.baseDelayMs
        var consecutiveOK = 0

        for index in 0..<total {
            if Task.isCancelled || cancelled { break }
            if !(await waitWhilePaused()) { break }
            if Task.isCancelled || cancelled { break }

            var item = items[index]
            item.status = .matching
            item.errorMessage = nil
            items[index] = item
            await onEvent(.item(item))
            progress.currentTrackLabel = [item.song.name, item.song.artist]
                .filter { !$0.isEmpty }
                .joined(separator: " - ")
            progress.phase = .searching
            progress.cooldownSeconds = nil
            await onEvent(.progress(progress))

            var matchedCandidates: [PlaylistMatchCandidate]?
            var failureMessage: String?
            var cooldownMs = timing.riskCooldownBaseMs
            var attempt = 0
            while attempt <= timing.maxRiskRetries {
                if Task.isCancelled || cancelled { break }
                do {
                    matchedCandidates = try await matchTrack(song: item.song)
                    break
                } catch is CancellationError {
                    break
                } catch {
                    if Task.isCancelled || cancelled { break }
                    if isRiskControl(error), attempt < timing.maxRiskRetries {
                        progress.phase = .cooldown
                        progress.cooldownSeconds = max(1, cooldownMs / 1000)
                        await onEvent(.progress(progress))
                        do {
                            try await timing.sleep(cooldownMs)
                        } catch {
                            break
                        }
                        if Task.isCancelled || cancelled { break }
                        currentDelay = min(timing.maxDelayMs, Int((Double(currentDelay) * 1.5).rounded()))
                        cooldownMs = min(timing.riskCooldownMaxMs, cooldownMs * 2)
                        progress.phase = .retrying
                        progress.cooldownSeconds = nil
                        await onEvent(.progress(progress))
                        attempt += 1
                        continue
                    }
                    if isNetworkError(error), attempt < timing.maxNetworkRetries {
                        do {
                            try await timing.sleep(timing.networkRetryDelayMs)
                        } catch {
                            break
                        }
                        if Task.isCancelled || cancelled { break }
                        progress.phase = .retrying
                        progress.cooldownSeconds = nil
                        await onEvent(.progress(progress))
                        attempt += 1
                        continue
                    }
                    failureMessage = friendlyError(error)
                    break
                }
            }

            if Task.isCancelled || cancelled {
                items[index].status = .pending
                await onEvent(.item(items[index]))
                break
            }

            item = items[index]
            if let candidates = matchedCandidates {
                let best = PlaylistMatchEngine.pickBest(candidates)
                item.candidates = candidates
                item.selected = best
                item.errorMessage = nil
                if best != nil {
                    item.status = .matched
                    progress.matched += 1
                } else if !candidates.isEmpty {
                    item.status = .needsReview
                    progress.needsReview += 1
                } else {
                    item.status = .notFound
                    progress.notFound += 1
                }
                consecutiveOK += 1
                if consecutiveOK >= 5 && currentDelay > timing.baseDelayMs {
                    currentDelay = max(timing.baseDelayMs, Int((Double(currentDelay) * 0.8).rounded()))
                }
            } else {
                item.candidates = []
                item.selected = nil
                item.status = .failed
                item.errorMessage = failureMessage ?? "匹配失败"
                progress.failed += 1
                consecutiveOK = 0
            }
            items[index] = item
            progress.completed = index + 1
            progress.phase = .searching
            progress.cooldownSeconds = nil
            await onEvent(.item(item))
            await onEvent(.progress(progress))

            if index < total - 1 {
                if Task.isCancelled || cancelled { break }
                if !(await waitWhilePaused()) { break }
                let jitter = timing.random(timing.jitterMs * 2) - timing.jitterMs
                let delay = max(0, currentDelay + jitter)
                do {
                    try await timing.sleep(delay)
                } catch {
                    break
                }
            }
        }

        progress.phase = (cancelled || Task.isCancelled) ? .cancelled : .finished
        progress.cooldownSeconds = nil
        await onEvent(.progress(progress))
        return items
    }

    private func matchTrack(song: PlaylistImportSong) async throws -> [PlaylistMatchCandidate] {
        let cleanedName = PlaylistMatchEngine.cleanTitle(song.name)
        let titleQuery = cleanedName.isEmpty
            ? song.name.trimmingCharacters(in: .whitespacesAndNewlines)
            : cleanedName
        let primaryArtist = PlaylistMatchEngine.primaryArtist(song.artist)
        let firstQuery = [titleQuery, primaryArtist].filter { !$0.isEmpty }.joined(separator: " ")
        guard !firstQuery.isEmpty else { return [] }

        var candidates = try await searchAndScore(query: firstQuery, song: song)
        if PlaylistMatchEngine.pickBest(candidates) == nil, !titleQuery.isEmpty {
            let more = try await searchAndScore(query: titleQuery, song: song)
            candidates = PlaylistMatchEngine.mergeCandidates(candidates, more)
        }
        return candidates
    }

    private func searchAndScore(query: String, song: PlaylistImportSong) async throws -> [PlaylistMatchCandidate] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return [] }
        let videos = try await searchVideos(keyword: keyword)
        return PlaylistMatchEngine.scoreAndSort(
            videos: videos,
            name: song.name,
            artist: song.artist,
            duration: song.duration
        )
    }

    private func searchVideos(keyword: String) async throws -> [BiliSearchVideo] {
        if let searchProvider {
            return try await searchProvider(keyword)
        }
        let page = try await client.searchVideos(
            keyword: keyword,
            page: 1,
            pageSize: 20,
            tids: 3,
            order: "totalrank",
            duration: 1
        )
        return page.items
    }

    private func isRiskControl(_ error: Error) -> Bool {
        guard let bili = error as? BiliError else { return false }
        switch bili {
        case .riskControl, .rateLimited:
            return true
        case .server(let code, _):
            return [-352, -412, -799, -509].contains(code)
        default:
            return false
        }
    }

    private func isNetworkError(_ error: Error) -> Bool {
        if let bili = error as? BiliError {
            return bili == .network
        }
        if let urlError = error as? URLError, urlError.code != .cancelled {
            return true
        }
        return false
    }

    private func friendlyError(_ error: Error) -> String {
        if let bili = error as? BiliError {
            switch bili {
            case .rateLimited, .riskControl:
                return "B站暂时限制请求，请稍后重试"
            case .network:
                return "网络连接失败，请检查网络后重试"
            default:
                return bili.localizedDescription
            }
        }
        return error.localizedDescription
    }
}

// MARK: - DTOs

private struct NeteasePlaylistDetailResponse: Decodable, Sendable {
    let code: Int?
    let msg: String?
    let message: String?
    let playlist: NeteasePlaylistInfo?
}

private struct NeteasePlaylistInfo: Decodable, Sendable {
    let name: String?
    let coverImgUrl: String?
    let description: String?
    let trackIds: [NeteaseTrackID]?
    let tracks: [NeteaseSong]?
}

private struct NeteaseTrackID: Decodable, Sendable {
    let id: FlexibleString?
}

private struct NeteaseSong: Decodable, Sendable {
    let id: FlexibleString?
    let name: String?
    let ar: [NeteaseArtist]?
    let artists: [NeteaseArtist]?
    let al: NeteaseAlbum?
    let album: NeteaseAlbum?
    let dt: FlexibleString?
    let duration: FlexibleString?
}

private struct NeteaseArtist: Decodable, Sendable {
    let name: String?
}

private struct NeteaseAlbum: Decodable, Sendable {
    let name: String?
}

private struct NeteaseSongDetailResponse: Decodable, Sendable {
    let songs: [NeteaseSong]?
}

private struct QQPlaylistResponse: Decodable, Sendable {
    let cdlist: [QQPlaylistInfo]?
}

private struct QQPlaylistInfo: Decodable, Sendable {
    let dissname: String?
    let logo: String?
    let desc: String?
    let songnum: FlexibleString?
    let totalSongNum: FlexibleString?
    let songlist: [QQSong]?
}

private struct QQSong: Decodable, Sendable {
    let songmid: String?
    let songid: FlexibleString?
    let mid: String?
    let id: FlexibleString?
    let songname: String?
    let name: String?
    let singer: [QQSinger]?
    let albumname: String?
    let album: QQAlbum?
    let interval: FlexibleString?
}

private struct QQSinger: Decodable, Sendable {
    let name: String?
}

private struct QQAlbum: Decodable, Sendable {
    let name: String?
}
