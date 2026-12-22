import Foundation
import Observation

@MainActor
@Observable
final class SearchViewModel {
    var query: String = ""
    var kind: SearchKind = .music
    private(set) var videos: [Track] = []
    private(set) var users: [UserSummary] = []
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    private(set) var hasMore = false
    private(set) var totalResults = 0
    var errorMessage: String?

    @ObservationIgnored private let client: BiliClient
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var currentPage = 0
    @ObservationIgnored private var totalPages = 1

    init(client: BiliClient) {
        self.client = client
    }

    func setQuery(_ text: String) {
        query = text
        debounceTask?.cancel()
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            generation += 1
            videos = []
            users = []
            errorMessage = nil
            isLoading = false
            isLoadingMore = false
            hasMore = false
            totalResults = 0
            currentPage = 0
            totalPages = 1
            return
        }
        debounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 300_000_000)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.startNewSearch()
        }
    }

    func setKind(_ newKind: SearchKind) {
        guard newKind != kind else { return }
        kind = newKind
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            debounceTask?.cancel()
            startNewSearch()
        }
    }

    func retry() {
        startNewSearch()
    }

    func loadMoreVideosIfNeeded(currentID: String) {
        guard kind != .users, videos.last?.id == currentID else { return }
        loadMore()
    }

    func loadMoreUsersIfNeeded(currentID: String) {
        guard kind == .users, users.last?.id == currentID else { return }
        loadMore()
    }

    func loadMore() {
        guard hasMore, !isLoading, !isLoadingMore else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let currentGeneration = generation
        let nextPage = currentPage + 1
        let currentKind = kind
        isLoadingMore = true
        errorMessage = nil
        searchTask = Task { @MainActor [weak self] in
            await self?.load(
                keyword: trimmed,
                kind: currentKind,
                page: nextPage,
                generation: currentGeneration,
                replace: false
            )
        }
    }

    private func startNewSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        debounceTask?.cancel()
        searchTask?.cancel()
        generation += 1
        let currentGeneration = generation
        let currentKind = kind
        videos = []
        users = []
        errorMessage = nil
        isLoading = true
        isLoadingMore = false
        hasMore = false
        totalResults = 0
        currentPage = 0
        totalPages = 1
        searchTask = Task { @MainActor [weak self] in
            await self?.load(
                keyword: trimmed,
                kind: currentKind,
                page: 1,
                generation: currentGeneration,
                replace: true
            )
        }
    }

    private func load(keyword: String, kind: SearchKind, page: Int, generation: Int, replace: Bool) async {
        do {
            switch kind {
            case .music:
                let result = try await client.searchVideos(
                    keyword: keyword,
                    page: page,
                    pageSize: 20,
                    tids: 3,
                    order: "totalrank",
                    duration: 1
                )
                guard generation == self.generation, kind == self.kind else { return }
                let mapped = result.items.compactMap(TrackMapper.searchVideo)
                if replace {
                    videos = mapped
                } else {
                    let existing = Set(videos.map(\.id))
                    videos.append(contentsOf: mapped.filter { !existing.contains($0.id) })
                }
                totalResults = result.totalResults
                currentPage = result.page
                totalPages = result.totalPages
                hasMore = currentPage < totalPages
            case .videos:
                let result = try await client.searchVideos(keyword: keyword, page: page, pageSize: 20)
                guard generation == self.generation, kind == self.kind else { return }
                let mapped = result.items.compactMap(TrackMapper.searchVideo)
                if replace {
                    videos = mapped
                } else {
                    let existing = Set(videos.map(\.id))
                    videos.append(contentsOf: mapped.filter { !existing.contains($0.id) })
                }
                totalResults = result.totalResults
                currentPage = result.page
                totalPages = result.totalPages
                hasMore = currentPage < totalPages
            case .users:
                let result = try await client.searchUsers(keyword: keyword, page: page, pageSize: 20)
                guard generation == self.generation, kind == self.kind else { return }
                let mapped = result.items.compactMap(TrackMapper.searchUser)
                if replace {
                    users = mapped
                } else {
                    let existing = Set(users.map(\.id))
                    users.append(contentsOf: mapped.filter { !existing.contains($0.id) })
                }
                totalResults = result.totalResults
                currentPage = result.page
                totalPages = result.totalPages
                hasMore = currentPage < totalPages
            }
            if generation == self.generation {
                errorMessage = nil
            }
        } catch is CancellationError {
            return
        } catch {
            guard generation == self.generation else { return }
            errorMessage = error.localizedDescription
        }
        if generation == self.generation {
            isLoading = false
            isLoadingMore = false
        }
    }
}
