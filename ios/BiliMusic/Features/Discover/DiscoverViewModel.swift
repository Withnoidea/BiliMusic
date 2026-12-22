import Foundation
import Observation

struct CachedChart: Codable, Sendable {
    var tracks: [Track]
    var fetchedAt: Date
}

struct DiscoverCache: Codable, Sendable {
    var schemaVersion: Int
    var charts: [String: CachedChart]

    enum CodingKeys: String, CodingKey {
        case schemaVersion
        case charts
    }

    init() {
        schemaVersion = 1
        charts = [:]
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        charts = try container.decodeIfPresent([String: CachedChart].self, forKey: .charts) ?? [:]
    }
}

@MainActor
@Observable
final class DiscoverViewModel {
    var section: DiscoverSection = .comprehensive
    var rankingSource: MusicRankingSource = .hot
    private(set) var tracks: [Track] = []
    private(set) var isLoading = false
    private(set) var isCached = false
    private(set) var hasLoaded = false
    private(set) var cacheDateText: String?
    var errorMessage: String?

    @ObservationIgnored private let client: BiliClient
    @ObservationIgnored private let cacheStore: JSONStateStore<DiscoverCache>
    @ObservationIgnored private var cache: DiscoverCache
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var activeKey = ""

    init(client: BiliClient) {
        self.client = client
        let store = JSONStateStore<DiscoverCache>(
            fileName: "discover-cache.v1.json",
            directory: AppPaths.caches,
            defaultValue: { DiscoverCache() }
        )
        self.cacheStore = store
        self.cache = store.load()
        self.activeKey = "comprehensive"
    }

    func loadIfNeeded() {
        guard !hasLoaded, !isLoading else { return }
        loadSelected()
    }

    func select(section newSection: DiscoverSection) {
        guard newSection != section else { return }
        section = newSection
        loadSelected()
    }

    func selectRanking(_ source: MusicRankingSource) {
        guard source != rankingSource else { return }
        rankingSource = source
        loadSelected()
    }

    func retry() {
        loadSelected()
    }

    func resetCache() {
        cache = DiscoverCache()
        cacheStore.save(cache)
        isCached = false
        cacheDateText = nil
        loadSelected()
    }

    private var selectedKey: String {
        switch section {
        case .comprehensive:
            return "comprehensive"
        case .newMusic:
            return "new-music"
        case .ranking:
            return "ranking-\(rankingSource.rawValue)"
        }
    }

    private func loadSelected() {
        loadTask?.cancel()
        let key = selectedKey
        activeKey = key
        let currentSection = section
        let currentSource = rankingSource

        tracks = []
        errorMessage = nil
        isCached = false
        hasLoaded = false
        isLoading = true
        cacheDateText = nil

        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let fetched: [Track]
                switch currentSection {
                case .comprehensive:
                    let items = try await self.client.fetchComprehensiveRank(ps: 30)
                    fetched = items.compactMap { TrackMapper.musicCenter($0, comprehensive: true) }
                case .newMusic:
                    let items = try await self.client.fetchNewMusic()
                    fetched = items.compactMap { TrackMapper.musicCenter($0, comprehensive: false) }
                case .ranking:
                    let items = try await self.client.fetchMusicRanking(source: currentSource, page: 1, pageSize: 30)
                    fetched = items.compactMap(TrackMapper.ranking)
                }
                if Task.isCancelled { return }
                let enriched = await self.enrichDurations(fetched)
                guard self.activeKey == key, !Task.isCancelled else { return }

                self.tracks = enriched
                self.isCached = false
                self.cacheDateText = nil
                self.errorMessage = nil
                self.hasLoaded = true
                self.isLoading = false
                self.cache.charts[key] = CachedChart(tracks: enriched, fetchedAt: Date())
                self.cacheStore.save(self.cache)
            } catch is CancellationError {
                return
            } catch {
                guard self.activeKey == key, !Task.isCancelled else { return }
                if let cached = self.cache.charts[key], !cached.tracks.isEmpty {
                    self.tracks = cached.tracks
                    self.isCached = true
                    self.errorMessage = nil
                    self.hasLoaded = true
                    self.isLoading = false
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "zh_CN")
                    formatter.dateFormat = "M月d日 HH:mm"
                    self.cacheDateText = formatter.string(from: cached.fetchedAt)
                } else {
                    self.tracks = []
                    self.isCached = false
                    self.cacheDateText = nil
                    self.errorMessage = error.localizedDescription
                    self.hasLoaded = false
                    self.isLoading = false
                }
            }
        }
    }

    private func enrichDurations(_ input: [Track]) async -> [Track] {
        var result = input
        let missing = result.indices.filter { index in
            result[index].duration <= 0 && !(result[index].bvid ?? "").isEmpty
        }
        guard !missing.isEmpty else { return result }

        let client = self.client
        var cursor = 0
        while cursor < missing.count {
            let batch = Array(missing[cursor..<min(cursor + 4, missing.count)])
            cursor += batch.count
            let values = await withTaskGroup(of: (Int, Double).self) { group in
                for index in batch {
                    let bvid = result[index].bvid ?? ""
                    group.addTask {
                        let duration = (try? await client.fetchVideoDuration(bvid: bvid)) ?? 0
                        return (index, duration)
                    }
                }
                var collected: [(Int, Double)] = []
                for await item in group {
                    collected.append(item)
                }
                return collected
            }
            for (index, duration) in values where duration > 0 && index < result.count {
                result[index].duration = duration
            }
        }
        return result
    }
}
