import Foundation

enum PlaylistMatchEngine {
    private static let titleNoise = [
        "官方MV", "官方版", "高清MV", "高清版", "完整版", "完整音频",
        "纯音乐", "纯享版", "高音质", "无损", "HQ", "SQ", "MV版",
        "live版", "现场版", "翻唱版", "cover版", "建议戴耳机", "深夜电台",
        ".mp4", ".flac", ".mp3"
    ]
    private static let bracketPatterns = [#"【.*?】"#, #"\[.*?\]"#, #"（.*?）"#, #"\(.*?\)"#]
    private static let removedCharacters = Set(" -_/\\:：，、。.,!?！？'\"《》<>".map { $0 })

    static func stripHTML(_ text: String) -> String {
        text.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
    }

    static func cleanTitle(_ title: String) -> String {
        var cleaned = stripHTML(title)
        for pattern in bracketPatterns {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        for noise in titleNoise {
            cleaned = cleaned.replacingOccurrences(of: noise, with: "", options: [.caseInsensitive])
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalize(_ text: String) -> String {
        text.lowercased().filter { !removedCharacters.contains($0) && !$0.isWhitespace }
    }

    static func levenshtein(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    static func titleSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = normalize(lhs)
        let b = normalize(rhs)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 100 }
        if a.contains(b) || b.contains(a) { return 85 }
        let maxLength = max(a.count, b.count)
        let distance = levenshtein(a, b)
        return max(0, 100 - Double(distance) / Double(maxLength) * 200)
    }

    static func primaryArtist(_ artist: String) -> String {
        let first = artist.components(separatedBy: CharacterSet(charactersIn: "/&,，")).first ?? artist
        let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? artist.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
    }

    static func searchQuery(name: String, artist: String) -> String {
        let cleaned = cleanTitle(name)
        let titlePart = cleaned.isEmpty ? name.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
        let artistPart = primaryArtist(artist)
        return [titlePart, artistPart].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func artistMatch(trackArtist: String, videoTitle: String, videoUploader: String) -> Double {
        let artist = normalize(trackArtist)
        let title = normalize(videoTitle)
        let uploader = normalize(videoUploader)
        guard !artist.isEmpty else { return 30 }
        if title.contains(artist) || uploader.contains(artist) { return 100 }
        let artists = trackArtist
            .components(separatedBy: CharacterSet(charactersIn: "/&,，"))
            .map(normalize)
            .filter { !$0.isEmpty }
        if artists.count > 1, artists.contains(where: { title.contains($0) || uploader.contains($0) }) {
            return 80
        }
        return 10
    }

    static func detectConfidence(titleSim: Double, artistScore: Double, videoTitle: String) -> MatchConfidence {
        if titleSim >= 85 && artistScore >= 80 { return .exact }
        let lower = videoTitle.lowercased()
        if (lower.contains("remix") || lower.contains("混音版") || lower.contains("remix版")), titleSim >= 70 {
            return .remix
        }
        if (lower.contains("cover") || lower.contains("翻唱")), titleSim >= 70 {
            return .cover
        }
        if (lower.contains("live") || lower.contains("现场") || lower.contains("演唱会")), titleSim >= 70 {
            return .live
        }
        if titleSim >= 60 && artistScore >= 50 { return .cover }
        if titleSim >= 50 { return .weak }
        return .none
    }

    static func durationScore(trackDuration: Double?, videoDuration: Double) -> Double {
        guard let trackDuration, trackDuration > 0, videoDuration > 0 else { return 50 }
        let diff = abs(trackDuration - videoDuration)
        if diff <= 3 { return 100 }
        if diff <= 10 { return 80 }
        if diff <= 20 { return 60 }
        if diff <= 30 { return 40 }
        return 20
    }

    static func playCountBoost(_ play: Int) -> Double {
        if play >= 1_000_000 { return 100 }
        if play >= 100_000 { return 70 }
        if play >= 10_000 { return 40 }
        if play >= 1_000 { return 20 }
        return 5
    }

    static func scoreCandidate(
        _ video: BiliSearchVideo,
        name: String,
        artist: String,
        duration: Double?
    ) -> PlaylistMatchCandidate? {
        let rawTitle = stripHTML(video.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawAuthor = stripHTML(video.author ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let titleSim = titleSimilarity(name, cleanTitle(rawTitle))
        let artistScore = artistMatch(trackArtist: artist, videoTitle: rawTitle, videoUploader: rawAuthor)
        let videoDuration = Formatters.parseDuration(video.duration?.value)
        let durationValue = durationScore(trackDuration: duration, videoDuration: videoDuration)
        let play = Formatters.sanitizePlayCount(video.play) ?? 0
        let boost = playCountBoost(play)
        let confidence = detectConfidence(titleSim: titleSim, artistScore: artistScore, videoTitle: rawTitle)
        let score = Int((titleSim * 0.45 + artistScore * 0.25 + durationValue * 0.15 + boost * 0.15).rounded())

        var reasons: [String] = []
        if titleSim >= 85 {
            reasons.append("标题匹配")
        } else if titleSim >= 60 {
            reasons.append("标题近似")
        }
        if artistScore >= 80 {
            reasons.append("艺人匹配")
        }
        if durationValue >= 80 {
            reasons.append("时长接近")
        }
        if reasons.isEmpty {
            reasons.append("弱关联")
        }

        let bvid = video.bvid?.nilIfEmpty
        let aid = video.aid?.nonEmpty
        guard bvid != nil || aid != nil else { return nil }

        return PlaylistMatchCandidate(
            bvid: bvid,
            aid: aid,
            title: rawTitle.isEmpty ? "未知标题" : rawTitle,
            uploader: rawAuthor,
            coverURL: Formatters.normalizeCoverURL(video.pic),
            duration: videoDuration,
            playCount: play,
            score: score,
            confidence: confidence,
            reason: reasons.joined(separator: " · ")
        )
    }

    static func scoreAndSort(
        videos: [BiliSearchVideo],
        name: String,
        artist: String,
        duration: Double?
    ) -> [PlaylistMatchCandidate] {
        let scored = videos.compactMap { scoreCandidate($0, name: name, artist: artist, duration: duration) }
        return scored.sorted { left, right in
            if left.score != right.score { return left.score > right.score }
            let leftRank = confidenceRank(left.confidence)
            let rightRank = confidenceRank(right.confidence)
            if leftRank != rightRank { return leftRank > rightRank }
            return left.id < right.id
        }
    }

    static func pickBest(_ candidates: [PlaylistMatchCandidate]) -> PlaylistMatchCandidate? {
        candidates.first { $0.confidence != .none && $0.isValid }
    }

    static func mergeCandidates(
        _ first: [PlaylistMatchCandidate],
        _ second: [PlaylistMatchCandidate]
    ) -> [PlaylistMatchCandidate] {
        var seen = Set(first.map(\.id))
        var merged = first
        for candidate in second where !seen.contains(candidate.id) {
            seen.insert(candidate.id)
            merged.append(candidate)
        }
        return merged.sorted { left, right in
            if left.score != right.score { return left.score > right.score }
            let leftRank = confidenceRank(left.confidence)
            let rightRank = confidenceRank(right.confidence)
            if leftRank != rightRank { return leftRank > rightRank }
            return left.id < right.id
        }
    }

    static func confidenceRank(_ confidence: MatchConfidence) -> Int {
        switch confidence {
        case .exact: return 5
        case .cover: return 4
        case .remix: return 3
        case .live: return 2
        case .weak: return 1
        case .none: return 0
        }
    }
}
