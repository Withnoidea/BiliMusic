import Foundation
import Darwin

enum AppPaths {
    static var applicationSupport: URL {
        base(.applicationSupportDirectory).appendingPathComponent("BiliMusic", isDirectory: true)
    }

    static var caches: URL {
        base(.cachesDirectory).appendingPathComponent("BiliMusic", isDirectory: true)
    }

    static var downloads: URL {
        applicationSupport.appendingPathComponent("Downloads", isDirectory: true)
    }

    static var staging: URL {
        downloads.appendingPathComponent(".staging", isDirectory: true)
    }

    static var discoverCacheFile: URL {
        caches.appendingPathComponent("discover-cache.v1.json")
    }

    static var diagnosticsLogFile: URL {
        applicationSupport.appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("diagnostics.log")
    }

    private static func base(_ directory: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: directory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    }

    static func ensureDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}

/// Versioned JSON persistence: write to a temporary file in the same directory, fsync, then rename.
/// A corrupt file is copied aside as `.corrupt-<timestamp>` and the caller gets the default value.
struct VersionedJSONFile<Value: Codable> {
    let url: URL
    private let defaultValue: () -> Value
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(url: URL, defaultValue: @escaping () -> Value) {
        self.url = url
        self.defaultValue = defaultValue
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    func load() -> Value {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return defaultValue()
        }
        do {
            let data = try Data(contentsOf: url)
            return try decoder.decode(Value.self, from: data)
        } catch {
            backupCorruptFile()
            return defaultValue()
        }
    }

    @discardableResult
    func save(_ value: Value) -> Bool {
        do {
            try write(value)
            return true
        } catch {
            return false
        }
    }

    func write(_ value: Value) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder.encode(value)
        let tempURL = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let created = FileManager.default.createFile(atPath: tempURL.path, contents: nil)
        guard created else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            let handle = try FileHandle(forWritingTo: tempURL)
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
            let result = tempURL.path.withCString { source in
                url.path.withCString { destination in
                    rename(source, destination)
                }
            }
            guard result == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }

    private func backupCorruptFile() {
        let directory = url.deletingLastPathComponent()
        let stamp = Int(Date().timeIntervalSince1970)
        var backup = directory.appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
        if FileManager.default.fileExists(atPath: backup.path) {
            backup = directory.appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)-\(UUID().uuidString.prefix(8))")
        }
        try? FileManager.default.copyItem(at: url, to: backup)
    }
}

@MainActor
final class JSONStateStore<Value: Codable> {
    private let file: VersionedJSONFile<Value>

    init(fileName: String, directory: URL = AppPaths.applicationSupport, defaultValue: @escaping () -> Value) {
        self.file = VersionedJSONFile(url: directory.appendingPathComponent(fileName), defaultValue: defaultValue)
    }

    @discardableResult
    func load() -> Value {
        file.load()
    }

    @discardableResult
    func save(_ value: Value) -> Bool {
        file.save(value)
    }
}
