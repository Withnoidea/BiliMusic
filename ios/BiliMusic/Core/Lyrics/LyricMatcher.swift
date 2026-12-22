import Foundation

struct LyricMatchContext: Sendable {
    let rawTitle: String
    let clean: String
    let duration: Double
    let quoted: [String]
    let artistName: String

    init(rawTitle: String, duration: Double, artistName: String = "") {
        self.rawTitle = rawTitle
        self.clean = LyricMatcher.cleanTitle(rawTitle)
        self.duration = duration
        self.quoted = LyricMatcher.quotedTitles(rawTitle)
        self.artistName = artistName
    }
}

/// Port of the desktop lyric title cleaning, candidate scoring, and Dice similarity.
enum LyricMatcher {
    private static let cjkNoiseTerms: [String] = [
        "官方版", "官方MV", "官方音频", "官方", "现场版", "现场", "完整版", "纯享版", "纯享",
        "高音质", "无损音质", "无损", "动态歌词", "歌词版", "超清", "修复版", "高清修复", "重制版",
        "中日字幕", "双语字幕", "字幕", "试听", "伴奏", "钢琴版", "翻唱", "翻自", "改编", "原唱",
        "纯音乐", "直播弹唱", "弹唱", "街唱", "男声", "女声", "原调", "弱混", "珍藏", "教学",
        "讲解", "课程", "合集", "歌单", "循环", "精选", "盘点", "排行榜", "榜单", "一小时",
        "小时", "分钟", "首", "后台播放", "附下载地址", "下载地址"
    ].sorted { $0.count > $1.count }

    private static let separatorCharacters: Set<Character> = [
        "-", "–", "—", "_", "|", "/", "\\", "·", "•", "～", "~",
        "「", "」", "『", "』", "\"", "'", "`", "*", ":", "：", ",", "，", ";", "；"
    ]

    private static let bracketSplitSet = CharacterSet(charactersIn: "【】[]()（）-–—_|/\\·•～~「」『』\"'`*:：，,;；")

    private static let latinNoiseRegex = try? NSRegularExpression(
        pattern: "(?i)\\b(official|lyrics?|audio|video|m/?v|mv|hd|4k|8k|live|cover|remix|remaster(?:ed)?|reimagined|suno|hi-?res|ost|bgm|feat\\.?|ft\\.?|prod\\.?|demo|karaoke|instrumental)\\b"
    )

    private static let cjkQuoteRegex = try? NSRegularExpression(pattern: "[《<]([^》>]+)[》>]")
    private static let bracketRegex = try? NSRegularExpression(pattern: "[【\\[\\(（]([^】\\]\\)）]*)[】\\]\\)）]")
    private static let metaNoiseRegex = try? NSRegularExpression(pattern: "^(av|bv)[0-9a-z]+$", options: [.caseInsensitive])

    static func cleanTitle(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        let normalized = raw.precomposedStringWithCompatibilityMapping
        let quotesReplaced = replaceQuoted(normalized, keepContent: true)
        let brackets = replaceBrackets(quotesReplaced)
        let cleaned = cleanSegment(brackets)
        if !cleaned.isEmpty {
            return cleaned
        }
        let fallback = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(fallback.prefix(40))
    }

    static func quotedTitles(_ raw: String) -> [String] {
        guard let regex = cjkQuoteRegex else { return [] }
        let normalized = raw.precomposedStringWithCompatibilityMapping
        let ns = normalized as NSString
        let matches = regex.matches(in: normalized, options: [], range: NSRange(location: 0, length: ns.length))
        var results: [String] = []
        for match in matches where match.numberOfRanges >= 2 {
            let title = cleanSegment(ns.substring(with: match.range(at: 1)))
            pushUnique(title, into: &results)
        }
        return results
    }

    static func queryCandidates(rawTitle: String, artist: String = "", originalTitle: String = "") -> [String] {
        var candidates: [String] = []
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedArtist.isEmpty {
            pushUnique("\(rawTitle) \(trimmedArtist)", into: &candidates)
            pushUnique("\(trimmedArtist) \(rawTitle)", into: &candidates)
        }
        if !originalTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pushUnique(originalTitle, into: &candidates)
        }

        let quotes = quotedTitles(rawTitle)
        let context = cleanSegment(replaceQuoted(rawTitle.precomposedStringWithCompatibilityMapping, keepContent: false))
        for title in quotes {
            pushUnique(title, into: &candidates)
            if !context.isEmpty {
                pushUnique("\(title) \(context)", into: &candidates)
            }
        }
        for part in compactKeywordParts(rawTitle) {
            pushUnique(part, into: &candidates)
        }
        let cleaned = cleanTitle(rawTitle)
        pushUnique(cleaned, into: &candidates)
        for token in cleaned.split(separator: " ").map(String.init) where token.count > 1 && !containsNoise(token) {
            pushUnique(token, into: &candidates)
        }

        let filtered = candidates.filter { candidate in
            let range = NSRange(location: 0, length: (candidate as NSString).length)
            return metaNoiseRegex?.firstMatch(in: candidate, options: [], range: range) == nil
        }
        return Array(filtered.prefix(8))
    }

    static func norm(_ input: String) -> String {
        var output = ""
        let normalized = input.precomposedStringWithCompatibilityMapping.lowercased()
        for scalar in normalized.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            if CharacterSet.punctuationCharacters.contains(scalar) { continue }
            if CharacterSet.symbols.contains(scalar) { continue }
            output.unicodeScalars.append(scalar)
        }
        return output
    }

    static func dice(_ first: String, _ second: String) -> Double {
        let a = norm(first)
        let b = norm(second)
        if a.isEmpty || b.isEmpty { return 0 }
        if a == b { return 1 }
        if a.contains(b) || b.contains(a) { return 0.86 }
        let ba = bigrams(a)
        let bb = bigrams(b)
        if ba.isEmpty || bb.isEmpty { return 0 }
        let intersection = ba.intersection(bb).count
        return Double(2 * intersection) / Double(ba.count + bb.count)
    }

    static func normIncludes(_ haystack: String, _ needle: String) -> Bool {
        let h = norm(haystack)
        let n = norm(needle)
        return n.count >= 2 && h.contains(n)
    }

    static func scoreCandidate(_ candidate: LyricCandidate, context: LyricMatchContext) -> Double {
        let quotedScore = context.quoted.map { dice(candidate.trackName, $0) }.max() ?? 0
        var score = 0.0
        score += normIncludes(context.rawTitle, candidate.trackName) ? 360 : dice(candidate.trackName, context.clean) * 180
        score += normIncludes(context.rawTitle, candidate.artistName) ? 280 : 0
        score += dice(candidate.artistName, context.artistName) * 180
        score += quotedScore * 300
        if !candidate.albumName.isEmpty && normIncludes(context.rawTitle, candidate.albumName) {
            score += 40
        }

        if context.duration > 0 && candidate.duration > 0 {
            let diff = abs(context.duration - candidate.duration)
            if diff <= 4 {
                score += 130
            } else if diff <= 10 {
                score += 85
            } else if diff <= 25 {
                score += 35
            } else {
                score -= min(diff, 240) * 1.25
            }
            if context.duration > 900 && candidate.duration < 600 {
                score -= 360
            }
        }

        let accompanimentWords = ["伴奏", "karaoke", "instrumental"]
        if containsAny(candidate.trackName, accompanimentWords) && !containsAny(context.rawTitle, accompanimentWords) {
            score -= 120
        }
        let coverWords = ["翻唱", "cover"]
        if containsAny(candidate.trackName, coverWords) && !containsAny(context.rawTitle, coverWords) {
            score -= 80
        }
        return score
    }

    static func qualifies(_ candidate: LyricCandidate, context: LyricMatchContext, score: Double) -> Bool {
        guard score >= 120 else { return false }
        if normIncludes(context.rawTitle, candidate.trackName) {
            return true
        }
        if dice(candidate.trackName, context.clean) >= 0.35 {
            return true
        }
        return context.quoted.contains { dice(candidate.trackName, $0) >= 0.6 }
    }

    // MARK: - Internal helpers

    private static func cleanSegment(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var value = raw.precomposedStringWithCompatibilityMapping
        value = value.replacingOccurrences(of: "#[^\\s#]+", with: " ", options: .regularExpression)
        value = removeEmoji(value)
        value = value.replacingOccurrences(of: "[!！?？.。]+", with: " ", options: .regularExpression)
        value = replaceCJKNoise(value)
        value = replaceLatinNoise(value)
        value = value.replacingOccurrences(
            of: "[0-9]+\\s*(?:首|小时|分钟|mins?|hours?)",
            with: " ",
            options: [.regularExpression, .caseInsensitive]
        )
        value = replaceSeparators(value)
        return collapseWhitespace(value)
    }

    private static func replaceQuoted(_ input: String, keepContent: Bool) -> String {
        guard let regex = cjkQuoteRegex else { return input }
        let range = NSRange(location: 0, length: (input as NSString).length)
        return regex.stringByReplacingMatches(
            in: input,
            options: [],
            range: range,
            withTemplate: keepContent ? " $1 " : " "
        )
    }

    private static func replaceBrackets(_ input: String) -> String {
        guard let regex = bracketRegex else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, options: [], range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        var output = ""
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                output += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }
            let inner = match.numberOfRanges > 1 ? ns.substring(with: match.range(at: 1)) : ""
            output += containsNoise(inner) ? " " : " \(inner) "
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length {
            output += ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
        }
        return output
    }

    private static func compactKeywordParts(_ raw: String) -> [String] {
        let normalized = raw.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "\n", with: " ")
        let quoted = replaceQuoted(normalized, keepContent: true)
        let parts = quoted.components(separatedBy: bracketSplitSet)
        var results: [String] = []
        for part in parts {
            let cleaned = cleanSegment(part)
            if !cleaned.isEmpty && !containsNoise(cleaned) {
                pushUnique(cleaned, into: &results)
            }
        }
        return results
    }

    private static func pushUnique(_ value: String, into list: inout [String]) {
        let normalized = collapseWhitespace(value)
        guard normalized.count >= 2 else { return }
        if list.contains(where: { norm($0) == norm(normalized) }) {
            return
        }
        list.append(normalized)
    }

    private static func containsNoise(_ text: String) -> Bool {
        let lowered = text.lowercased()
        if cjkNoiseTerms.contains(where: { lowered.contains($0.lowercased()) }) {
            return true
        }
        if let regex = latinNoiseRegex {
            let range = NSRange(location: 0, length: (text as NSString).length)
            if regex.firstMatch(in: text, options: [], range: range) != nil {
                return true
            }
        }
        return false
    }

    private static func containsAny(_ text: String, _ words: [String]) -> Bool {
        let lowered = text.lowercased()
        return words.contains { lowered.contains($0.lowercased()) }
    }

    private static func replaceCJKNoise(_ input: String) -> String {
        var value = input
        for term in cjkNoiseTerms where value.contains(term) {
            value = value.replacingOccurrences(of: term, with: " ")
        }
        return value
    }

    private static func replaceLatinNoise(_ input: String) -> String {
        guard let regex = latinNoiseRegex else { return input }
        let range = NSRange(location: 0, length: (input as NSString).length)
        return regex.stringByReplacingMatches(in: input, options: [], range: range, withTemplate: " ")
    }

    private static func removeEmoji(_ input: String) -> String {
        var output = ""
        for scalar in input.unicodeScalars {
            let value = scalar.value
            let isEmoji = (0x1F000...0x1FAFF).contains(value)
                || (0x2600...0x27BF).contains(value)
                || (0x2190...0x21FF).contains(value)
                || (0x2B00...0x2BFF).contains(value)
            if isEmoji {
                output.append(" ")
            } else {
                output.unicodeScalars.append(scalar)
            }
        }
        return output
    }

    private static func replaceSeparators(_ input: String) -> String {
        var output = ""
        for character in input {
            if separatorCharacters.contains(character) {
                output.append(" ")
            } else {
                output.append(character)
            }
        }
        return output
    }

    private static func collapseWhitespace(_ input: String) -> String {
        input.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func bigrams(_ input: String) -> Set<String> {
        let characters = Array(input)
        if characters.count == 1 {
            return [String(characters[0])]
        }
        var result = Set<String>()
        if characters.count < 2 {
            return result
        }
        for index in 0..<(characters.count - 1) {
            result.insert(String(characters[index...index + 1]))
        }
        return result
    }
}
