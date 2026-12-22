import Foundation

struct PlaylistImportParseResult: Sendable, Equatable {
    let links: [PlaylistImportLink]
    let invalidLines: [String]
    let truncated: Bool
}

enum PlaylistImportParser {
    static let maxLinks = 10
    static let maxTracksPerPlaylist = 1000

    static func parse(_ text: String) -> PlaylistImportParseResult {
        var links: [PlaylistImportLink] = []
        var invalidLines: [String] = []
        var seen: Set<String> = []
        var truncated = false

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            guard let link = parseLine(line) else {
                invalidLines.append(line)
                continue
            }
            let key = "\(link.source.rawValue):\(link.identifier)"
            guard !seen.contains(key) else { continue }
            if links.count >= maxLinks {
                truncated = true
                continue
            }
            seen.insert(key)
            links.append(link)
        }
        return PlaylistImportParseResult(links: links, invalidLines: invalidLines, truncated: truncated)
    }

    static func parseLine(_ rawLine: String) -> PlaylistImportLink? {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }

        if let id = firstCapture(#"music\.163\.com/[^?\s]*playlist[^?\s]*\?[^#\s]*[?&]id=(\d+)"#, in: line)
            ?? firstCapture(#"music\.163\.com\S*playlist/(\d+)"#, in: line) {
            return PlaylistImportLink(source: .netease, identifier: id, raw: line)
        }

        if let id = firstCapture(#"y\.qq\.com/base/fcgi-bin/u\?[^#]*\b__=([\w-]+)"#, in: line) {
            return PlaylistImportLink(source: .qq, identifier: id, raw: line)
        }

        if let id = firstCapture(#"y\.qq\.com.*playlist/(\w+)"#, in: line)
            ?? firstCapture(#"y\.qq\.com.*playsquare/(\w+)"#, in: line) {
            return PlaylistImportLink(source: .qq, identifier: id, raw: line)
        }

        if line.allSatisfy(\.isNumber) {
            return PlaylistImportLink(source: .netease, identifier: line, raw: line)
        }
        return nil
    }

    private static func firstCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        guard let match = regex.firstMatch(in: text, options: [], range: fullRange),
              match.numberOfRanges > 1 else {
            return nil
        }
        let range = match.range(at: 1)
        guard range.location != NSNotFound, range.length > 0 else { return nil }
        return nsText.substring(with: range)
    }
}
