import Foundation

enum PlaylistImportSource: String, Codable, Sendable, CaseIterable {
    case netease
    case qq

    var title: String {
        switch self {
        case .netease: return "网易云音乐"
        case .qq: return "QQ 音乐"
        }
    }
}

struct PlaylistImportLink: Codable, Hashable, Sendable {
    let source: PlaylistImportSource
    let identifier: String
    let raw: String
}

struct PlaylistImportSong: Codable, Hashable, Sendable {
    let name: String
    let artist: String
    let album: String?
    let duration: Double?
    let externalID: String?
    let source: PlaylistImportSource
}

struct ExternalPlaylist: Codable, Sendable, Identifiable {
    let source: PlaylistImportSource
    let sourceID: String
    let name: String
    let coverURL: String?
    let detail: String?
    let tracks: [PlaylistImportSong]

    var id: String { "\(source.rawValue)-\(sourceID)" }
}

enum MatchConfidence: String, Codable, Sendable {
    case exact
    case cover
    case remix
    case live
    case weak
    case none

    var title: String {
        switch self {
        case .exact: return "精确匹配"
        case .cover: return "翻唱/近似"
        case .remix: return "混音"
        case .live: return "现场"
        case .weak: return "弱匹配"
        case .none: return "不匹配"
        }
    }
}

struct PlaylistMatchCandidate: Codable, Hashable, Sendable, Identifiable {
    let bvid: String?
    let aid: String?
    let title: String
    let uploader: String
    let coverURL: String?
    let duration: Double
    let playCount: Int
    let score: Int
    let confidence: MatchConfidence
    let reason: String

    var id: String {
        if let bvid, !bvid.isEmpty { return bvid }
        if let aid, !aid.isEmpty { return "av\(aid)" }
        return "\(title)-\(uploader)"
    }

    var trackID: String {
        if let bvid, !bvid.isEmpty { return bvid }
        if let aid, !aid.isEmpty { return "av\(aid)" }
        return ""
    }

    var isValid: Bool { !trackID.isEmpty }

    func makeTrack(for song: PlaylistImportSong) -> Track {
        Track(
            id: trackID,
            title: song.name,
            artist: song.artist,
            album: song.album,
            coverURL: coverURL,
            duration: duration > 0 ? duration : (song.duration ?? 0),
            bvid: bvid,
            aid: aid,
            cid: nil,
            playCount: playCount,
            source: song.source.rawValue,
            uploaderName: uploader.isEmpty ? nil : uploader,
            videoTitle: title
        )
    }
}

enum PlaylistImportItemStatus: String, Codable, Equatable, Sendable {
    case pending
    case matching
    case matched
    case needsReview
    case notFound
    case failed
    case skipped

    var title: String {
        switch self {
        case .pending: return "等待匹配"
        case .matching: return "匹配中"
        case .matched: return "已匹配"
        case .needsReview: return "待确认"
        case .notFound: return "未找到"
        case .failed: return "失败"
        case .skipped: return "已跳过"
        }
    }
}

struct PlaylistImportItem: Codable, Identifiable, Sendable {
    let index: Int
    let song: PlaylistImportSong
    var status: PlaylistImportItemStatus
    var candidates: [PlaylistMatchCandidate]
    var selected: PlaylistMatchCandidate?
    var errorMessage: String?

    var id: String { String(index) }

    init(index: Int, song: PlaylistImportSong) {
        self.index = index
        self.song = song
        self.status = .pending
        self.candidates = []
        self.selected = nil
        self.errorMessage = nil
    }
}

enum PlaylistImportPhase: String, Codable, Sendable {
    case idle
    case fetching
    case searching
    case cooldown
    case retrying
    case paused
    case finished
    case cancelled
}

struct PlaylistImportProgress: Equatable, Sendable {
    var total: Int = 0
    var completed: Int = 0
    var matched: Int = 0
    var needsReview: Int = 0
    var notFound: Int = 0
    var failed: Int = 0
    var skipped: Int = 0
    var currentTrackLabel: String = ""
    var phase: PlaylistImportPhase = .idle
    var cooldownSeconds: Int?
}

enum PlaylistImportEvent: Sendable {
    case started(total: Int)
    case item(PlaylistImportItem)
    case progress(PlaylistImportProgress)
}

enum PlaylistImportError: Error, LocalizedError, Equatable, Sendable {
    case invalidLink
    case fetch(String)
    case emptyPlaylist

    var errorDescription: String? {
        switch self {
        case .invalidLink:
            return "无法识别歌单链接，请粘贴网易云或 QQ 音乐歌单链接"
        case .fetch(let message):
            return message
        case .emptyPlaylist:
            return "歌单中没有可导入的歌曲"
        }
    }
}

struct PlaylistImportTiming: Sendable {
    var baseDelayMs: Int = 350
    var jitterMs: Int = 150
    var maxDelayMs: Int = 1500
    var riskCooldownBaseMs: Int = 3000
    var riskCooldownMaxMs: Int = 30000
    var networkRetryDelayMs: Int = 1000
    var maxRiskRetries: Int = 4
    var maxNetworkRetries: Int = 2
    var sleep: @Sendable (Int) async throws -> Void = { milliseconds in
        guard milliseconds > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
    }
    var random: @Sendable (Int) -> Int = { upperBound in
        guard upperBound > 0 else { return 0 }
        return Int.random(in: 0...upperBound)
    }
}
