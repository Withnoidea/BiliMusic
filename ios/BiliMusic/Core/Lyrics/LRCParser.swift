import Foundation

enum LRCParser {
    private static let timeTagPattern = "\\[(\\d{1,2}):(\\d{2})(?:([.:])(\\d{1,3}))?\\]"
    private static let metaPattern = "^(ti|ar|al|by|offset|kana|tool|length):"
    private static let bracketedMetaPattern = "^\\[(?:ti|ar|al|by|offset|kana|tool|length):.*\\]$"
    private static let offsetPattern = "\\[offset:([+-]?\\d+)\\]"

    private struct Entry {
        let ms: Int
        let text: String
        let order: Int
    }

    private struct Group {
        let ms: Int
        var text: String
        var translation: String?
    }

    static func parse(_ lrc: String) -> [LyricLine] {
        let fullRange = NSRange(location: 0, length: (lrc as NSString).length)
        let offsetMs: Int
        if let offsetRegex = try? NSRegularExpression(pattern: offsetPattern, options: [.caseInsensitive]),
           let match = offsetRegex.firstMatch(in: lrc, options: [], range: fullRange),
           match.numberOfRanges >= 2 {
            let token = (lrc as NSString).substring(with: match.range(at: 1))
            offsetMs = Int(token) ?? 0
        } else {
            offsetMs = 0
        }

        guard let tagRegex = try? NSRegularExpression(pattern: timeTagPattern),
              let metaRegex = try? NSRegularExpression(pattern: metaPattern, options: [.caseInsensitive]) else {
            return []
        }

        var entries: [Entry] = []
        var order = 0
        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let nsLine = line as NSString
            let range = NSRange(location: 0, length: nsLine.length)
            let matches = tagRegex.matches(in: line, options: [], range: range)
            guard !matches.isEmpty else { continue }

            let text = tagRegex.stringByReplacingMatches(in: line, options: [], range: range, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let textRange = NSRange(location: 0, length: (text as NSString).length)
            if metaRegex.firstMatch(in: text, options: [], range: textRange) != nil {
                continue
            }

            for match in matches {
                guard match.numberOfRanges >= 3 else { continue }
                let minutes = Int(nsLine.substring(with: match.range(at: 1))) ?? 0
                let seconds = Int(nsLine.substring(with: match.range(at: 2))) ?? 0
                var fractionMs = 0
                if match.numberOfRanges >= 5, match.range(at: 4).location != NSNotFound {
                    let fraction = nsLine.substring(with: match.range(at: 4))
                    let separator = nsLine.substring(with: match.range(at: 3))
                    if separator == ":" {
                        fractionMs = Int(fraction) ?? 0
                    } else {
                        var padded = fraction
                        while padded.count < 3 {
                            padded += "0"
                        }
                        fractionMs = Int(String(padded.prefix(3))) ?? 0
                    }
                }
                let totalMs = ((minutes * 60) + seconds) * 1000 + fractionMs
                entries.append(Entry(ms: max(0, totalMs - offsetMs), text: text, order: order))
                order += 1
            }
        }

        let sorted = entries.sorted { left, right in
            if left.ms != right.ms {
                return left.ms < right.ms
            }
            return left.order < right.order
        }

        var groups: [Group] = []
        var indexByMs: [Int: Int] = [:]
        for entry in sorted {
            if let index = indexByMs[entry.ms] {
                if groups[index].text != entry.text {
                    let existing = groups[index].translation?
                        .components(separatedBy: "\n")
                        .contains(entry.text) ?? false
                    if !existing {
                        if let translation = groups[index].translation, !translation.isEmpty {
                            groups[index].translation = translation + "\n" + entry.text
                        } else {
                            groups[index].translation = entry.text
                        }
                    }
                }
            } else {
                indexByMs[entry.ms] = groups.count
                groups.append(Group(ms: entry.ms, text: entry.text, translation: nil))
            }
        }

        return groups.map { group in
            LyricLine(time: Double(group.ms) / 1000.0, text: group.text, translation: group.translation)
        }
    }

    static func plainLines(_ text: String) -> [LyricLine] {
        guard let metaRegex = try? NSRegularExpression(pattern: bracketedMetaPattern, options: [.caseInsensitive]) else {
            return []
        }
        return text.components(separatedBy: .newlines).compactMap { rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return nil }
            let range = NSRange(location: 0, length: (line as NSString).length)
            if metaRegex.firstMatch(in: line, options: [], range: range) != nil {
                return nil
            }
            return LyricLine(time: -1, text: line, translation: nil)
        }
    }

    static func makeResult(
        trackName: String,
        artistName: String,
        sourceId: String,
        content: String,
        instrumental: Bool
    ) -> LyricResult? {
        let syncedLines = parse(content)
        let lines = syncedLines.isEmpty ? plainLines(content) : syncedLines
        if lines.isEmpty && !instrumental {
            return nil
        }
        let source = sourceId.hasPrefix("lrclib:") ? "lrclib" : "qq"
        return LyricResult(
            lines: lines,
            synced: !syncedLines.isEmpty,
            instrumental: instrumental,
            trackName: trackName,
            artistName: artistName,
            sourceId: sourceId,
            source: source
        )
    }

    /// Returns the last synced line whose adjusted timestamp is at or before `time`.
    static func activeIndex(lines: [LyricLine], time: Double, offset: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var result: Int?
        while low <= high {
            let mid = (low + high) / 2
            let effective = lines[mid].time + offset
            if effective <= time {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }
}
