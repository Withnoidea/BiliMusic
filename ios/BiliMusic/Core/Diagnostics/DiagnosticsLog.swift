import Foundation
import OSLog

/// Lightweight diagnostics that survive a crash without logging credentials.
/// Only redacted, human-readable stage information is written to the file.
final class DiagnosticsLog: @unchecked Sendable {
    static let shared = DiagnosticsLog()

    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.example.bilimusic",
        category: "Diagnostics"
    )
    private let queue = DispatchQueue(label: "BiliMusic.DiagnosticsLog")
    private let fileURL: URL
    private let maxBytes: Int

    init(fileURL: URL = AppPaths.diagnosticsLogFile, maxBytes: Int = 256 * 1024) {
        self.fileURL = fileURL
        self.maxBytes = max(8 * 1024, maxBytes)
    }

    func info(_ message: String) {
        write(level: "INFO", message: message)
    }

    func error(_ message: String) {
        write(level: "ERROR", message: message)
    }

    func recentText(limit: Int = maxBytesForDisplay) -> String {
        let url = fileURL
        let text: String = queue.sync {
            guard let data = try? Data(contentsOf: url), !data.isEmpty else {
                return "暂无诊断日志"
            }
            let decoded = String(decoding: data, as: UTF8.self)
            if decoded.count <= limit {
                return decoded
            }
            return String(decoded.suffix(limit))
        }
        return text
    }

    func clear() {
        let url = fileURL
        queue.sync {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static let maxBytesForDisplay = 64 * 1024

    private func write(level: String, message: String) {
        let safe = DiagnosticsLog.redact(message)
        if level == "ERROR" {
            logger.error("\(safe, privacy: .public)")
        } else {
            logger.info("\(safe, privacy: .public)")
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(stamp)] [\(level)] \(safe)\n"
        let url = fileURL
        let limit = maxBytes
        queue.async { [weak self] in
            self?.append(line, to: url, maxBytes: limit)
        }
    }

    private func append(_ line: String, to url: URL, maxBytes: Int) {
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let newData = Data(line.utf8)
        var existing = (try? Data(contentsOf: url)) ?? Data()
        if existing.count + newData.count > maxBytes {
            let half = existing.suffix(maxBytes / 2)
            if let newline = half.firstIndex(of: 0x0A) {
                existing = Data(half[half.index(after: newline)...])
            } else {
                existing = Data()
            }
        }
        existing.append(newData)
        try? existing.write(to: url, options: .atomic)
    }

    /// Removes query strings, fragments and cookie-like values from a line.
    static func redact(_ message: String) -> String {
        var value = message
        if let range = value.range(of: #"(?i)cookie\s*[:=]\s*[^;\n]+"#, options: .regularExpression) {
            value.replaceSubrange(range, with: "Cookie=<redacted>")
        }
        if let range = value.range(of: #"(?i)(SESSDATA|bili_jct|DedeUserID|DedeUserID__ckMd5)=([^;&\s]+)"#, options: .regularExpression) {
            value.replaceSubrange(range, with: "<redacted>")
        }
        if let range = value.range(of: #"https?://[^\s]+\?[^\s]*"#, options: .regularExpression) {
            let matched = String(value[range])
            if let query = matched.firstIndex(of: "?") {
                value.replaceSubrange(range, with: String(matched[..<query]) + "?<redacted>")
            }
        }
        return value
    }
}
