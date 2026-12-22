import Foundation

enum LyricsError: Error, LocalizedError, Sendable {
    case unavailable
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "暂时无法连接歌词服务，请稍后重试"
        case .invalidResponse:
            return "歌词服务返回了无效数据"
        }
    }
}

actor LyricsService {
    private let qqEndpoint = "https://www.oiapi.net/api/QQMusicLyric"
    private let lrclibEndpoint = "https://lrclib.net/api"
    private let userAgent = "BiliMusic (https://github.com/Withnoidea/BiliMusic)"
    private let missTTL: TimeInterval = 5 * 60

    private struct CacheEntry {
        let signature: String
        let result: LyricResult?
        let timestamp: Date
    }

    private var cache: [String: CacheEntry] = [:]

    func result(for track: Track, manual: LyricResult?) async throws -> LyricResult? {
        if let manual {
            return manual
        }
        let signature = "\(track.title)|\(track.artist)|\(Int(track.duration.rounded()))"
        if let entry = cache[track.id], entry.signature == signature {
            if let result = entry.result {
                return result
            }
            if Date().timeIntervalSince(entry.timestamp) < missTTL {
                return nil
            }
        }
        let matched = try await autoMatch(track: track)
        cache[track.id] = CacheEntry(signature: signature, result: matched, timestamp: Date())
        return matched
    }

    func searchCandidates(query: String) async throws -> [LyricCandidate] {
        let cleaned = LyricMatcher.cleanTitle(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !cleaned.isEmpty else { return [] }
        return try await searchInternal(query: cleaned, limit: 20)
    }

    func fetchResult(for candidate: LyricCandidate) async throws -> LyricResult? {
        try await fetchLyric(candidate: candidate)
    }

    func clearCache() {
        cache.removeAll()
    }

    func clearCache(trackID: String) {
        cache[trackID] = nil
    }

    // MARK: - Matching

    private func autoMatch(track: Track) async throws -> LyricResult? {
        let artist = track.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let queries = LyricMatcher.queryCandidates(rawTitle: track.title, artist: artist)
        guard !queries.isEmpty else { return nil }

        var seen: [String: LyricCandidate] = [:]
        var succeededQueries = 0
        var lastError: Error?
        for query in queries.prefix(3) {
            do {
                let rows = try await searchInternal(query: query, limit: 10)
                succeededQueries += 1
                for row in rows where seen[row.id] == nil {
                    seen[row.id] = row
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        if succeededQueries == 0, let lastError {
            throw lastError
        }

        let context = LyricMatchContext(rawTitle: track.title, duration: track.duration, artistName: artist)
        let ranked = seen.values
            .map { (candidate: $0, score: LyricMatcher.scoreCandidate($0, context: context)) }
            .filter { LyricMatcher.qualifies($0.candidate, context: context, score: $0.score) }
            .sorted { $0.score > $1.score }
            .prefix(3)

        var failedFetches = 0
        var tried = 0
        for item in ranked {
            tried += 1
            do {
                if let result = try await fetchLyric(candidate: item.candidate) {
                    return result
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failedFetches += 1
            }
        }
        if tried > 0 && failedFetches == tried {
            throw LyricsError.unavailable
        }
        return nil
    }

    private func searchInternal(query: String, limit: Int) async throws -> [LyricCandidate] {
        // Query QQ Music and LRCLIB concurrently and merge the results, mirroring the desktop app.
        let outcomes = await withTaskGroup(of: (Int, [LyricCandidate]?).self) { group in
            group.addTask { (0, try? await self.searchQQ(keyword: query, limit: limit)) }
            group.addTask { (1, try? await self.searchLRCLIB(keyword: query, limit: limit)) }
            var collected: [(Int, [LyricCandidate]?)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }
        if Task.isCancelled {
            throw CancellationError()
        }
        var qqRows: [LyricCandidate]?
        var lrclibRows: [LyricCandidate]?
        for (source, rows) in outcomes {
            if source == 0 {
                qqRows = rows
            } else {
                lrclibRows = rows
            }
        }
        if qqRows == nil && lrclibRows == nil {
            throw LyricsError.unavailable
        }
        var merged: [LyricCandidate] = []
        var seen = Set<String>()
        for row in (qqRows ?? []) + (lrclibRows ?? []) where seen.insert(row.id).inserted {
            merged.append(row)
        }
        return Array(merged.prefix(limit))
    }

    // MARK: - QQ Music lyric source

    private func searchQQ(keyword: String, limit: Int) async throws -> [LyricCandidate] {
        guard let url = makeURL(qqEndpoint, query: [
            "keyword": keyword,
            "page": "1",
            "limit": String(limit),
            "type": "json"
        ]) else {
            throw LyricsError.invalidResponse
        }
        let json = try await fetchJSON(url: url)
        guard let object = json as? [String: Any] else {
            throw LyricsError.invalidResponse
        }
        guard let code = (object["code"] as? NSNumber)?.intValue, code == 1 else {
            throw LyricsError.unavailable
        }
        let rows: [[String: Any]]
        if let array = object["data"] as? [[String: Any]] {
            rows = array
        } else if let data = object["data"] as? [String: Any], let items = data["items"] as? [[String: Any]] {
            rows = items
        } else {
            return []
        }

        var results: [LyricCandidate] = []
        for item in rows {
            guard let name = item["name"] as? String, !name.isEmpty else { continue }
            let id = stringValue(item["id"])
            guard !id.isEmpty else { continue }
            let singers = (item["singer"] as? [String]) ?? []
            let candidate = LyricCandidate(
                id: id,
                songId: id,
                trackName: name,
                artistName: singers.joined(separator: " / "),
                albumName: (item["album"] as? String) ?? "",
                duration: doubleValue(item["duration"]),
                instrumental: (item["instrumental"] as? Bool) ?? false
            )
            results.append(candidate)
            if results.count >= limit {
                break
            }
        }
        return results
    }

    private func fetchQQ(id: String, candidate: LyricCandidate) async throws -> LyricResult? {
        guard let url = makeURL(qqEndpoint, query: [
            "id": id,
            "format": "lrc",
            "type": "json"
        ]) else {
            throw LyricsError.invalidResponse
        }
        let json = try await fetchJSON(url: url)
        guard let object = json as? [String: Any] else {
            throw LyricsError.invalidResponse
        }
        guard let code = (object["code"] as? NSNumber)?.intValue, code == 1 else {
            throw LyricsError.unavailable
        }
        var content = ""
        var instrumental = candidate.instrumental
        if let direct = object["data"] as? String {
            content = direct
        } else if let data = object["data"] as? [String: Any] {
            if let instrument = data["instrumental"] as? Bool {
                instrumental = instrument
            }
            if let value = data["content"] as? String {
                content = value
            } else if let value = data["conteng"] as? String {
                content = value
            } else if let value = data["lyric"] as? String {
                content = value
            } else if let base64 = data["base64"] as? String,
                      let decoded = Data(base64Encoded: base64),
                      let value = String(data: decoded, encoding: .utf8) {
                content = value
            }
        }
        if content.isEmpty, let message = object["message"] as? String,
           message.range(of: "\\[\\d+:\\d+", options: .regularExpression) != nil {
            content = message
        }
        if content.isEmpty && !instrumental {
            return nil
        }
        return LRCParser.makeResult(
            trackName: candidate.trackName,
            artistName: candidate.artistName,
            sourceId: candidate.songId,
            content: content,
            instrumental: instrumental
        )
    }

    // MARK: - LRCLIB lyric source

    private func searchLRCLIB(keyword: String, limit: Int) async throws -> [LyricCandidate] {
        guard let url = makeURL(lrclibEndpoint + "/search", query: ["q": keyword]) else {
            throw LyricsError.invalidResponse
        }
        let json = try await fetchJSON(url: url)
        guard let rows = json as? [[String: Any]] else {
            throw LyricsError.invalidResponse
        }
        var results: [LyricCandidate] = []
        for item in rows {
            guard let trackID = (item["id"] as? NSNumber)?.int64Value, trackID > 0 else { continue }
            guard let trackName = item["trackName"] as? String, !trackName.isEmpty else { continue }
            let id = "lrclib:\(trackID)"
            results.append(
                LyricCandidate(
                    id: id,
                    songId: id,
                    trackName: trackName,
                    artistName: (item["artistName"] as? String) ?? "",
                    albumName: (item["albumName"] as? String) ?? "",
                    duration: doubleValue(item["duration"]),
                    instrumental: (item["instrumental"] as? Bool) ?? false
                )
            )
            if results.count >= limit {
                break
            }
        }
        return results
    }

    private func fetchLRCLIB(id: String, candidate: LyricCandidate) async throws -> LyricResult? {
        guard let url = URL(string: lrclibEndpoint + "/get/" + id) else {
            throw LyricsError.invalidResponse
        }
        let json = try await fetchJSON(url: url)
        guard let object = json as? [String: Any] else {
            throw LyricsError.invalidResponse
        }
        let synced = (object["syncedLyrics"] as? String) ?? ""
        let plain = (object["plainLyrics"] as? String) ?? ""
        let content = synced.isEmpty ? plain : synced
        let instrumental = (object["instrumental"] as? Bool) ?? candidate.instrumental
        if content.isEmpty && !instrumental {
            return nil
        }
        return LRCParser.makeResult(
            trackName: candidate.trackName,
            artistName: candidate.artistName,
            sourceId: candidate.songId,
            content: content,
            instrumental: instrumental
        )
    }

    private func fetchLyric(candidate: LyricCandidate) async throws -> LyricResult? {
        if candidate.songId.hasPrefix("lrclib:") {
            let rawID = String(candidate.songId.dropFirst("lrclib:".count))
            guard rawID.allSatisfy({ $0.isNumber }), !rawID.isEmpty else {
                throw LyricsError.invalidResponse
            }
            return try await fetchLRCLIB(id: rawID, candidate: candidate)
        }
        return try await fetchQQ(id: candidate.songId, candidate: candidate)
    }

    // MARK: - HTTP helpers

    private func makeURL(_ base: String, query: [String: String]) -> URL? {
        guard var components = URLComponents(string: base) else { return nil }
        components.queryItems = query.keys.sorted().map { key in
            URLQueryItem(name: key, value: query[key])
        }
        return components.url
    }

    private func fetchJSON(url: URL) async throws -> Any {
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw LyricsError.unavailable
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LyricsError.unavailable
        }
        do {
            return try JSONSerialization.jsonObject(with: data, options: [])
        } catch {
            throw LyricsError.invalidResponse
        }
    }

    private func stringValue(_ raw: Any?) -> String {
        if let string = raw as? String {
            return string
        }
        if let number = raw as? NSNumber {
            return number.stringValue
        }
        return ""
    }

    private func doubleValue(_ raw: Any?) -> Double {
        if let number = raw as? NSNumber {
            return number.doubleValue
        }
        if let string = raw as? String {
            return Double(string) ?? 0
        }
        return 0
    }
}
