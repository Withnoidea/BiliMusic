import XCTest
@testable import BiliMusic

private final class ImportStubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response {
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

    typealias Handler = (URLRequest) throws -> Response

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
        do {
            let response = try currentHandler(current)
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
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private actor EventRecorder {
    private(set) var items: [PlaylistImportItem] = []
    private(set) var phases: [PlaylistImportPhase] = []

    func record(_ event: PlaylistImportEvent) {
        switch event {
        case .started:
            break
        case .item(let item):
            items.append(item)
        case .progress(let progress):
            phases.append(progress.phase)
        }
    }

    func lastPhase() -> PlaylistImportPhase? {
        phases.last
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    private var sleeps: [Int] = []

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }

    func recordSleep(_ milliseconds: Int) {
        lock.lock()
        sleeps.append(milliseconds)
        lock.unlock()
    }

    func sleepValues() -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        return sleeps
    }
}

final class PlaylistImportServiceTests: XCTestCase {
    private func makeExternalSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ImportStubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func makeService(
        externalSession: URLSession,
        searchProvider: PlaylistVideoSearch? = nil
    ) -> PlaylistImportService {
        let client = BiliClient(session: URLSession(configuration: .ephemeral))
        return PlaylistImportService(
            client: client,
            externalSession: externalSession,
            searchProvider: searchProvider
        )
    }

    private func queryItems(of request: URLRequest) -> [String: String] {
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

    private func zeroTiming() -> PlaylistImportTiming {
        var timing = PlaylistImportTiming()
        timing.baseDelayMs = 0
        timing.jitterMs = 0
        timing.sleep = { _ in }
        timing.random = { _ in 0 }
        return timing
    }

    func testFetchNeteasePlaylistLoadsMissingTracksInBatch() async throws {
        ImportStubURLProtocol.install { request in
            if request.url?.path == "/api/v6/playlist/detail" {
                XCTAssertEqual(request.url?.host, "music.163.com")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://music.163.com")
                XCTAssertEqual(self.queryItems(of: request)["id"], "999")
                return ImportStubURLProtocol.Response(json: [
                    "code": 200,
                    "playlist": [
                        "name": "测试歌单",
                        "coverImgUrl": "http://p1.music.126.net/cover.jpg",
                        "description": "描述",
                        "trackIds": [["id": 1], ["id": 2]],
                        "tracks": [[
                            "id": 1,
                            "name": "晴天",
                            "ar": [["name": "周杰伦"]],
                            "al": ["name": "叶惠美"],
                            "dt": 269000
                        ]]
                    ]
                ])
            }
            if request.url?.path == "/api/v3/song/detail" {
                XCTAssertEqual(request.httpMethod, "POST")
                return ImportStubURLProtocol.Response(json: [
                    "songs": [[
                        "id": 2,
                        "name": "七里香",
                        "ar": [["name": "周杰伦"]],
                        "al": ["name": "七里香"],
                        "dt": 299000
                    ]]
                ])
            }
            return ImportStubURLProtocol.Response(status: 404, body: Data())
        }

        let service = makeService(externalSession: makeExternalSession())
        let playlist = try await service.fetchPlaylist(
            link: PlaylistImportLink(source: .netease, identifier: "999", raw: "999")
        )
        XCTAssertEqual(playlist.source, .netease)
        XCTAssertEqual(playlist.name, "测试歌单")
        XCTAssertEqual(playlist.coverURL, "https://p1.music.126.net/cover.jpg")
        XCTAssertEqual(playlist.detail, "描述")
        XCTAssertEqual(playlist.tracks.map(\.name), ["晴天", "七里香"])
        XCTAssertEqual(playlist.tracks[0].artist, "周杰伦")
        XCTAssertEqual(playlist.tracks[0].album, "叶惠美")
        XCTAssertEqual(playlist.tracks[0].duration ?? 0, 269, accuracy: 0.001)
        XCTAssertEqual(playlist.tracks[1].duration ?? 0, 299, accuracy: 0.001)
        XCTAssertEqual(playlist.tracks.map(\.source), [.netease, .netease])
    }

    func testFetchQQPlaylistPagesRemainingSongs() async throws {
        ImportStubURLProtocol.install { request in
            if request.url?.path.contains("fcg_ucc_getcdinfo_byids_cp.fcg") == true {
                XCTAssertEqual(request.url?.host, "c.y.qq.com")
                XCTAssertEqual(self.queryItems(of: request)["disstid"], "777")
                return ImportStubURLProtocol.Response(json: [
                    "cdlist": [[
                        "dissname": "QQ歌单",
                        "logo": "http://qpic.y.qq.com/logo.jpg",
                        "desc": "简介",
                        "songnum": 2,
                        "songlist": [[
                            "songmid": "mid1",
                            "songname": "晴天",
                            "singer": [["name": "周杰伦"]],
                            "albumname": "叶惠美",
                            "interval": 269
                        ]]
                    ]]
                ])
            }
            if request.url?.path.contains("fcg_v8_playlist_cp.fcg") == true {
                let items = self.queryItems(of: request)
                XCTAssertEqual(items["id"], "777")
                XCTAssertEqual(items["song_begin"], "1")
                return ImportStubURLProtocol.Response(json: [
                    "cdlist": [[
                        "songlist": [[
                            "songmid": "mid2",
                            "songname": "七里香",
                            "singer": [["name": "周杰伦"]],
                            "albumname": "七里香",
                            "interval": 299
                        ]]
                    ]]
                ])
            }
            return ImportStubURLProtocol.Response(status: 404, body: Data())
        }

        let service = makeService(externalSession: makeExternalSession())
        let playlist = try await service.fetchPlaylist(
            link: PlaylistImportLink(source: .qq, identifier: "777", raw: "777")
        )
        XCTAssertEqual(playlist.source, .qq)
        XCTAssertEqual(playlist.name, "QQ歌单")
        XCTAssertEqual(playlist.coverURL, "https://qpic.y.qq.com/logo.jpg")
        XCTAssertEqual(playlist.detail, "简介")
        XCTAssertEqual(playlist.tracks.map(\.name), ["晴天", "七里香"])
        XCTAssertEqual(playlist.tracks.map(\.externalID), ["mid1", "mid2"])
        XCTAssertEqual(playlist.tracks[0].duration ?? 0, 269, accuracy: 0.001)
        XCTAssertEqual(playlist.tracks[1].duration ?? 0, 299, accuracy: 0.001)
        let pageRequests = ImportStubURLProtocol.requests().filter {
            $0.url?.path.contains("fcg_v8_playlist_cp.fcg") == true
        }
        XCTAssertEqual(pageRequests.count, 1)
    }

    func testFetchRejectsNonNumericNeteaseIdentifier() async {
        let service = makeService(externalSession: makeExternalSession())
        do {
            _ = try await service.fetchPlaylist(
                link: PlaylistImportLink(source: .netease, identifier: "abc", raw: "abc")
            )
            XCTFail("Expected invalidLink")
        } catch {
            XCTAssertEqual(error as? PlaylistImportError, .invalidLink)
        }
    }

    func testMatchReportsMatchedAndNotFoundItems() async {
        let videos = [
            BiliSearchVideo(
                bvid: "BV1xx411c7mD",
                aid: FlexibleString("123"),
                title: "晴天 - 周杰伦",
                author: "周杰伦",
                play: FlexibleString("1000000"),
                duration: FlexibleString("4:29"),
                pic: nil
            )
        ]
        let provider: PlaylistVideoSearch = { keyword in
            keyword.contains("晴天") ? videos : []
        }
        let service = makeService(externalSession: makeExternalSession(), searchProvider: provider)
        let songs = [
            PlaylistImportSong(name: "晴天", artist: "周杰伦", album: "叶惠美", duration: 269, externalID: "1", source: .netease),
            PlaylistImportSong(name: "不存在的歌", artist: "无人", album: nil, duration: 200, externalID: "2", source: .netease)
        ]
        let recorder = EventRecorder()
        let result = await service.match(songs: songs, timing: zeroTiming()) { event in
            await recorder.record(event)
        }
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].status, .matched)
        XCTAssertEqual(result[0].selected?.bvid, "BV1xx411c7mD")
        XCTAssertEqual(result[1].status, .notFound)
        XCTAssertTrue(result[1].candidates.isEmpty)
        let lastPhase = await recorder.lastPhase()
        XCTAssertEqual(lastPhase, .finished)
        let recordedItems = await recorder.items
        XCTAssertTrue(recordedItems.contains { $0.status == .matching })
        XCTAssertTrue(recordedItems.contains { $0.status == .matched })
    }

    func testMatchRetriesRiskControlWithBackoff() async {
        let counter = Counter()
        let provider: PlaylistVideoSearch = { _ in
            if counter.next() <= 2 {
                throw BiliError.riskControl
            }
            return [
                BiliSearchVideo(
                    bvid: "BV1xx411c7mD",
                    aid: FlexibleString("123"),
                    title: "晴天 - 周杰伦",
                    author: "周杰伦",
                    play: FlexibleString("1000000"),
                    duration: FlexibleString("4:29"),
                    pic: nil
                )
            ]
        }
        let service = makeService(externalSession: makeExternalSession(), searchProvider: provider)
        var timing = zeroTiming()
        timing.sleep = { milliseconds in
            counter.recordSleep(milliseconds)
        }
        let songs = [
            PlaylistImportSong(name: "晴天", artist: "周杰伦", album: nil, duration: 269, externalID: "1", source: .netease)
        ]
        let result = await service.match(songs: songs, timing: timing) { _ in }
        XCTAssertEqual(result.first?.status, .matched)
        XCTAssertEqual(counter.next(), 4)
        XCTAssertEqual(Array(counter.sleepValues().prefix(2)), [3000, 6000])
    }

    func testMatchRetriesNetworkFailure() async {
        let counter = Counter()
        let provider: PlaylistVideoSearch = { _ in
            if counter.next() <= 2 {
                throw BiliError.network
            }
            return [
                BiliSearchVideo(
                    bvid: "BV1xx411c7mD",
                    aid: FlexibleString("123"),
                    title: "晴天 - 周杰伦",
                    author: "周杰伦",
                    play: FlexibleString("1000000"),
                    duration: FlexibleString("4:29"),
                    pic: nil
                )
            ]
        }
        let service = makeService(externalSession: makeExternalSession(), searchProvider: provider)
        let result = await service.match(
            songs: [PlaylistImportSong(name: "晴天", artist: "周杰伦", album: nil, duration: 269, externalID: "1", source: .netease)],
            timing: zeroTiming()
        ) { _ in }
        XCTAssertEqual(result.first?.status, .matched)
        XCTAssertEqual(counter.next(), 4)
    }
}
