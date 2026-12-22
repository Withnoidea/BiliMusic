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

private enum RecommendedSourceResult: Sendable {
    case recommend([BiliRecommendVideo]?)
    case newMusic([BiliMusicCenterItem]?)
    case ranking([BiliMusicCenterItem]?)
}

private struct RecommendedFetchResult: Sendable {
    let tracks: [Track]
    let resetSeen: Bool
    let didSucceed: Bool
}

@MainActor
@Observable
final class DiscoverViewModel {
    static let freshTTL: TimeInterval = 30 * 60
    static let expiryTTL: TimeInterval = 7 * 24 * 60 * 60
    static let recommendedLimit = 30

    var section: DiscoverSection = .recommended
    var rankingSource: MusicRankingSource = .hot
    private(set) var tracks: [Track] = []
    private(set) var isLoading = false
    private(set) var isCached = false
    private(set) var hasLoaded = false
    private(set) var cacheDateText: String?
    var errorMessage: String?

    @ObservationIgnored private let client: BiliClient
    @ObservationIgnored private let cacheStore: JSONStateStore<DiscoverCache>
    @ObservationIgnored private let nowProvider: @Sendable () -> Date
    @ObservationIgnored private var cache: DiscoverCache
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var activeKey = "recommended"
    @ObservationIgnored private var recommendSeed = 1
    @ObservationIgnored private var seenRecommendedIDs: Set<String> = []
    @ObservationIgnored private var durationCache: [String: Double] = [:]

    init(
        client: BiliClient,
        cacheDirectory: URL = AppPaths.caches,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        self.nowProvider = now
        let store = JSONStateStore<DiscoverCache>(
            fileName: "discover-cache.v1.json",
            directory: cacheDirectory,
            defaultValue: { DiscoverCache() }
        )
        self.cacheStore = store
        self.cache = store.load()
        self.activeKey = "recommended"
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
        loadSelected(forceNetwork: true)
    }

    /// Fetches a fresh batch of recommendations, excluding tracks already shown.
    func refreshRecommended() {
        recommendSeed += 1
        if section != .recommended {
            section = .recommended
        }
        loadSelected(forceNetwork: true)
    }

    func resetCache() {
        cache = DiscoverCache()
        cacheStore.save(cache)
        seenRecommendedIDs.removeAll()
        recommendSeed = 1
        isCached = false
        cacheDateText = nil
        loadSelected(forceNetwork: true)
    }

    private var selectedKey: String {
        switch section {
        case .recommended:
            return "recommended"
        case .comprehensive:
            return "comprehensive"
        case .newMusic:
            return "new-music"
        case .ranking:
            return "ranking-\(rankingSource.rawValue)"
        }
    }

    private func validCachedChart(for key: String, now: Date) -> CachedChart? {
        guard let chart = cache.charts[key], !chart.tracks.isEmpty else { return nil }
        return now.timeIntervalSince(chart.fetchedAt) <= Self.expiryTTL ? chart : nil
    }

    private func loadSelected(forceNetwork: Bool = false) {
        loadTask?.cancel()
        let key = selectedKey
        activeKey = key
        let currentSection = section
        let currentSource = rankingSource
        let now = nowProvider()
        let cached = validCachedChart(for: key, now: now)

        errorMessage = nil
        isCached = false
        cacheDateText = nil
        hasLoaded = false

        let usingCached: Bool
        if !forceNetwork, let cached {
            tracks = Self.deduplicatedByID(cached.tracks)
            isCached = true
            cacheDateText = formattedCacheDate(cached.fetchedAt)
            hasLoaded = true
            if currentSection == .recommended {
                seenRecommendedIDs.formUnion(cached.tracks.map(\.id))
            }
            let age = now.timeIntervalSince(cached.fetchedAt)
            if age < Self.freshTTL {
                isLoading = false
                return
            }
            isLoading = true
            usingCached = true
        } else {
            tracks = []
            isLoading = true
            usingCached = false
        }

        let seed = recommendSeed
        loadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let fetched: [Track]
                switch currentSection {
                case .recommended:
                    let excluding = self.seenRecommendedIDs
                    let result = await self.fetchRecommended(seed: seed, excluding: excluding)
                    guard self.activeKey == key, !Task.isCancelled else { return }
                    guard result.didSucceed else { throw BiliError.network }
                    if result.resetSeen || result.tracks.isEmpty {
                        self.seenRecommendedIDs.removeAll()
                    }
                    self.seenRecommendedIDs.formUnion(result.tracks.map(\.id))
                    fetched = result.tracks
                case .comprehensive:
                    let items = try await self.client.fetchComprehensiveRank(ps: Self.recommendedLimit)
                    let mapped = items
                        .compactMap { TrackMapper.musicCenter($0, comprehensive: true) }
                        .filter {
                            MusicFeedFilter.acceptsMusicCenter(
                                title: $0.videoTitle ?? $0.title,
                                duration: $0.duration
                            )
                        }
                    fetched = await self.enrichDurations(mapped)
                case .newMusic:
                    let items = try await self.client.fetchNewMusic()
                    let mapped = items
                        .compactMap { TrackMapper.musicCenter($0, comprehensive: false) }
                        .filter {
                            MusicFeedFilter.acceptsMusicCenter(
                                title: $0.videoTitle ?? $0.title,
                                duration: $0.duration
                            )
                        }
                    fetched = await self.enrichDurations(mapped)
                case .ranking:
                    let items = try await self.client.fetchMusicRanking(
                        source: currentSource,
                        page: 1,
                        pageSize: Self.recommendedLimit
                    )
                    fetched = await self.enrichDurations(items.compactMap(TrackMapper.ranking))
                }
                guard self.activeKey == key, !Task.isCancelled else { return }
                let finalTracks = Self.deduplicatedByID(fetched)
                self.tracks = finalTracks
                self.isCached = false
                self.cacheDateText = nil
                self.errorMessage = nil
                self.hasLoaded = true
                self.isLoading = false
                self.cache.charts[key] = CachedChart(tracks: finalTracks, fetchedAt: self.nowProvider())
                self.cacheStore.save(self.cache)
            } catch is CancellationError {
                return
            } catch {
                guard self.activeKey == key, !Task.isCancelled else { return }
                let fallback = self.validCachedChart(for: key, now: self.nowProvider())
                if usingCached, !self.tracks.isEmpty {
                    self.isCached = true
                    if self.cacheDateText == nil, let cached = fallback {
                        self.cacheDateText = self.formattedCacheDate(cached.fetchedAt)
                    }
                    self.errorMessage = nil
                    self.hasLoaded = true
                    self.isLoading = false
                } else if let cached = fallback {
                    self.tracks = Self.deduplicatedByID(cached.tracks)
                    self.isCached = true
                    self.cacheDateText = self.formattedCacheDate(cached.fetchedAt)
                    self.errorMessage = nil
                    self.hasLoaded = true
                    self.isLoading = false
                    if currentSection == .recommended {
                        self.seenRecommendedIDs.formUnion(cached.tracks.map(\.id))
                    }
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

    // MARK: - Recommendations

    private func fetchRecommended(seed: Int, excluding: Set<String>) async -> RecommendedFetchResult {
        let client = self.client
        let limit = Self.recommendedLimit
        let combined: (
            rcmd: [BiliRecommendVideo]?,
            new: [BiliMusicCenterItem]?,
            rank: [BiliMusicCenterItem]?
        ) = await withTaskGroup(of: RecommendedSourceResult.self) { group in
            group.addTask {
                .recommend(try? await client.fetchRecommendVideos(seed: seed, ps: limit))
            }
            group.addTask {
                .newMusic(try? await client.fetchNewMusic())
            }
            group.addTask {
                .ranking(try? await client.fetchComprehensiveRank(ps: limit))
            }
            var rcmd: [BiliRecommendVideo]?
            var newMusic: [BiliMusicCenterItem]?
            var rank: [BiliMusicCenterItem]?
            for await result in group {
                switch result {
                case .recommend(let value):
                    rcmd = value
                case .newMusic(let value):
                    newMusic = value
                case .ranking(let value):
                    rank = value
                }
            }
            return (rcmd, newMusic, rank)
        }

        let didSucceed = combined.rcmd != nil || combined.new != nil || combined.rank != nil
        guard didSucceed else {
            return RecommendedFetchResult(tracks: [], resetSeen: false, didSucceed: false)
        }

        let rcmdItems = combined.rcmd ?? []
        let newItems = combined.new ?? []
        let rankItems = combined.rank ?? []

        var tracks = buildRecommended(
            rcmd: rcmdItems,
            newMusic: newItems,
            comprehensive: rankItems,
            excluding: excluding
        )
        var resetSeen = false
        if tracks.isEmpty, !excluding.isEmpty {
            tracks = buildRecommended(
                rcmd: rcmdItems,
                newMusic: newItems,
                comprehensive: rankItems,
                excluding: []
            )
            resetSeen = true
        }
        return RecommendedFetchResult(tracks: tracks, resetSeen: resetSeen, didSucceed: true)
    }

    private func buildRecommended(
        rcmd: [BiliRecommendVideo],
        newMusic: [BiliMusicCenterItem],
        comprehensive: [BiliMusicCenterItem],
        excluding: Set<String>
    ) -> [Track] {
        let primary = MusicFeedFilter
            .filterRecommendVideos(rcmd, excluding: excluding)
            .compactMap(TrackMapper.recommend)
        let newTracks = newMusic
            .compactMap { TrackMapper.musicCenter($0, comprehensive: false) }
            .filter {
                MusicFeedFilter.acceptsMusicCenter(
                    title: $0.videoTitle ?? $0.title,
                    duration: $0.duration
                )
            }
        let rankTracks = comprehensive
            .compactMap { TrackMapper.musicCenter($0, comprehensive: true) }
            .filter {
                MusicFeedFilter.acceptsMusicCenter(
                    title: $0.videoTitle ?? $0.title,
                    duration: $0.duration
                )
            }

        var result: [Track] = []
        var seen = excluding
        func append(_ track: Track) {
            guard result.count < Self.recommendedLimit else { return }
            guard seen.insert(track.id).inserted else { return }
            result.append(track)
        }

        for track in primary {
            append(track)
        }
        var newIndex = 0
        var rankIndex = 0
        while result.count < Self.recommendedLimit,
              newIndex < newTracks.count || rankIndex < rankTracks.count {
            if newIndex < newTracks.count {
                append(newTracks[newIndex])
                newIndex += 1
            }
            if result.count >= Self.recommendedLimit { break }
            if rankIndex < rankTracks.count {
                append(rankTracks[rankIndex])
                rankIndex += 1
            }
        }
        return result
    }

    // MARK: - Helpers

    static func deduplicatedByID(_ input: [Track]) -> [Track] {
        var seen = Set<String>()
        var result: [Track] = []
        result.reserveCapacity(input.count)
        for track in input where seen.insert(track.id).inserted {
            result.append(track)
        }
        return result
    }

    private func formattedCacheDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private func enrichDurations(_ input: [Track]) async -> [Track] {
        var result = input
        var missing: [Int] = []
        for index in result.indices {
            if result[index].duration > 0 { continue }
            let bvid = result[index].bvid ?? ""
            guard !bvid.isEmpty else { continue }
            if let cached = durationCache[bvid], cached > 0 {
                result[index].duration = cached
            } else {
                missing.append(index)
            }
        }
        guard !missing.isEmpty else { return result }

        let client = self.client
        var cursor = 0
        while cursor < missing.count {
            if Task.isCancelled { return result }
            let batch = Array(missing[cursor..<min(cursor + 4, missing.count)])
            cursor += batch.count
            let requests: [(index: Int, bvid: String)] = batch.compactMap { index in
                guard index < result.count, let bvid = result[index].bvid, !bvid.isEmpty else { return nil }
                return (index, bvid)
            }
            let values = await withTaskGroup(of: (Int, Double).self) { group in
                for request in requests {
                    group.addTask {
                        let duration = (try? await client.fetchVideoDuration(bvid: request.bvid)) ?? 0
                        return (request.index, duration)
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
                if let bvid = result[index].bvid {
                    durationCache[bvid] = duration
                }
            }
        }
        return result
    }
}
