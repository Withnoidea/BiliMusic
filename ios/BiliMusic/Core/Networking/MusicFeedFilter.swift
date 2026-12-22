import Foundation

/// Heuristic music-relevance rules for Bilibili feeds. Pure and synchronous so the
/// rules can be unit tested without networking.
enum MusicFeedFilter {
    static let musicTIDs: Set<Int> = [
        3, 28, 29, 30, 31, 59, 130, 193, 243, 244, 265, 266, 267
    ]
    static let minDuration: Double = 60
    static let maxDuration: Double = 600
    static let musicCenterMinDuration: Double = 30
    static let musicCenterMaxDuration: Double = 900

    private static let includeKeywords = [
        "MV", "Cover", "Official", "Live",
        "翻唱", "单曲", "原创", "现场", "原唱", "演唱", "演奏", "纯音乐",
        "歌曲", "新歌", "主题曲", "插曲", "片尾曲", "片头曲",
        "电音", "摇滚", "民谣", "国风", "古风", "OST", "OP", "ED"
    ]
    private static let excludeKeywords = [
        "教程", "教学", "解说", "歌单", "合集", "排行榜", "reaction",
        "开箱", "评测", "直播回放", "盘点", "混剪"
    ]

    static func isValidBVID(_ bvid: String) -> Bool {
        let trimmed = bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 12, trimmed.hasPrefix("BV") else { return false }
        let suffix = trimmed.dropFirst(2)
        return suffix.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    static func isEligibleVideo(_ video: BiliRecommendVideo) -> Bool {
        if let gotoValue = video.goto?.trimmingCharacters(in: .whitespacesAndNewlines),
           !gotoValue.isEmpty,
           gotoValue.lowercased() != "av" {
            return false
        }
        guard let bvid = video.bvid?.trimmingCharacters(in: .whitespacesAndNewlines),
              isValidBVID(bvid) else {
            return false
        }
        let title = Formatters.stripHTML(video.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        let tag = Formatters.stripHTML(video.tag ?? "")
        let desc = Formatters.stripHTML(video.desc ?? "")

        if containsExcludedKeyword(in: title + " " + tag) {
            return false
        }
        let duration = Formatters.parseDuration(video.duration?.value)
        guard duration >= minDuration, duration <= maxDuration else { return false }

        if let tid = Int(video.tid?.value ?? ""), musicTIDs.contains(tid) {
            return true
        }
        let haystack = [title, tag, desc].joined(separator: " ")
        return containsIncludedKeyword(in: haystack)
    }

    static func filterRecommendVideos(
        _ videos: [BiliRecommendVideo],
        excluding: Set<String> = []
    ) -> [BiliRecommendVideo] {
        var seen = excluding
        var result: [BiliRecommendVideo] = []
        for video in videos where isEligibleVideo(video) {
            guard let bvid = video.bvid?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bvid.isEmpty else { continue }
            guard seen.insert(bvid).inserted else { continue }
            result.append(video)
        }
        return result
    }

    /// Music-center entries are already curated as music, so only the blacklist and a
    /// relaxed duration window are applied.
    static func acceptsMusicCenter(title: String, duration: Double) -> Bool {
        let clean = Formatters.stripHTML(title).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        if containsExcludedKeyword(in: clean) {
            return false
        }
        if duration > 0, duration < musicCenterMinDuration || duration > musicCenterMaxDuration {
            return false
        }
        return true
    }

    static func containsIncludedKeyword(in text: String) -> Bool {
        includeKeywords.contains { containsKeyword(text, $0) }
    }

    static func containsExcludedKeyword(in text: String) -> Bool {
        excludeKeywords.contains { containsKeyword(text, $0) }
    }

    private static func containsKeyword(_ text: String, _ keyword: String) -> Bool {
        let isASCIIWord = keyword.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        if isASCIIWord {
            return containsASCIIKeyword(text, keyword: keyword)
        }
        return text.range(of: keyword, options: [.caseInsensitive]) != nil
    }

    private static func containsASCIIKeyword(_ text: String, keyword: String) -> Bool {
        let lower = text.lowercased()
        let key = keyword.lowercased()
        guard !key.isEmpty else { return false }
        var searchStart = lower.startIndex
        while searchStart < lower.endIndex,
              let range = lower.range(of: key, range: searchStart..<lower.endIndex) {
            let before = range.lowerBound > lower.startIndex ? lower[lower.index(before: range.lowerBound)] : nil
            let after = range.upperBound < lower.endIndex ? lower[range.upperBound] : nil
            let beforeOK = before.map { !($0.isASCII && $0.isLetter) } ?? true
            let afterOK = after.map { !($0.isASCII && $0.isLetter) } ?? true
            if beforeOK && afterOK { return true }
            guard let next = lower.index(range.lowerBound, offsetBy: 1, limitedBy: lower.endIndex) else {
                break
            }
            searchStart = next
        }
        return false
    }
}
