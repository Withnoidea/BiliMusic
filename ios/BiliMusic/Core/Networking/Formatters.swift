import Foundation

enum Formatters {
    static func parseDuration(_ raw: String?) -> Double {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return 0
        }
        if raw.contains(":") {
            let parts = raw.split(separator: ":").map { Double($0) ?? 0 }
            let value = parts.reduce(0.0) { $0 * 60 + $1 }
            return value.isFinite ? max(0, value) : 0
        }
        let value = Double(raw) ?? 0
        return value.isFinite ? max(0, value) : 0
    }

    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "--:--" }
        return time(seconds)
    }

    static func sanitizePlayCount(_ raw: FlexibleString?) -> Int? {
        guard let raw = raw?.value.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasSuffix("亿") {
            let number = Double(raw.dropLast()) ?? 0
            return Int(number * 100_000_000)
        }
        if raw.hasSuffix("万") {
            let number = Double(raw.dropLast()) ?? 0
            return Int(number * 10_000)
        }
        if let int = Int(raw) {
            return int
        }
        if let double = Double(raw) {
            return Int(double)
        }
        return nil
    }

    static func compactCount(_ value: Int?) -> String {
        guard let value else { return "—" }
        if value >= 100_000_000 {
            return String(format: "%.1f亿", Double(value) / 100_000_000)
        }
        if value >= 10_000 {
            return String(format: "%.1f万", Double(value) / 10_000)
        }
        return String(value)
    }

    static func stripHTML(_ raw: String) -> String {
        var value = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let entities: [(String, String)] = [
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&#x27;", "'"),
            ("&apos;", "'"),
            ("&nbsp;", " ")
        ]
        for (entity, replacement) in entities {
            value = value.replacingOccurrences(of: entity, with: replacement)
        }
        value = decodeNumericEntities(value)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeNumericEntities(_ input: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "&#(x[0-9A-Fa-f]+|[0-9]+);") else {
            return input
        }
        let nsInput = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: nsInput.length))
        guard !matches.isEmpty else { return input }
        var result = input
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2 else { continue }
            let token = nsInput.substring(with: match.range(at: 1))
            let value: UInt32?
            if token.lowercased().hasPrefix("x") {
                value = UInt32(token.dropFirst(), radix: 16)
            } else {
                value = UInt32(token)
            }
            guard let scalarValue = value,
                  let scalar = UnicodeScalar(scalarValue),
                  let range = Range(match.range(at: 0), in: result) else {
                continue
            }
            result.replaceSubrange(range, with: String(Character(scalar)))
        }
        return result
    }

    static func normalizeHTTPS(_ raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        var value = trimmed
        if value.hasPrefix("//") {
            value = "https:" + value
        } else if value.hasPrefix("http://") {
            value = "https://" + value.dropFirst("http://".count)
        } else if !value.hasPrefix("https://") {
            value = "https://" + value
        }
        return URL(string: value)
    }

    static func normalizeCoverURL(_ raw: String?) -> String? {
        normalizeHTTPS(raw)?.absoluteString
    }
}
