import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AppModel {
    let client: BiliClient
    let downloads: DownloadService
    let player: PlayerService
    let lyricsService: LyricsService
    let search: SearchViewModel
    let discover: DiscoverViewModel
    let auth: AuthService

    var library: LibraryState
    var settings: AppSettings
    var lyricPreferences: LyricPreferences
    var selectedTab: AppTab = .discover
    var showNowPlaying = false
    var showLogin = false
    var sourceTrack: Track?
    var showPlaylistImport = false
    var playlistImportTarget: UUID?
    var pendingPlaylistReveal: UUID?
    var toastMessage: String?

    var lyricResult: LyricResult?
    var lyricLoading = false
    var lyricError: String?
    var lyricCandidates: [LyricCandidate] = []
    var lyricSearchLoading = false
    var lyricSearchError: String?
    var lyricSearchPresented = false

    @ObservationIgnored private let libraryStore: JSONStateStore<LibraryState>
    @ObservationIgnored private let settingsStore: JSONStateStore<AppSettings>
    @ObservationIgnored private let lyricPreferencesStore: JSONStateStore<LyricPreferences>
    @ObservationIgnored private let playerStateStore: JSONStateStore<PersistedPlayerState>
    @ObservationIgnored private var bootstrapped = false
    @ObservationIgnored private var lyricTask: Task<Void, Never>?
    @ObservationIgnored private var lyricSearchTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init(services: AppServices) {
        self.client = services.client
        self.downloads = services.downloadService
        self.libraryStore = services.libraryStore
        self.settingsStore = services.settingsStore
        self.lyricPreferencesStore = services.lyricPreferencesStore
        self.playerStateStore = services.playerStateStore
        self.library = LibraryState()
        self.settings = AppSettings()
        self.lyricPreferences = LyricPreferences()
        self.lyricsService = LyricsService()
        self.player = PlayerService(client: services.client, downloads: services.downloadService)
        self.search = SearchViewModel(client: services.client)
        self.discover = DiscoverViewModel(client: services.client)
        self.auth = services.authService
        configurePlayer()
    }

    func bootstrap() {
        guard !bootstrapped else { return }
        bootstrapped = true
        DiagnosticsLog.shared.info(
            "应用启动：版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")，Bundle ID \(Bundle.main.bundleIdentifier ?? "?")"
        )
        library = libraryStore.load()
        settings = settingsStore.load()
        lyricPreferences = lyricPreferencesStore.load()
        downloads.prepare()
        player.prepareAudioSession()
        let playerState = playerStateStore.load()
        if !playerState.queue.isEmpty {
            player.restore(state: playerState)
        }
        Task { @MainActor [weak self] in
            await self?.auth.refreshStatus()
        }
    }

    func openLogin() {
        showLogin = true
    }

    private func configurePlayer() {
        player.qualityProvider = { [weak self] in self?.settings.playQuality ?? .high }
        player.autoPlayProvider = { [weak self] in self?.settings.autoPlay ?? true }
        player.onTrackStarted = { [weak self] track in self?.recordRecent(track) }
        player.onTrackChanged = { [weak self] track in self?.handleTrackChanged(track) }
        player.onStateChanged = { [weak self] in
            guard let self else { return }
            self.playerStateStore.save(self.player.exportState())
        }
        downloads.settingsProvider = { [weak self] in self?.settings.downloadQuality ?? .high }
    }

    // MARK: - Registration

    func play(track: Track, in tracks: [Track]? = nil) {
        player.play(track: track, in: tracks)
    }

    func playAll(_ tracks: [Track]) {
        player.playAll(tracks)
    }

    func playNext(_ track: Track) {
        player.playNext(track)
        showToast("将在下一首播放")
    }

    func addToQueue(_ track: Track) {
        player.addToQueue(track)
        showToast("已加入播放队列")
    }

    private func recordRecent(_ track: Track) {
        library.addRecent(track)
        persistLibrary()
    }

    // MARK: - Library

    private func persistLibrary() {
        libraryStore.save(library)
    }

    func isFavorite(_ trackID: String) -> Bool {
        library.isFavorite(trackID)
    }

    func toggleFavorite(_ track: Track) {
        let liked = library.toggleFavorite(track)
        persistLibrary()
        showToast(liked ? "已加入我喜欢" : "已取消喜欢")
    }

    @discardableResult
    func createPlaylist(name: String, detail: String) -> UUID {
        let playlist = library.createPlaylist(name: name, detail: detail)
        persistLibrary()
        showToast("已创建歌单")
        return playlist.id
    }

    func updatePlaylist(id: UUID, name: String, detail: String) {
        library.updatePlaylist(id: id, name: name, detail: detail)
        persistLibrary()
        showToast("歌单已更新")
    }

    func deletePlaylist(id: UUID) {
        library.deletePlaylist(id: id)
        persistLibrary()
        showToast("已删除歌单")
    }

    func addTrack(_ track: Track, toPlaylist id: UUID) {
        let added = library.addTrack(track, toPlaylist: id)
        persistLibrary()
        showToast(added ? "已加入歌单" : "歌曲已在歌单中")
    }

    func removeTrack(_ trackID: String, fromPlaylist id: UUID) {
        library.removeTrack(trackID: trackID, fromPlaylist: id)
        persistLibrary()
    }

    func moveTracks(inPlaylist id: UUID, fromOffsets: IndexSet, toOffset: Int) {
        library.reorderPlaylist(id: id, fromOffsets: fromOffsets, toOffset: toOffset)
        persistLibrary()
    }

    // MARK: - Playlist import

    /// Stage a complete library value and publish it only after the atomic write succeeds.
    func commitReviewedImport(_ tracks: [Track], external: ExternalPlaylist, destination: UUID, createsNew: Bool) -> Bool {
        var updated = library
        if !updated.playlists.contains(where: { $0.id == destination }) {
            guard createsNew else { return false }
            let now = Date()
            updated.playlists.insert(Playlist(id: destination, name: external.name.nilIfEmpty ?? "导入的歌单",
                detail: "从\(external.source.title)导入", coverURL: external.coverURL, tracks: [], createdAt: now, updatedAt: now), at: 0)
        }
        _ = updated.importTracks(tracks, toPlaylist: destination)
        guard libraryStore.save(updated) else { return false }
        library = updated
        return true
    }

    func openPlaylistImport(targetPlaylist: UUID? = nil) {
        playlistImportTarget = targetPlaylist
        showPlaylistImport = true
    }

    /// Creates the destination playlist for an import in a single persisted write.
    @discardableResult
    func importCreatePlaylist(_ external: ExternalPlaylist) -> UUID {
        let name = external.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlist = library.createPlaylist(
            name: name.isEmpty ? "导入的歌单" : name,
            detail: "从\(external.source.title)导入",
            coverURL: external.coverURL
        )
        persistLibrary()
        return playlist.id
    }

    /// Appends a batch of imported tracks, skipping ids already in the playlist.
    @discardableResult
    func importAppendTracks(_ tracks: [Track], toPlaylist id: UUID) -> Int {
        let added = library.importTracks(tracks, toPlaylist: id)
        if added > 0 {
            persistLibrary()
        }
        return added
    }

    @discardableResult
    func importReplaceTrack(inPlaylist id: UUID, oldID: String, with track: Track) -> Bool {
        let replaced = library.replaceTrack(inPlaylist: id, oldID: oldID, with: track)
        if replaced {
            persistLibrary()
        }
        return replaced
    }

    func showPlaylist(_ id: UUID) {
        playlistImportTarget = nil
        showPlaylistImport = false
        pendingPlaylistReveal = id
        selectedTab = .library
    }

    // MARK: - Downloads

    func download(_ track: Track) {
        if downloads.isDownloaded(track.id) {
            showToast("已下载到本地")
            return
        }
        if downloads.hasActiveJob(track.id) {
            showToast("正在下载中")
            return
        }
        downloads.enqueue(track)
        showToast("已加入下载队列")
    }

    func downloadAll(_ tracks: [Track]) {
        var added = 0
        for track in tracks where !downloads.isDownloaded(track.id) && !downloads.hasActiveJob(track.id) {
            downloads.enqueue(track)
            added += 1
        }
        showToast(added > 0 ? "已加入 \(added) 首到下载队列" : "所有歌曲均已下载或正在下载")
    }

    func deleteDownload(trackID: String) {
        downloads.deleteDownload(trackID: trackID)
        showToast("已删除下载")
    }

    // MARK: - Settings

    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        let oldShowLyrics = settings.showLyrics
        mutate(&settings)
        settingsStore.save(settings)
        if settings.showLyrics != oldShowLyrics {
            if settings.showLyrics, let track = player.currentTrack {
                loadLyrics(for: track)
            } else if !settings.showLyrics {
                lyricTask?.cancel()
                lyricResult = nil
                lyricLoading = false
                lyricError = nil
            }
        }
    }

    func clearCache() {
        lyricTask?.cancel()
        lyricResult = nil
        lyricError = nil
        lyricLoading = false
        lyricCandidates = []
        lyricSearchError = nil
        URLCache.shared.removeAllCachedResponses()
        ArtworkLoader.shared.clearCache()
        discover.resetCache()
        Task { @MainActor [weak self] in
            await self?.lyricsService.clearCache()
        }
        showToast("缓存已清除")
    }

    // MARK: - Lyrics

    private func handleTrackChanged(_ track: Track?) {
        lyricTask?.cancel()
        lyricTask = nil
        lyricResult = nil
        lyricError = nil
        lyricLoading = false
        lyricCandidates = []
        lyricSearchError = nil
        if let track, settings.showLyrics {
            loadLyrics(for: track)
        }
    }

    private func loadLyrics(for track: Track) {
        lyricTask?.cancel()
        lyricResult = nil
        lyricError = nil
        lyricLoading = true
        let manual = lyricPreferences.manual[track.id]
        let trackID = track.id
        lyricTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.lyricsService.result(for: track, manual: manual)
                guard !Task.isCancelled, self.player.currentTrack?.id == trackID else { return }
                self.lyricResult = result
                self.lyricLoading = false
                self.lyricError = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.player.currentTrack?.id == trackID else { return }
                self.lyricLoading = false
                self.lyricResult = nil
                self.lyricError = error.localizedDescription
            }
        }
    }

    func lyricOffset(for trackID: String) -> Double {
        lyricPreferences.offsets[trackID] ?? 0
    }

    func adjustLyricOffset(by delta: Double) {
        guard let track = player.currentTrack else { return }
        setLyricOffset(lyricOffset(for: track.id) + delta, for: track.id)
    }

    func setLyricOffset(_ value: Double, for trackID: String) {
        let clamped = min(30, max(-30, value))
        let snapped = (clamped * 2).rounded() / 2
        lyricPreferences.offsets[trackID] = snapped
        lyricPreferencesStore.save(lyricPreferences)
    }

    func hasManualLyric(for trackID: String) -> Bool {
        lyricPreferences.manual[trackID] != nil
    }

    func searchLyrics(query: String) {
        lyricSearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            lyricCandidates = []
            lyricSearchError = nil
            lyricSearchLoading = false
            return
        }
        lyricCandidates = []
        lyricSearchError = nil
        lyricSearchLoading = true
        lyricSearchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let rows = try await self.lyricsService.searchCandidates(query: trimmed)
                guard !Task.isCancelled else { return }
                self.lyricCandidates = rows
                self.lyricSearchLoading = false
                self.lyricSearchError = nil
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.lyricCandidates = []
                self.lyricSearchLoading = false
                self.lyricSearchError = error.localizedDescription
            }
        }
    }

    func chooseLyricCandidate(_ candidate: LyricCandidate) {
        guard let track = player.currentTrack else { return }
        lyricSearchTask?.cancel()
        lyricTask?.cancel()
        lyricSearchLoading = true
        lyricSearchError = nil
        let trackID = track.id
        lyricSearchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await self.lyricsService.fetchResult(for: candidate)
                guard !Task.isCancelled, self.player.currentTrack?.id == trackID else { return }
                self.lyricSearchLoading = false
                guard let result else {
                    self.lyricSearchError = "该候选没有可用歌词，请换一个"
                    return
                }
                self.lyricPreferences.manual[trackID] = result
                self.lyricPreferencesStore.save(self.lyricPreferences)
                self.lyricResult = result
                self.lyricError = nil
                self.lyricLoading = false
                self.lyricSearchPresented = false
                self.showToast("已切换歌词")
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.lyricSearchLoading = false
                self.lyricSearchError = error.localizedDescription
            }
        }
    }

    func resetManualLyric() {
        guard let track = player.currentTrack else { return }
        lyricPreferences.manual.removeValue(forKey: track.id)
        lyricPreferencesStore.save(lyricPreferences)
        lyricSearchPresented = false
        showToast("已恢复自动匹配")
        if settings.showLyrics {
            loadLyrics(for: track)
        }
    }

    // MARK: - External links

    func openInBilibili(bvid: String) {
        guard let url = URL(string: "https://www.bilibili.com/video/\(bvid)") else { return }
        UIApplication.shared.open(url)
    }

    func openUserSpace(mid: String) {
        guard let url = URL(string: "https://space.bilibili.com/\(mid)") else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - Toast

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 1_800_000_000)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.toastMessage = nil
        }
    }
}
