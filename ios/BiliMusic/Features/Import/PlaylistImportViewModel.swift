import Foundation
import Observation

@MainActor
@Observable
final class PlaylistImportViewModel {
    var inputText = ""
    private(set) var links: [PlaylistImportLink] = []
    private(set) var invalidLines: [String] = []
    private(set) var parseTruncated = false
    private(set) var playlists: [ExternalPlaylist] = []
    private(set) var items: [PlaylistImportItem] = []
    private(set) var progress = PlaylistImportProgress()
    private(set) var isFetching = false
    private(set) var isMatching = false
    private(set) var isPaused = false
    private(set) var didComplete = false
    private(set) var activePlaylistID: UUID?
    private(set) var fetchError: String?
    private(set) var matchError: String?

    var manualItemID: String?
    var manualQuery = ""
    private(set) var manualCandidates: [PlaylistMatchCandidate] = []
    private(set) var manualSearchLoading = false
    var manualSearchError: String?

    let targetPlaylistID: UUID?

    @ObservationIgnored private let appModel: AppModel
    @ObservationIgnored private let service: PlaylistImportService
    @ObservationIgnored private var fetchTask: Task<Void, Never>?
    @ObservationIgnored private var matchTask: Task<Void, Never>?
    @ObservationIgnored private var manualTask: Task<Void, Never>?
    @ObservationIgnored private var activeIndexMap: [Int] = []
    @ObservationIgnored private var pendingWrites: [(itemID: String, track: Track)] = []
    @ObservationIgnored private var itemWrittenTrackIDs: [String: String] = [:]

    init(appModel: AppModel, targetPlaylistID: UUID?) {
        self.appModel = appModel
        self.targetPlaylistID = targetPlaylistID
        self.service = PlaylistImportService(client: appModel.client)
    }

    var targetPlaylistName: String? {
        if let activePlaylistID,
           let playlist = appModel.library.playlists.first(where: { $0.id == activePlaylistID }) {
            return playlist.name
        }
        if let targetPlaylistID,
           let playlist = appModel.library.playlists.first(where: { $0.id == targetPlaylistID }) {
            return playlist.name
        }
        return playlists.first?.name
    }

    var createsNewPlaylist: Bool {
        targetPlaylistID == nil && activePlaylistID == nil
    }

    var currentManualItem: PlaylistImportItem? {
        guard let manualItemID else { return nil }
        return items.first(where: { $0.id == manualItemID })
    }

    var canStartImport: Bool {
        !items.isEmpty && !isFetching && !isMatching && !didComplete && links.isEmpty == false
    }

    // MARK: - Fetch

    func fetchPlaylists() {
        let parsed = PlaylistImportParser.parse(inputText)
        links = parsed.links
        invalidLines = parsed.invalidLines
        parseTruncated = parsed.truncated
        guard !links.isEmpty else {
            fetchError = invalidLines.isEmpty ? "请粘贴网易云或 QQ 音乐歌单链接" : "没有可识别的歌单链接"
            return
        }
        fetchTask?.cancel()
        fetchError = nil
        matchError = nil
        playlists = []
        items = []
        pendingWrites = []
        itemWrittenTrackIDs = [:]
        activePlaylistID = nil
        didComplete = false
        isMatching = false
        isPaused = false
        progress = PlaylistImportProgress(phase: .fetching)
        isFetching = true

        let linksToFetch = links
        let service = self.service
        fetchTask = Task { @MainActor [weak self] in
            var fetched: [ExternalPlaylist] = []
            var errors: [String] = []
            for link in linksToFetch {
                if Task.isCancelled { break }
                do {
                    fetched.append(try await service.fetchPlaylist(link: link))
                } catch is CancellationError {
                    break
                } catch {
                    errors.append(error.localizedDescription)
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.isFetching = false
            self.playlists = fetched
            self.fetchError = errors.isEmpty ? nil : errors.joined(separator: "\n")
            guard !fetched.isEmpty else {
                self.progress = PlaylistImportProgress(phase: .idle)
                self.items = []
                return
            }
            let songs = fetched.flatMap(\.tracks)
            self.items = songs.enumerated().map { PlaylistImportItem(index: $0.offset, song: $0.element) }
            self.progress = PlaylistImportProgress(total: self.items.count, phase: .idle)
        }
    }

    // MARK: - Matching

    func startImport() {
        guard !items.isEmpty, !isMatching, !isFetching else { return }
        guard ensureTargetPlaylist() != nil else {
            matchError = "目标歌单不存在或无法创建"
            return
        }
        activeIndexMap = items.map(\.index)
        beginMatching(songs: items.map(\.song))
    }

    func togglePause() {
        guard isMatching else { return }
        if isPaused {
            isPaused = false
            progress.phase = .searching
            Task { await service.resume() }
        } else {
            isPaused = true
            progress.phase = .paused
            flushPendingWrites()
            Task { await service.pause() }
        }
    }

    func cancelImport() {
        guard isMatching else { return }
        isMatching = false
        isPaused = false
        matchTask?.cancel()
        Task { await service.cancelMatching() }
        flushPendingWrites()
        for index in items.indices where items[index].status == .pending || items[index].status == .matching {
            items[index].status = .skipped
        }
        recomputeCounts()
        progress.phase = .cancelled
        progress.cooldownSeconds = nil
    }

    func retryFailed() {
        guard !isMatching else { return }
        let failedIndices = items.indices.filter { items[$0].status == .failed }
        guard !failedIndices.isEmpty else { return }
        for index in failedIndices {
            items[index].status = .pending
            items[index].selected = nil
            items[index].candidates = []
            items[index].errorMessage = nil
        }
        recomputeCounts()
        activeIndexMap = failedIndices.map { items[$0].index }
        let songs = failedIndices.map { items[$0].song }
        didComplete = false
        beginMatching(songs: songs)
    }

    private func beginMatching(songs: [PlaylistImportSong]) {
        matchTask?.cancel()
        isMatching = true
        isPaused = false
        didComplete = false
        matchError = nil
        progress.phase = .searching
        progress.cooldownSeconds = nil
        let service = self.service
        matchTask = Task { @MainActor [weak self] in
            _ = await service.match(songs: songs) { [weak self] event in
                await self?.handle(event: event)
            }
            guard let self, !Task.isCancelled else { return }
            self.finishMatching()
        }
    }

    private func handle(event: PlaylistImportEvent) {
        guard isMatching else { return }
        switch event {
        case .started:
            progress.phase = .searching
        case .item(let incoming):
            let globalIndex = activeIndexMap.indices.contains(incoming.index)
                ? activeIndexMap[incoming.index]
                : incoming.index
            guard let index = items.firstIndex(where: { $0.index == globalIndex }) else { return }
            var updated = items[index]
            updated.status = incoming.status
            updated.candidates = incoming.candidates
            updated.selected = incoming.selected
            updated.errorMessage = incoming.errorMessage
            items[index] = updated
            if updated.status == .matched, let selected = updated.selected {
                enqueueWriteIfNeeded(item: updated, candidate: selected)
            }
            recomputeCounts()
        case .progress(let incoming):
            progress.phase = incoming.phase
            progress.currentTrackLabel = incoming.currentTrackLabel
            progress.cooldownSeconds = incoming.cooldownSeconds
            recomputeCounts()
        }
    }

    private func finishMatching() {
        flushPendingWrites()
        isMatching = false
        isPaused = false
        recomputeCounts()
        progress.phase = .finished
        progress.cooldownSeconds = nil
        didComplete = true
        let matched = progress.matched
        var parts = ["已匹配 \(matched) 首"]
        if progress.needsReview > 0 { parts.append("待确认 \(progress.needsReview) 首") }
        if progress.notFound > 0 { parts.append("未找到 \(progress.notFound) 首") }
        if progress.failed > 0 { parts.append("失败 \(progress.failed) 首") }
        appModel.showToast("导入完成：" + parts.joined(separator: "，"))
    }

    private func recomputeCounts() {
        progress.total = items.count
        progress.matched = items.filter { $0.status == .matched }.count
        progress.needsReview = items.filter { $0.status == .needsReview }.count
        progress.notFound = items.filter { $0.status == .notFound }.count
        progress.failed = items.filter { $0.status == .failed }.count
        progress.skipped = items.filter { $0.status == .skipped }.count
        let finishedStatuses: Set<PlaylistImportItemStatus> = [.matched, .needsReview, .notFound, .failed, .skipped]
        progress.completed = items.filter { finishedStatuses.contains($0.status) }.count
    }

    // MARK: - Writing to the app library

    @discardableResult
    private func ensureTargetPlaylist() -> UUID? {
        if let targetPlaylistID {
            guard appModel.library.playlists.contains(where: { $0.id == targetPlaylistID }) else {
                return nil
            }
            if activePlaylistID == nil {
                activePlaylistID = targetPlaylistID
            }
            return targetPlaylistID
        }
        if let activePlaylistID,
           appModel.library.playlists.contains(where: { $0.id == activePlaylistID }) {
            return activePlaylistID
        }
        guard let first = playlists.first else { return nil }
        let id = appModel.importCreatePlaylist(first)
        activePlaylistID = id
        return id
    }

    private func enqueueWriteIfNeeded(item: PlaylistImportItem, candidate: PlaylistMatchCandidate) {
        guard itemWrittenTrackIDs[item.id] == nil,
              !pendingWrites.contains(where: { $0.itemID == item.id }) else {
            return
        }
        let track = candidate.makeTrack(for: item.song)
        guard !track.id.isEmpty else { return }
        pendingWrites.append((item.id, track))
        if pendingWrites.count >= 10 {
            flushPendingWrites()
        }
    }

    private func flushPendingWrites() {
        guard !pendingWrites.isEmpty, let playlistID = ensureTargetPlaylist() else { return }
        let writes = pendingWrites
        pendingWrites.removeAll()
        _ = appModel.importAppendTracks(writes.map { $0.track }, toPlaylist: playlistID)
        for write in writes {
            itemWrittenTrackIDs[write.itemID] = write.track.id
        }
    }

    // MARK: - Manual matching

    func openManualSearch(for item: PlaylistImportItem) {
        guard !isMatching else { return }
        manualItemID = item.id
        let cleaned = PlaylistMatchEngine.cleanTitle(item.song.name)
        let title = cleaned.isEmpty ? item.song.name : cleaned
        let artist = PlaylistMatchEngine.primaryArtist(item.song.artist)
        manualQuery = [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
        manualCandidates = item.candidates
        manualSearchError = nil
        if manualCandidates.isEmpty {
            searchManualCandidates()
        }
    }

    func closeManualSearch() {
        manualTask?.cancel()
        manualTask = nil
        manualItemID = nil
        manualCandidates = []
        manualSearchError = nil
        manualSearchLoading = false
    }

    func searchManualCandidates() {
        guard let itemID = manualItemID,
              let item = items.first(where: { $0.id == itemID }) else {
            return
        }
        let keyword = manualQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            manualCandidates = []
            manualSearchError = "请输入搜索关键词"
            return
        }
        manualTask?.cancel()
        manualSearchLoading = true
        manualSearchError = nil
        let service = self.service
        let song = item.song
        manualTask = Task { @MainActor [weak self] in
            do {
                let candidates = try await service.searchManualCandidates(query: keyword, song: song)
                guard let self, !Task.isCancelled, self.manualItemID == itemID else { return }
                self.manualCandidates = candidates
                self.manualSearchLoading = false
            } catch is CancellationError {
                return
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.manualSearchLoading = false
                self.manualSearchError = error.localizedDescription
            }
        }
    }

    func selectCandidate(_ candidate: PlaylistMatchCandidate, for itemID: String) {
        guard !isMatching,
              let index = items.firstIndex(where: { $0.id == itemID }) else {
            return
        }
        flushPendingWrites()
        guard let playlistID = ensureTargetPlaylist() else {
            manualSearchError = "目标歌单不存在"
            return
        }
        let song = items[index].song
        let newTrack = candidate.makeTrack(for: song)
        guard !newTrack.id.isEmpty else { return }

        let previousTrackID = itemWrittenTrackIDs[itemID] ?? items[index].selected?.trackID
        if let previousTrackID, previousTrackID != newTrack.id {
            let replaced = appModel.importReplaceTrack(inPlaylist: playlistID, oldID: previousTrackID, with: newTrack)
            if !replaced {
                _ = appModel.importAppendTracks([newTrack], toPlaylist: playlistID)
            }
        } else if previousTrackID == newTrack.id {
            _ = appModel.importReplaceTrack(inPlaylist: playlistID, oldID: newTrack.id, with: newTrack)
        } else {
            _ = appModel.importAppendTracks([newTrack], toPlaylist: playlistID)
        }
        itemWrittenTrackIDs[itemID] = newTrack.id
        items[index].selected = candidate
        if !items[index].candidates.contains(where: { $0.id == candidate.id }) {
            items[index].candidates.insert(candidate, at: 0)
        }
        items[index].status = .matched
        items[index].errorMessage = nil
        recomputeCounts()
        if didComplete {
            progress.phase = .finished
        }
        closeManualSearch()
    }

    func openImportedPlaylist() {
        flushPendingWrites()
        if let activePlaylistID {
            appModel.showPlaylist(activePlaylistID)
        }
    }

    func handleDismissed() {
        fetchTask?.cancel()
        manualTask?.cancel()
        if isMatching {
            isMatching = false
            isPaused = false
            matchTask?.cancel()
            Task { await service.cancelMatching() }
        }
        flushPendingWrites()
    }
}
