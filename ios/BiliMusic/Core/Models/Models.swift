import Foundation

enum AudioQuality: String, Codable, CaseIterable, Identifiable, Sendable {
    case standard
    case high
    case lossless

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "标准"
        case .high: return "高品质"
        case .lossless: return "无损"
        }
    }
}

enum AppTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

enum LyricAlignment: String, Codable, CaseIterable, Identifiable, Sendable {
    case left
    case center

    var id: String { rawValue }

    var title: String {
        switch self {
        case .left: return "左对齐"
        case .center: return "居中"
        }
    }
}

enum PlayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case sequence
    case loop
    case one
    case shuffle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sequence: return "顺序播放"
        case .loop: return "列表循环"
        case .one: return "单曲循环"
        case .shuffle: return "随机播放"
        }
    }

    var iconName: String {
        switch self {
        case .sequence: return "arrow.right"
        case .loop: return "repeat"
        case .one: return "repeat.1"
        case .shuffle: return "shuffle"
        }
    }

    var next: PlayMode {
        switch self {
        case .sequence: return .loop
        case .loop: return .one
        case .one: return .shuffle
        case .shuffle: return .sequence
        }
    }
}

enum MusicRankingSource: String, Codable, CaseIterable, Identifiable, Sendable {
    case hot
    case original
    case latest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hot: return "热门"
        case .original: return "原创"
        case .latest: return "最新"
        }
    }
}

enum DiscoverSection: String, CaseIterable, Identifiable, Sendable {
    case comprehensive
    case newMusic
    case ranking

    var id: String { rawValue }

    var title: String {
        switch self {
        case .comprehensive: return "综合热歌榜"
        case .newMusic: return "新歌速递"
        case .ranking: return "音乐区排行"
        }
    }
}

enum SearchKind: String, CaseIterable, Identifiable, Sendable {
    case videos
    case users

    var id: String { rawValue }

    var title: String {
        switch self {
        case .videos: return "歌曲 / 视频"
        case .users: return "UP 主"
        }
    }
}

enum AppTab: Hashable, Sendable {
    case discover
    case search
    case library
    case settings
}

struct Track: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var artist: String
    var album: String?
    var coverURL: String?
    var duration: Double
    var bvid: String?
    var aid: String?
    var cid: String?
    var isLocal: Bool = false
    var localFilename: String?
    var audioFormat: String?
    var audioQualityLabel: String?
    var likedAt: Date?
    var playCount: Int?
}

struct Playlist: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var detail: String?
    var coverURL: String?
    var tracks: [Track]
    var createdAt: Date
    var updatedAt: Date
}

struct Tombstone: Codable, Hashable, Sendable {
    let id: String
    let deletedAt: Date
}

struct LibraryState: Codable, Sendable {
    var schemaVersion: Int
    var recentTracks: [Track]
    var favoriteTracks: [Track]
    var playlists: [Playlist]
    var deletedPlaylistIDs: [Tombstone]
    var deletedFavoriteIDs: [Tombstone]

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case recentTracks
        case favoriteTracks
        case playlists
        case deletedPlaylistIDs
        case deletedFavoriteIDs
    }

    init() {
        schemaVersion = 1
        recentTracks = []
        favoriteTracks = []
        playlists = []
        deletedPlaylistIDs = []
        deletedFavoriteIDs = []
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        recentTracks = try container.decodeIfPresent([Track].self, forKey: .recentTracks) ?? []
        favoriteTracks = try container.decodeIfPresent([Track].self, forKey: .favoriteTracks) ?? []
        playlists = try container.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        deletedPlaylistIDs = try container.decodeIfPresent([Tombstone].self, forKey: .deletedPlaylistIDs) ?? []
        deletedFavoriteIDs = try container.decodeIfPresent([Tombstone].self, forKey: .deletedFavoriteIDs) ?? []
    }

    func isFavorite(_ trackID: String) -> Bool {
        favoriteTracks.contains { $0.id == trackID }
    }

    mutating func addRecent(_ track: Track) {
        recentTracks.removeAll { $0.id == track.id }
        recentTracks.insert(track, at: 0)
        if recentTracks.count > 50 {
            recentTracks = Array(recentTracks.prefix(50))
        }
    }

    @discardableResult
    mutating func toggleFavorite(_ track: Track, now: Date = Date()) -> Bool {
        if isFavorite(track.id) {
            favoriteTracks.removeAll { $0.id == track.id }
            if !deletedFavoriteIDs.contains(where: { $0.id == track.id }) {
                deletedFavoriteIDs.append(Tombstone(id: track.id, deletedAt: now))
            }
            return false
        }
        var liked = track
        liked.likedAt = now
        favoriteTracks.removeAll { $0.id == track.id }
        favoriteTracks.insert(liked, at: 0)
        deletedFavoriteIDs.removeAll { $0.id == track.id }
        return true
    }

    @discardableResult
    mutating func createPlaylist(name: String, detail: String = "", now: Date = Date()) -> Playlist {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlist = Playlist(
            id: UUID(),
            name: trimmedName.isEmpty ? "新建歌单" : trimmedName,
            detail: trimmedDetail.isEmpty ? nil : trimmedDetail,
            coverURL: nil,
            tracks: [],
            createdAt: now,
            updatedAt: now
        )
        playlists.insert(playlist, at: 0)
        return playlist
    }

    mutating func updatePlaylist(id: UUID, name: String, detail: String, now: Date = Date()) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty {
            playlists[index].name = trimmedName
        }
        playlists[index].detail = trimmedDetail.isEmpty ? nil : trimmedDetail
        playlists[index].updatedAt = now
    }

    mutating func deletePlaylist(id: UUID, now: Date = Date()) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists.remove(at: index)
        let key = id.uuidString
        if !deletedPlaylistIDs.contains(where: { $0.id == key }) {
            deletedPlaylistIDs.append(Tombstone(id: key, deletedAt: now))
        }
    }

    @discardableResult
    mutating func addTrack(_ track: Track, toPlaylist id: UUID, now: Date = Date()) -> Bool {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return false }
        guard !playlists[index].tracks.contains(where: { $0.id == track.id }) else { return false }
        playlists[index].tracks.append(track)
        playlists[index].updatedAt = now
        return true
    }

    mutating func removeTrack(trackID: String, fromPlaylist id: UUID, now: Date = Date()) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[index].tracks.removeAll { $0.id == trackID }
        playlists[index].updatedAt = now
    }

    mutating func reorderPlaylist(id: UUID, fromOffsets: IndexSet, toOffset: Int, now: Date = Date()) {
        guard let index = playlists.firstIndex(where: { $0.id == id }) else { return }
        var tracks = playlists[index].tracks
        let sortedOffsets = fromOffsets.sorted()
        let moving = sortedOffsets.compactMap { $0 < tracks.count ? tracks[$0] : nil }
        guard !moving.isEmpty else { return }
        for offset in sortedOffsets.reversed() where offset < tracks.count {
            tracks.remove(at: offset)
        }
        let removedBefore = sortedOffsets.filter { $0 < toOffset }.count
        let insertionIndex = max(0, min(tracks.count, toOffset - removedBefore))
        tracks.insert(contentsOf: moving, at: insertionIndex)
        playlists[index].tracks = tracks
        playlists[index].updatedAt = now
    }
}

struct AppSettings: Codable, Sendable {
    var schemaVersion: Int
    var playQuality: AudioQuality
    var downloadQuality: AudioQuality
    var theme: AppTheme
    var autoPlay: Bool
    var showLyrics: Bool
    var lyricFontSize: Double
    var lyricAlignment: LyricAlignment

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case playQuality
        case downloadQuality
        case theme
        case autoPlay
        case showLyrics
        case lyricFontSize
        case lyricAlignment
    }

    init() {
        schemaVersion = 1
        playQuality = .high
        downloadQuality = .high
        theme = .system
        autoPlay = true
        showLyrics = true
        lyricFontSize = 22
        lyricAlignment = .center
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        playQuality = try container.decodeIfPresent(AudioQuality.self, forKey: .playQuality) ?? .high
        downloadQuality = try container.decodeIfPresent(AudioQuality.self, forKey: .downloadQuality) ?? .high
        theme = try container.decodeIfPresent(AppTheme.self, forKey: .theme) ?? .system
        autoPlay = try container.decodeIfPresent(Bool.self, forKey: .autoPlay) ?? true
        showLyrics = try container.decodeIfPresent(Bool.self, forKey: .showLyrics) ?? true
        lyricFontSize = try container.decodeIfPresent(Double.self, forKey: .lyricFontSize) ?? 22
        lyricAlignment = try container.decodeIfPresent(LyricAlignment.self, forKey: .lyricAlignment) ?? .center
    }
}

struct AudioBookmark: Codable, Hashable, Sendable, Identifiable {
    let trackID: String
    var time: Double
    var updatedAt: Date

    var id: String { trackID }
}

struct PersistedPlayerState: Codable, Sendable {
    var schemaVersion: Int
    var queue: [Track]
    var currentID: String?
    var progress: Double
    var mode: PlayMode
    var shuffleOrder: [String]
    var bookmarks: [AudioBookmark]
    var wasPlaying: Bool

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case queue
        case currentID
        case progress
        case mode
        case shuffleOrder
        case bookmarks
        case wasPlaying
    }

    init() {
        schemaVersion = 1
        queue = []
        currentID = nil
        progress = 0
        mode = .sequence
        shuffleOrder = []
        bookmarks = []
        wasPlaying = false
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        queue = try container.decodeIfPresent([Track].self, forKey: .queue) ?? []
        currentID = try container.decodeIfPresent(String.self, forKey: .currentID)
        progress = try container.decodeIfPresent(Double.self, forKey: .progress) ?? 0
        mode = try container.decodeIfPresent(PlayMode.self, forKey: .mode) ?? .sequence
        shuffleOrder = try container.decodeIfPresent([String].self, forKey: .shuffleOrder) ?? []
        bookmarks = try container.decodeIfPresent([AudioBookmark].self, forKey: .bookmarks) ?? []
        wasPlaying = try container.decodeIfPresent(Bool.self, forKey: .wasPlaying) ?? false
    }
}

struct LyricLine: Codable, Hashable, Sendable, Identifiable {
    let time: Double
    let text: String
    var translation: String?

    var id: String { "\(time)|\(text)" }
}

struct LyricResult: Codable, Hashable, Sendable {
    var lines: [LyricLine]
    var synced: Bool
    var instrumental: Bool
    var trackName: String
    var artistName: String
    var sourceId: String
    var source: String?
}

struct LyricCandidate: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var songId: String
    var trackName: String
    var artistName: String
    var albumName: String
    var duration: Double
    var instrumental: Bool
}

struct LyricPreferences: Codable, Sendable {
    var schemaVersion: Int
    var offsets: [String: Double]
    var manual: [String: LyricResult]

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case offsets
        case manual
    }

    init() {
        schemaVersion = 1
        offsets = [:]
        manual = [:]
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        offsets = try container.decodeIfPresent([String: Double].self, forKey: .offsets) ?? [:]
        manual = try container.decodeIfPresent([String: LyricResult].self, forKey: .manual) ?? [:]
    }
}

struct UserSummary: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let name: String
    let avatarURL: String?
    let sign: String
    let fans: Int
    let videoCount: Int
    let level: Int
}

enum DownloadJobState: String, Codable, Sendable {
    case queued
    case resolving
    case downloading
    case completed
    case failed
}

struct DownloadJob: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var track: Track
    var state: DownloadJobState
    var percent: Double?
    var error: String?
    var filename: String?
    var createdAt: Date

    var isActive: Bool {
        state == .queued || state == .resolving || state == .downloading
    }
}

struct DownloadedTrack: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let track: Track
    let filename: String
    let size: Int64
    let downloadedAt: Date
}

struct ResolvedAudio: Sendable {
    let url: URL
    let backupURLs: [URL]
    let headers: [String: String]
    let qualityLabel: String
    let isLosslessFallback: Bool
    let format: String
}
