import Foundation
import Observation

@MainActor
@Observable
final class PlaylistImportViewModel {
    var inputText = ""
    private(set) var selectedIDs: Set<String> = []
    private(set) var didCommit = false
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
    @ObservationIgnored private let draftStore: JSONStateStore<ImportReviewDraft>
    @ObservationIgnored private var committedPlaylistID: UUID?
    @ObservationIgnored private var plannedPlaylistID: UUID?

    init(appModel: AppModel, targetPlaylistID: UUID?) {
        self.appModel = appModel
        self.targetPlaylistID = targetPlaylistID
        self.service = PlaylistImportService(client: appModel.client)
        self.draftStore = JSONStateStore(fileName: "import-review-\(targetPlaylistID?.uuidString ?? "new").v1.json", defaultValue: { ImportReviewDraft() })
        let saved = draftStore.load()
        if saved.schemaVersion == 1, saved.targetPlaylistID == targetPlaylistID, !saved.items.isEmpty {
            inputText = saved.inputText
            playlists = saved.playlists
            items = saved.items.map { item in
                var restored = item
                if restored.status == .matching { restored.status = .pending }
                return restored
            }
            selectedIDs = saved.selectedIDs
            committedPlaylistID = saved.committedPlaylistID
            plannedPlaylistID = saved.plannedPlaylistID
            activePlaylistID = saved.committedPlaylistID
            didCommit = saved.committedPlaylistID != nil
            links = PlaylistImportParser.parse(inputText).links
            didComplete = !items.contains { $0.status == .pending || $0.status == .skipped }
            recomputeCounts()
            progress.phase = didComplete ? .finished : .paused
        }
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
        !items.isEmpty && !isFetching && !isMatching && !didComplete && !didCommit && links.isEmpty == false
    }

    // MARK: - Fetch

    func fetchPlaylists() {
        guard !isMatching, !isFetching else { return }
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
        selectedIDs = []
        didCommit = false
        committedPlaylistID = nil
        plannedPlaylistID = nil
        draftStore.save(ImportReviewDraft())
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
            let songs = Array(fetched.flatMap(\.tracks).prefix(1000))
            self.items = songs.enumerated().map { PlaylistImportItem(index: $0.offset, song: $0.element) }
            self.progress = PlaylistImportProgress(total: self.items.count, phase: .idle)
            self.saveDraft()
        }
    }

    // MARK: - Matching

    func startImport() {
        guard !items.isEmpty, !isMatching, !isFetching else { return }
        guard !didCommit else { return }
        let pending = items.filter { $0.status == .pending || $0.status == .skipped }
        guard !pending.isEmpty else { return }
        activeIndexMap = pending.map(\.index)
        beginMatching(songs: pending.map(\.song))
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
            saveDraft()
            Task { await service.pause() }
        }
    }

    func persistReview() { saveDraft() }

    func cancelImport() {
        guard isMatching else { return }
        isMatching = false
        isPaused = false
        matchTask?.cancel()
        Task { await service.cancelMatching() }
        for index in items.indices where items[index].status == .pending || items[index].status == .matching {
            items[index].status = .skipped
        }
        recomputeCounts()
        progress.phase = .cancelled
        progress.cooldownSeconds = nil
        saveDraft()
    }

    func retryFailed() {
        guard !isMatching, !didCommit else { return }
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
            if updated.status == .matched, updated.selected?.isValid == true {
                selectedIDs.insert(updated.id)
            }
            recomputeCounts()
            if progress.completed % 10 == 0 { saveDraft() }
        case .progress(let incoming):
            progress.phase = incoming.phase
            progress.currentTrackLabel = incoming.currentTrackLabel
            progress.cooldownSeconds = incoming.cooldownSeconds
            recomputeCounts()
        }
    }

    private func finishMatching() {
        isMatching = false
        isPaused = false
        recomputeCounts()
        progress.phase = .finished
        progress.cooldownSeconds = nil
        didComplete = true
        saveDraft()
        let matched = progress.matched
        var parts = ["已匹配 \(matched) 首"]
        if progress.needsReview > 0 { parts.append("待确认 \(progress.needsReview) 首") }
        if progress.notFound > 0 { parts.append("未找到 \(progress.notFound) 首") }
        if progress.failed > 0 { parts.append("失败 \(progress.failed) 首") }
        appModel.showToast("匹配完成，请核对：" + parts.joined(separator: "，"))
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

    // MARK: - Review transaction

    var selectedCount: Int { currentDraft().selectedTracks.count }

    func toggleSelection(_ item: PlaylistImportItem) {
        guard !didCommit, !isMatching, item.status == .matched, item.selected?.isValid == true else { return }
        if selectedIDs.contains(item.id) { selectedIDs.remove(item.id) }
        else { selectedIDs.insert(item.id) }
        saveDraft()
    }

    private func currentDraft() -> ImportReviewDraft {
        ImportReviewDraft(inputText: inputText, playlists: playlists, items: items, selectedIDs: selectedIDs,
                          targetPlaylistID: targetPlaylistID, committedPlaylistID: committedPlaylistID, plannedPlaylistID: plannedPlaylistID)
    }

    private func saveDraft() {
        if !draftStore.save(currentDraft()) {
            matchError = "无法保存审核草稿，请保留此页面并检查存储空间"
        }
    }

    func commitSelection() {
        guard !isMatching, !didCommit else { return }
        let tracks = currentDraft().selectedTracks
        guard !tracks.isEmpty, let first = playlists.first else { return }
        let destination: UUID
        if let targetPlaylistID {
            guard appModel.library.playlists.contains(where: { $0.id == targetPlaylistID }) else {
                matchError = "目标歌单不存在，请重新选择"
                return
            }
            destination = targetPlaylistID
        } else {
            destination = plannedPlaylistID ?? UUID()
            plannedPlaylistID = destination
        }
        guard draftStore.save(currentDraft()) else {
            matchError = "无法保存提交记录，未更改资料库，请检查存储空间后重试"
            return
        }
        guard appModel.commitReviewedImport(tracks, external: first, destination: destination, createsNew: targetPlaylistID == nil) else {
            matchError = "无法保存歌单，请检查存储空间后重试"
            return
        }
        activePlaylistID = destination
        committedPlaylistID = destination
        didCommit = true
        saveDraft()
        appModel.showToast("已确认导入 \(tracks.count) 首歌曲")
    }

    // MARK: - Manual matching

    func openManualSearch(for item: PlaylistImportItem) {
        guard !isMatching, !didCommit else { return }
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
        guard !didCommit, candidate.isValid else { return }
        selectedIDs.insert(itemID)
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
        saveDraft()
        closeManualSearch()
    }

    func openImportedPlaylist() {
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
        saveDraft()
    }
}
