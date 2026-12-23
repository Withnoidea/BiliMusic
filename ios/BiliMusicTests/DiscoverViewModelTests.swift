import XCTest
@testable import BiliMusic

private enum DiscoverPaths {
    static let rcmd = "/x/web-interface/index/top/rcmd"
    static let newMusic = "/x/centralization/interface/new/music"
    static let rank = "/x/centralization/interface/music/comprehensive/web/rank"
    static let view = "/x/web-interface/view"
}

private final class DiscoverStubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        let status: Int
        let body: Data
        let headers: [String: String]

        init(status: Int = 200, body: Data, headers: [String: String] = ["Content-Type": "application/json"]) {
            self.status = status
            self.body = body
            self.headers = headers
        }

        init(status: Int = 200, json: Any) {
            self.init(status: status, body: TestJSON.data(json))
        }
    }

    // URLProtocol invokes this on its loading thread, never the test's MainActor.
    typealias Handler = @Sendable (URLRequest) -> Response

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: Handler?
    nonisolated(unsafe) private static var captured: [URLRequest] = []

    static func install(_ newHandler: @escaping Handler) {
        lock.lock()
        handler = newHandler
        captured = []
        lock.unlock()
    }

    static func requests() -> [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return captured
    }

    static func paths() -> [String] {
        requests().compactMap { $0.url?.path }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let current = request
        Self.lock.lock()
        Self.captured.append(current)
        let currentHandler = Self.handler
        Self.lock.unlock()

        guard let currentHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let response = currentHandler(current)
        guard let url = current.url,
              let http = HTTPURLResponse(
                url: url,
                statusCode: response.status,
                httpVersion: "HTTP/1.1",
                headerFields: response.headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: response.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(now: Date) {
        self.current = now
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(_ interval: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(interval)
        lock.unlock()
    }
}

private func rcmdJSON(
    bvid: String,
    title: String,
    tid: Int = 3,
    duration: Int = 240,
    gotoValue: String = "av",
    owner: String = "推荐UP",
    tag: String = "音乐",
    desc: String = ""
) -> [String: Any] {
    [
        "bvid": bvid,
        "id": 1000,
        "cid": 2000,
        "goto": gotoValue,
        "title": title,
        "desc": desc,
        "tid": tid,
        "tname": "音乐",
        "tag": tag,
        "pic": "//i0.hdslb.com/cover.jpg",
        "owner": ["name": owner],
        "stat": ["view": "12345"],
        "duration": duration
    ]
}

private func musicCenterJSON(
    bvid: String,
    title: String,
    duration: String = "03:30",
    author: String = "中心歌手",
    comprehensive: Bool
) -> [String: Any] {
    var item: [String: Any] = [
        "music_title": title,
        "author": author,
        "aid": 100,
        "cid": 200,
        "cover": "//i0.hdslb.com/mc.jpg",
        "duration": duration,
        "total_vv": 5000
    ]
    if comprehensive {
        item["related_archive"] = ["bvid": bvid, "duration": duration]
    } else {
        item["bvid"] = bvid
    }
    return item
}

private func rcmdResponse(_ items: [[String: Any]]) -> DiscoverStubURLProtocol.Response {
    .init(json: ["code": 0, "data": ["item": items]])
}

private func listResponse(_ items: [[String: Any]]) -> DiscoverStubURLProtocol.Response {
    .init(json: ["code": 0, "data": ["list": items]])
}

private func riskControlResponse() -> DiscoverStubURLProtocol.Response {
    .init(json: ["code": -352, "message": "风控校验失败", "data": NSNull()])
}

private func notFoundResponse() -> DiscoverStubURLProtocol.Response {
    .init(status: 404, json: ["code": -404, "message": "not found", "data": NSNull()])
}

private func indexedBVID(_ prefix: String, _ index: Int, digits: Int) -> String {
    let number = String(index)
    let padding = String(repeating: "0", count: max(0, digits - number.count))
    return prefix + padding + number
}

private func discoverQueryItems(of request: URLRequest) -> [String: String] {
    guard let url = request.url,
          let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
          let items = components.queryItems else {
        return [:]
    }
    var result: [String: String] = [:]
    for item in items {
        result[item.name] = item.value ?? ""
    }
    return result
}

@MainActor
final class DiscoverViewModelTests: XCTestCase {
    private let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Helpers

    private func makeTempDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiscoverVMTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeViewModel(directory: URL, clock: TestClock) -> DiscoverViewModel {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DiscoverStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = BiliClient(session: session)
        return DiscoverViewModel(
            client: client,
            cacheDirectory: directory,
            now: { clock.now }
        )
    }

    private func seedCache(
        _ directory: URL,
        key: String,
        tracks: [Track],
        fetchedAt: Date
    ) {
        var cache = DiscoverCache()
        cache.charts[key] = CachedChart(tracks: tracks, fetchedAt: fetchedAt)
        let store = JSONStateStore<DiscoverCache>(
            fileName: "discover-cache.v1.json",
            directory: directory,
            defaultValue: { DiscoverCache() }
        )
        XCTAssertTrue(store.save(cache))
    }

    private func loadCached(_ directory: URL) -> DiscoverCache {
        JSONStateStore<DiscoverCache>(
            fileName: "discover-cache.v1.json",
            directory: directory,
            defaultValue: { DiscoverCache() }
        ).load()
    }

    private func installRecommendOnly(_ items: [[String: Any]]) {
        let payload = rcmdResponse(items)
        DiscoverStubURLProtocol.install { request in
            switch request.url?.path {
            case DiscoverPaths.rcmd:
                return payload
            case DiscoverPaths.newMusic, DiscoverPaths.rank:
                return listResponse([])
            default:
                return notFoundResponse()
            }
        }
    }

    private func waitUntil(
        timeout: TimeInterval = 3,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("等待视图模型状态超时", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Tests

    func testDefaultsToRecommendedAndInterleavesSources() async {
        DiscoverStubURLProtocol.install { request in
            switch request.url?.path {
            case DiscoverPaths.rcmd:
                return rcmdResponse([
                    rcmdJSON(bvid: "BV1rcmd00001", title: "晴天 MV"),
                    rcmdJSON(bvid: "BV1rcmd00002", title: "七里香 翻唱")
                ])
            case DiscoverPaths.newMusic:
                return listResponse([
                    musicCenterJSON(bvid: "BV1new000001", title: "新歌一", comprehensive: false),
                    musicCenterJSON(bvid: "BV1new000002", title: "新歌二", comprehensive: false)
                ])
            case DiscoverPaths.rank:
                return listResponse([
                    musicCenterJSON(bvid: "BV1rank00001", title: "热歌一", comprehensive: true),
                    musicCenterJSON(bvid: "BV1rank00002", title: "热歌二", comprehensive: true)
                ])
            default:
                return notFoundResponse()
            }
        }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(now: baseDate)
        let vm = makeViewModel(directory: directory, clock: clock)

        XCTAssertEqual(vm.section, .recommended)
        XCTAssertFalse(vm.hasLoaded)
        vm.loadIfNeeded()
        await waitUntil { !vm.isLoading && vm.hasLoaded }

        let ids = vm.tracks.map(\.id)
        XCTAssertEqual(ids, [
            "BV1rcmd00001",
            "BV1rcmd00002",
            "BV1new000001",
            "BV1rank00001",
            "BV1new000002",
            "BV1rank00002"
        ])
        guard ids.count >= 3 else { return }
        XCTAssertEqual(vm.tracks[0].source, "recommend")
        XCTAssertEqual(vm.tracks[0].uploaderName, "推荐UP")
        XCTAssertEqual(vm.tracks[0].bvid, "BV1rcmd00001")
        XCTAssertEqual(vm.tracks[0].title, "晴天 MV")
        XCTAssertEqual(vm.tracks[2].source, "music-center")
        XCTAssertFalse(vm.isCached)
        XCTAssertNil(vm.errorMessage)
        XCTAssertNil(vm.cacheDateText)

        let paths = DiscoverStubURLProtocol.paths()
        XCTAssertEqual(Set(paths), Set([DiscoverPaths.rcmd, DiscoverPaths.newMusic, DiscoverPaths.rank]))
        XCTAssertEqual(paths.count, 3)

        let saved = loadCached(directory)
        XCTAssertEqual(saved.charts["recommended"]?.tracks.map(\.id), vm.tracks.map(\.id))
        XCTAssertEqual(saved.charts["recommended"]?.fetchedAt, baseDate)
    }

    func testRecommendedFiltersIneligibleVideosAndMusicCenterItems() async {
        DiscoverStubURLProtocol.install { request in
            switch request.url?.path {
            case DiscoverPaths.rcmd:
                return rcmdResponse([
                    rcmdJSON(bvid: "BV1rcmd00001", title: "周杰伦《晴天》官方MV"),
                    rcmdJSON(bvid: "BV1rcmd00003", title: "买它", gotoValue: "ad"),
                    rcmdJSON(bvid: "BV1rcmd00004", title: "今天吃什么", tid: 160, tag: "美食", desc: "日常"),
                    rcmdJSON(bvid: "BV1rcmd00005", title: "短视频片段", tid: 3, duration: 30),
                    rcmdJSON(bvid: "BV1rcmd00006", title: "超长演唱会全场", tid: 3, duration: 1800),
                    rcmdJSON(bvid: "BV1rcmd00007", title: "吉他教程 第一课", tid: 3),
                    rcmdJSON(bvid: "BVbad", title: "非法 BV 号"),
                    rcmdJSON(bvid: "BV1rcmd00001", title: "重复的晴天 MV")
                ])
            case DiscoverPaths.newMusic:
                return listResponse([
                    musicCenterJSON(bvid: "BV1new000001", title: "新歌首发", comprehensive: false),
                    musicCenterJSON(bvid: "BV1new000003", title: "2024 热门歌单合集", comprehensive: false),
                    musicCenterJSON(bvid: "BV1new000004", title: "时长越界", duration: "20:00", comprehensive: false)
                ])
            case DiscoverPaths.rank:
                return listResponse([
                    musicCenterJSON(bvid: "BV1rank00001", title: "综合热歌", comprehensive: true)
                ])
            default:
                return notFoundResponse()
            }
        }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let vm = makeViewModel(directory: directory, clock: TestClock(now: baseDate))
        vm.loadIfNeeded()
        await waitUntil { !vm.isLoading && vm.hasLoaded }

        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.tracks.map(\.id), [
            "BV1rcmd00001",
            "BV1new000001",
            "BV1rank00001"
        ])
    }

    func testRecommendedSurvivesPartialSourceFailure() async {
        DiscoverStubURLProtocol.install { request in
            switch request.url?.path {
            case DiscoverPaths.rcmd:
                return riskControlResponse()
            case DiscoverPaths.newMusic:
                return listResponse([
                    musicCenterJSON(bvid: "BV1new000001", title: "新歌一", comprehensive: false),
                    musicCenterJSON(bvid: "BV1new000002", title: "新歌二", comprehensive: false)
                ])
            case DiscoverPaths.rank:
                return listResponse([
                    musicCenterJSON(bvid: "BV1rank00001", title: "热歌一", comprehensive: true)
                ])
            default:
                return notFoundResponse()
            }
        }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let vm = makeViewModel(directory: directory, clock: TestClock(now: baseDate))
        vm.loadIfNeeded()
        await waitUntil { !vm.isLoading && vm.hasLoaded }

        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.tracks.map(\.id), [
            "BV1new000001",
            "BV1rank00001",
            "BV1new000002"
        ])
    }

    func testRecommendedReportsNetworkErrorWhenAllSourcesFail() async {
        DiscoverStubURLProtocol.install { _ in riskControlResponse() }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let vm = makeViewModel(directory: directory, clock: TestClock(now: baseDate))
        vm.loadIfNeeded()
        await waitUntil { !vm.isLoading && vm.errorMessage != nil }

        XCTAssertTrue(vm.tracks.isEmpty)
        XCTAssertFalse(vm.hasLoaded)
        XCTAssertFalse(vm.isCached)
        XCTAssertNotNil(vm.errorMessage)
        XCTAssertTrue(loadCached(directory).charts.isEmpty)
    }

    func testRecommendedCapsAtThirtyTracksWithPrimaryFirst() async {
        DiscoverStubURLProtocol.install { request in
            switch request.url?.path {
            case DiscoverPaths.rcmd:
                let items = (1...10).map { index in
                    rcmdJSON(bvid: indexedBVID("BV1rcmd", index, digits: 5), title: "推荐\(index)")
                }
                return rcmdResponse(items)
            case DiscoverPaths.newMusic:
                let items = (1...15).map { index in
                    musicCenterJSON(
                        bvid: indexedBVID("BV1new", index, digits: 6),
                        title: "新歌\(index)",
                        comprehensive: false
                    )
                }
                return listResponse(items)
            case DiscoverPaths.rank:
                let items = (1...15).map { index in
                    musicCenterJSON(
                        bvid: indexedBVID("BV1rank", index, digits: 5),
                        title: "热歌\(index)",
                        comprehensive: true
                    )
                }
                return listResponse(items)
            default:
                return notFoundResponse()
            }
        }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let vm = makeViewModel(directory: directory, clock: TestClock(now: baseDate))
        vm.loadIfNeeded()
        await waitUntil(timeout: 10) { !vm.isLoading && vm.hasLoaded }

        let ids = vm.tracks.map(\.id)
        guard ids.count >= 30 else {
            XCTFail(
                "期望 30 首，实际 \(ids.count)；loading=\(vm.isLoading) loaded=\(vm.hasLoaded) "
                    + "error=\(vm.errorMessage ?? "nil") paths=\(DiscoverStubURLProtocol.paths())"
            )
            return
        }
        XCTAssertEqual(ids.count, 30)
        XCTAssertEqual(Set(ids).count, 30)
        XCTAssertEqual(Array(ids.prefix(10)), (1...10).map { indexedBVID("BV1rcmd", $0, digits: 5) })
        XCTAssertEqual(ids[10], "BV1new000001")
        XCTAssertEqual(ids[11], "BV1rank00001")
        XCTAssertEqual(ids[28], "BV1new000010")
        XCTAssertEqual(ids[29], "BV1rank00010")
        XCTAssertTrue(vm.tracks.allSatisfy { $0.source == "recommend" || $0.source == "music-center" })
    }

    func testRefreshRecommendedAdvancesSeedAndExcludesShownTracks() async {
        DiscoverStubURLProtocol.install { request in
            switch request.url?.path {
            case DiscoverPaths.rcmd:
                let seed = discoverQueryItems(of: request)["fresh_idx"] ?? ""
                let items: [[String: Any]] = [
                    rcmdJSON(bvid: "BV1rcmd00001", title: "第一首"),
                    rcmdJSON(bvid: "BV1rcmd00002", title: "第二首")
                ]
                if seed == "1" {
                    return rcmdResponse(items)
                }
                return rcmdResponse(items + [
                    rcmdJSON(bvid: "BV1rcmd00003", title: "第三首"),
                    rcmdJSON(bvid: "BV1rcmd00004", title: "第四首")
                ])
            case DiscoverPaths.newMusic, DiscoverPaths.rank:
                return listResponse([])
            default:
                return notFoundResponse()
            }
        }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(now: baseDate)
        let vm = makeViewModel(directory: directory, clock: clock)
        vm.loadIfNeeded()
        await waitUntil { !vm.isLoading && vm.hasLoaded }
        XCTAssertEqual(vm.tracks.map(\.id), ["BV1rcmd00001", "BV1rcmd00002"])

        vm.refreshRecommended()
        await waitUntil { !vm.isLoading && vm.tracks.map(\.id) == ["BV1rcmd00003", "BV1rcmd00004"] }
        XCTAssertEqual(vm.section, .recommended)
        XCTAssertNil(vm.errorMessage)

        let rcmdRequests = DiscoverStubURLProtocol.requests().filter { $0.url?.path == DiscoverPaths.rcmd }
        XCTAssertEqual(rcmdRequests.count, 2)
        XCTAssertEqual(discoverQueryItems(of: rcmdRequests[0])["fresh_idx"], "1")
        XCTAssertEqual(discoverQueryItems(of: rcmdRequests[1])["fresh_idx"], "2")
    }

    func testRecommendedResetsSeenWhenAllTracksWereExcluded() async {
        installRecommendOnly([rcmdJSON(bvid: "BV1rcmd00001", title: "唯一一首")])
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let vm = makeViewModel(directory: directory, clock: TestClock(now: baseDate))
        vm.loadIfNeeded()
        await waitUntil { !vm.isLoading && vm.hasLoaded }
        XCTAssertEqual(vm.tracks.map(\.id), ["BV1rcmd00001"])

        vm.refreshRecommended()
        await waitUntil {
            let rcmdRequests = DiscoverStubURLProtocol.requests().filter { $0.url?.path == DiscoverPaths.rcmd }
            return rcmdRequests.count == 2 && !vm.isLoading
        }
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.tracks.map(\.id), ["BV1rcmd00001"])

        vm.refreshRecommended()
        await waitUntil {
            let rcmdRequests = DiscoverStubURLProtocol.requests().filter { $0.url?.path == DiscoverPaths.rcmd }
            return rcmdRequests.count == 3 && !vm.isLoading
        }
        XCTAssertNil(vm.errorMessage)
        XCTAssertEqual(vm.tracks.map(\.id), ["BV1rcmd00001"])
    }

    func testFreshCacheIsShownWithoutAnyNetworkRequest() async {
        DiscoverStubURLProtocol.install { _ in riskControlResponse() }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(now: baseDate)
        let cached = [
            TestData.track("cache-a", title: "缓存歌曲一"),
            TestData.track("cache-b", title: "缓存歌曲二")
        ]
        seedCache(
            directory,
            key: "recommended",
            tracks: cached,
            fetchedAt: baseDate.addingTimeInterval(-10 * 60)
        )
        let vm = makeViewModel(directory: directory, clock: clock)

        vm.loadIfNeeded()

        XCTAssertEqual(vm.tracks.map(\.id), ["cache-a", "cache-b"])
        XCTAssertTrue(vm.isCached)
        XCTAssertTrue(vm.hasLoaded)
        XCTAssertFalse(vm.isLoading)
        XCTAssertNotNil(vm.cacheDateText)
        XCTAssertNil(vm.errorMessage)

        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(DiscoverStubURLProtocol.requests().isEmpty)
        XCTAssertEqual(vm.tracks.map(\.id), ["cache-a", "cache-b"])
    }

    func testStaleCacheShowsImmediatelyThenRefreshesAndSaves() async {
        DiscoverStubURLProtocol.install { request in
            switch request.url?.path {
            case DiscoverPaths.rcmd:
                return rcmdResponse([
                    rcmdJSON(bvid: "BV1fresh0001", title: "新推荐")
                ])
            case DiscoverPaths.newMusic, DiscoverPaths.rank:
                return listResponse([])
            default:
                return notFoundResponse()
            }
        }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(now: baseDate)
        seedCache(
            directory,
            key: "recommended",
            tracks: [TestData.track("cache-a", title: "旧缓存")],
            fetchedAt: baseDate.addingTimeInterval(-2 * 3600)
        )
        let vm = makeViewModel(directory: directory, clock: clock)

        vm.loadIfNeeded()

        XCTAssertEqual(vm.tracks.map(\.id), ["cache-a"])
        XCTAssertTrue(vm.isCached)
        XCTAssertTrue(vm.hasLoaded)
        XCTAssertTrue(vm.isLoading)

        await waitUntil { !vm.isLoading }
        XCTAssertEqual(vm.tracks.map(\.id), ["BV1fresh0001"])
        XCTAssertFalse(vm.isCached)
        XCTAssertNil(vm.cacheDateText)
        XCTAssertNil(vm.errorMessage)

        let saved = loadCached(directory)
        XCTAssertEqual(saved.charts["recommended"]?.tracks.map(\.id), ["BV1fresh0001"])
        XCTAssertEqual(saved.charts["recommended"]?.fetchedAt, baseDate)
    }

    func testStaleCacheIsKeptWhenBackgroundRefreshFails() async {
        DiscoverStubURLProtocol.install { _ in riskControlResponse() }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(now: baseDate)
        seedCache(
            directory,
            key: "recommended",
            tracks: [TestData.track("cache-a", title: "旧缓存")],
            fetchedAt: baseDate.addingTimeInterval(-2 * 3600)
        )
        let vm = makeViewModel(directory: directory, clock: clock)

        vm.loadIfNeeded()
        await waitUntil { !vm.isLoading && vm.hasLoaded }

        XCTAssertEqual(vm.tracks.map(\.id), ["cache-a"])
        XCTAssertTrue(vm.isCached)
        XCTAssertNil(vm.errorMessage)
        XCTAssertNotNil(vm.cacheDateText)
    }

    func testExpiredCacheIsDiscardedWhenNetworkFails() async {
        DiscoverStubURLProtocol.install { _ in riskControlResponse() }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(now: baseDate)
        seedCache(
            directory,
            key: "recommended",
            tracks: [TestData.track("cache-a", title: "过期缓存")],
            fetchedAt: baseDate.addingTimeInterval(-8 * 24 * 3600)
        )
        let vm = makeViewModel(directory: directory, clock: clock)

        vm.loadIfNeeded()
        await waitUntil { !vm.isLoading && vm.errorMessage != nil }

        XCTAssertTrue(vm.tracks.isEmpty)
        XCTAssertFalse(vm.isCached)
        XCTAssertFalse(vm.hasLoaded)
        XCTAssertNil(vm.cacheDateText)
        XCTAssertNotNil(vm.errorMessage)
    }

    func testSelectingOtherSectionsMapsTracksAndCachesSeparately() async {
        DiscoverStubURLProtocol.install { request in
            switch request.url?.path {
            case DiscoverPaths.rank:
                return listResponse([
                    musicCenterJSON(bvid: "BV1rank00001", title: "综合热歌一", comprehensive: true),
                    musicCenterJSON(bvid: "BV1rank00002", title: "歌单合集", comprehensive: true)
                ])
            case DiscoverPaths.newMusic:
                return listResponse([
                    musicCenterJSON(bvid: "BV1new000001", title: "新歌速递一", comprehensive: false)
                ])
            case DiscoverPaths.rcmd:
                return rcmdResponse([])
            default:
                return notFoundResponse()
            }
        }
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let vm = makeViewModel(directory: directory, clock: TestClock(now: baseDate))

        vm.select(section: .comprehensive)
        await waitUntil { !vm.isLoading && vm.hasLoaded }
        XCTAssertEqual(vm.tracks.map(\.id), ["BV1rank00001"])
        XCTAssertEqual(vm.tracks[0].title, "综合热歌一")
        XCTAssertEqual(vm.tracks[0].source, "music-center")

        vm.select(section: .newMusic)
        await waitUntil {
            let requests = DiscoverStubURLProtocol.requests()
            return requests.contains { $0.url?.path == DiscoverPaths.newMusic } && !vm.isLoading && vm.hasLoaded
        }
        XCTAssertEqual(vm.tracks.map(\.id), ["BV1new000001"])

        let saved = loadCached(directory)
        XCTAssertEqual(saved.charts["comprehensive"]?.tracks.map(\.id), ["BV1rank00001"])
        XCTAssertEqual(saved.charts["new-music"]?.tracks.map(\.id), ["BV1new000001"])
        XCTAssertNil(saved.charts["recommended"])
    }

    func testResetCacheClearsSeenAndRestartsSeed() async {
        installRecommendOnly([rcmdJSON(bvid: "BV1rcmd00001", title: "第一首")])
        let directory = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = TestClock(now: baseDate)
        let vm = makeViewModel(directory: directory, clock: clock)
        vm.loadIfNeeded()
        await waitUntil { !vm.isLoading && vm.hasLoaded }
        XCTAssertEqual(vm.tracks.map(\.id), ["BV1rcmd00001"])

        vm.refreshRecommended()
        await waitUntil {
            let rcmdRequests = DiscoverStubURLProtocol.requests().filter { $0.url?.path == DiscoverPaths.rcmd }
            return rcmdRequests.count == 2 && !vm.isLoading
        }

        vm.resetCache()
        await waitUntil {
            let rcmdRequests = DiscoverStubURLProtocol.requests().filter { $0.url?.path == DiscoverPaths.rcmd }
            return rcmdRequests.count == 3 && !vm.isLoading && vm.hasLoaded
        }
        XCTAssertEqual(vm.tracks.map(\.id), ["BV1rcmd00001"])
        let rcmdRequests = DiscoverStubURLProtocol.requests().filter { $0.url?.path == DiscoverPaths.rcmd }
        XCTAssertEqual(discoverQueryItems(of: rcmdRequests[2])["fresh_idx"], "1")
        let saved = loadCached(directory)
        XCTAssertEqual(saved.charts["recommended"]?.tracks.map(\.id), ["BV1rcmd00001"])
        XCTAssertFalse(vm.isCached)
    }

    func testDeduplicatedByIDPreservesFirstOccurrence() {
        let tracks = [
            TestData.track("a", title: "第一"),
            TestData.track("b", title: "第二"),
            TestData.track("a", title: "重复")
        ]
        let result = DiscoverViewModel.deduplicatedByID(tracks)
        XCTAssertEqual(result.map(\.id), ["a", "b"])
        XCTAssertEqual(result.first?.title, "第一")
    }
}
