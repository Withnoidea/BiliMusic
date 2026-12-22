import XCTest
@testable import BiliMusic

private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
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

private final class StubCookieStore: CookieStoring, @unchecked Sendable {
    var cookies: [AuthCookie]

    init(cookies: [AuthCookie] = []) {
        self.cookies = cookies
    }

    func load() -> [AuthCookie] { cookies }

    @discardableResult
    func save(_ cookies: [AuthCookie]) -> Bool {
        self.cookies = cookies
        return true
    }

    func clear() {
        cookies = []
    }

    func cookieHeader(for host: String) -> String? {
        AuthCookieLogic.cookieHeader(from: cookies, host: host)
    }
}

final class BiliClientTests: XCTestCase {
    private let imgKey = "7cd084941338484aae1ad9425b84077c"
    private let subKey = "4932caff0ff746eab6f01bf08b70ac45"

    private func makeClient(cookieStore: CookieStoring = EmptyCookieStore()) -> BiliClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return BiliClient(session: session, cookieStore: cookieStore)
    }

    private func authCookie(
        _ name: String,
        _ value: String,
        expiresAt: Date = Date().addingTimeInterval(3600)
    ) -> AuthCookie {
        AuthCookie(name: name, value: value, domain: ".bilibili.com", path: "/", expiresAt: expiresAt)
    }

    private func fullCookieStore() -> StubCookieStore {
        StubCookieStore(cookies: [
            authCookie("SESSDATA", "abc"),
            authCookie("bili_jct", "def"),
            authCookie("DedeUserID", "42")
        ])
    }

    private func path(of request: URLRequest) -> String {
        request.url?.path ?? ""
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

    private func navResponse() -> StubURLProtocol.Response {
        StubURLProtocol.Response(json: [
            "code": -101,
            "message": "账号未登录",
            "data": [
                "isLogin": false,
                "wbi_img": [
                    "img_url": "https://i0.hdslb.com/bfs/wbi/\(imgKey).png",
                    "sub_url": "https://i0.hdslb.com/bfs/wbi/\(subKey).png"
                ]
            ]
        ])
    }

    private func searchPayload(result: [[String: Any]]) -> [String: Any] {
        [
            "code": 0,
            "data": [
                "result": result,
                "numPages": 3,
                "numResults": 55
            ]
        ]
    }

    private func dashPayload() -> [String: Any] {
        [
            "code": 0,
            "data": [
                "dash": [
                    "audio": [
                        [
                            "id": 30216,
                            "bandwidth": 67000,
                            "mime_type": "audio/mp4",
                            "codecs": "mp4a.40.2",
                            "base_url": "http://cdn.example.com/low.m4s",
                            "backup_url": ["//cdn.example.com/low-backup.m4s"]
                        ],
                        [
                            "id": 30280,
                            "bandwidth": 192000,
                            "mime_type": "audio/mp4",
                            "codecs": "mp4a.40.2",
                            "base_url": "http://cdn.example.com/high.m4s",
                            "backup_url": ["//cdn.example.com/b.m4s"]
                        ]
                    ],
                    "flac": [
                        "audio": [
                            "id": 30251,
                            "bandwidth": 900000,
                            "mime_type": "audio/mp4",
                            "codecs": "fLaC",
                            "base_url": "https://cdn.example.com/hifi.flac",
                            "backup_url": []
                        ]
                    ]
                ]
            ]
        ]
    }

    private func dashPayloadWithoutFlac() -> [String: Any] {
        [
            "code": 0,
            "data": [
                "dash": [
                    "audio": [
                        [
                            "id": 30216,
                            "bandwidth": 67000,
                            "mime_type": "audio/mp4",
                            "codecs": "mp4a.40.2",
                            "base_url": "https://cdn.example.com/low.m4s",
                            "backup_url": []
                        ],
                        [
                            "id": 30280,
                            "bandwidth": 192000,
                            "mime_type": "audio/mp4",
                            "codecs": "mp4a.40.2",
                            "base_url": "https://cdn.example.com/high.m4s",
                            "backup_url": []
                        ]
                    ]
                ]
            ]
        ]
    }

    // MARK: - Catalog

    func testFetchComprehensiveRankSendsParamsAndHeaders() async throws {
        StubURLProtocol.install { request in
            XCTAssertEqual(request.url?.path, "/x/centralization/interface/music/comprehensive/web/rank")
            return StubURLProtocol.Response(json: [
                "code": 0,
                "data": [
                    "list": [
                        [
                            "music_title": "晴天",
                            "author": "周杰伦",
                            "bvid": "BV1top",
                            "aid": 100,
                            "cid": 200,
                            "cover": "//i0.hdslb.com/a.jpg",
                            "album": "叶惠美",
                            "duration": 269,
                            "total_vv": 123456,
                            "related_archive": [
                                "bvid": "BV1related",
                                "duration": "4:29"
                            ]
                        ]
                    ]
                ]
            ])
        }
        let client = makeClient()
        let items = try await client.fetchComprehensiveRank(ps: 30)
        XCTAssertEqual(items.count, 1)
        let mapped = try XCTUnwrap(TrackMapper.musicCenter(items[0], comprehensive: true))
        XCTAssertEqual(mapped.bvid, "BV1related")
        XCTAssertEqual(mapped.id, "BV1related")
        XCTAssertEqual(mapped.cid, "200")
        XCTAssertEqual(mapped.aid, "100")
        XCTAssertEqual(mapped.coverURL, "https://i0.hdslb.com/a.jpg")
        XCTAssertEqual(mapped.duration, 269, accuracy: 0.001)
        XCTAssertEqual(mapped.playCount, 123456)

        let requests = StubURLProtocol.requests()
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(queryItems(of: requests[0]), ["pn": "1", "ps": "30"])
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Referer"), "https://www.bilibili.com")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "Origin"), "https://www.bilibili.com")
        XCTAssertEqual(requests[0].value(forHTTPHeaderField: "User-Agent"), BiliHeaders.userAgent)
    }

    func testNewMusicUsesTopLevelBVID() async throws {
        StubURLProtocol.install { request in
            XCTAssertEqual(request.url?.path, "/x/centralization/interface/new/music")
            return StubURLProtocol.Response(json: [
                "code": 0,
                "data": [
                    "list": [
                        [
                            "music_title": "新歌 &amp; 首发",
                            "author": "歌手",
                            "bvid": "BV1new",
                            "aid": "11",
                            "cid": "22",
                            "cover": "http://i0.hdslb.com/new.jpg",
                            "duration": "03:10",
                            "related_archive": ["bvid": "BV1ignored"]
                        ]
                    ]
                ]
            ])
        }
        let client = makeClient()
        let items = try await client.fetchNewMusic()
        let track = try XCTUnwrap(items.first.flatMap { TrackMapper.musicCenter($0, comprehensive: false) })
        XCTAssertEqual(track.id, "BV1new")
        XCTAssertEqual(track.title, "新歌 & 首发")
        XCTAssertEqual(track.coverURL, "https://i0.hdslb.com/new.jpg")
        XCTAssertEqual(track.duration, 190, accuracy: 0.001)
    }

    func testFetchNavAllowsNonZeroCodeAndExtractsWbiKeys() async throws {
        StubURLProtocol.install { _ in self.navResponse() }
        let client = makeClient()
        let nav = try await client.fetchNav()
        XCTAssertFalse(nav.isLogin)
        XCTAssertEqual(nav.imgKey, imgKey)
        XCTAssertEqual(nav.subKey, subKey)
    }

    // MARK: - Search

    func testSearchVideosSignsRequestAndMapsRows() async throws {
        StubURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/nav" {
                return self.navResponse()
            }
            XCTAssertEqual(request.url?.path, "/x/web-interface/wbi/search/type")
            return StubURLProtocol.Response(json: self.searchPayload(result: [
                [
                    "bvid": "BV1xx411c7mD",
                    "aid": 123,
                    "title": "<em class=\"keyword\">晴天</em> - 周杰伦",
                    "author": "音乐UP",
                    "play": 12345,
                    "duration": "4:29",
                    "pic": "//i0.hdslb.com/a.jpg"
                ],
                [
                    "aid": 999,
                    "title": "没有 bvid 的视频",
                    "author": "",
                    "play": "1.2万",
                    "duration": 200
                ]
            ]))
        }
        let client = makeClient()
        let page = try await client.searchVideos(keyword: "周杰伦 晴天", page: 1, pageSize: 20)
        XCTAssertEqual(page.page, 1)
        XCTAssertEqual(page.totalPages, 3)
        XCTAssertEqual(page.totalResults, 55)
        XCTAssertEqual(page.items.count, 2)

        let mapped = page.items.compactMap(TrackMapper.searchVideo)
        XCTAssertEqual(mapped.count, 2)
        XCTAssertEqual(mapped[0].id, "BV1xx411c7mD")
        XCTAssertEqual(mapped[0].title, "晴天 - 周杰伦")
        XCTAssertEqual(mapped[0].artist, "音乐UP")
        XCTAssertEqual(mapped[0].duration, 269, accuracy: 0.001)
        XCTAssertEqual(mapped[0].playCount, 12345)
        XCTAssertEqual(mapped[0].coverURL, "https://i0.hdslb.com/a.jpg")
        XCTAssertEqual(mapped[1].id, "av999")
        XCTAssertEqual(mapped[1].artist, "未知歌手")
        XCTAssertEqual(mapped[1].playCount, 12000)
        XCTAssertNil(mapped[1].bvid)

        let requests = StubURLProtocol.requests()
        XCTAssertEqual(requests.count, 2)
        let searchRequest = try XCTUnwrap(requests.last)
        let items = queryItems(of: searchRequest)
        XCTAssertEqual(items["search_type"], "video")
        XCTAssertEqual(items["keyword"], "周杰伦 晴天")
        XCTAssertEqual(items["page"], "1")
        XCTAssertEqual(items["page_size"], "20")
        XCTAssertEqual(items["wts"]?.isEmpty, false)
        let rid = try XCTUnwrap(items["w_rid"])
        XCTAssertEqual(rid.count, 32)

        let absolute = try XCTUnwrap(searchRequest.url?.absoluteString)
        let withoutPrefix = try XCTUnwrap(absolute.components(separatedBy: "?").last)
        let parts = withoutPrefix.components(separatedBy: "&w_rid=")
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(parts[0].contains("wts="), true)
        let expected = WBISigner.md5Hex(parts[0] + WBISigner.mixinKey(imgKey: imgKey, subKey: subKey))
        XCTAssertEqual(parts[1], expected)
    }

    func testSearchUsersMapsUserSummary() async throws {
        StubURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/nav" {
                return self.navResponse()
            }
            return StubURLProtocol.Response(json: self.searchPayload(result: [
                [
                    "mid": 42,
                    "uname": "某UP主",
                    "usign": "签名 <b>加粗</b>",
                    "fans": "12.3万",
                    "videos": 88,
                    "upic": "//i0.hdslb.com/u.jpg",
                    "level": 6
                ]
            ]))
        }
        let client = makeClient()
        let page = try await client.searchUsers(keyword: "某UP", page: 2, pageSize: 20)
        XCTAssertEqual(page.page, 2)
        XCTAssertEqual(page.totalPages, 3)
        let user = try XCTUnwrap(page.items.first.flatMap(TrackMapper.searchUser))
        XCTAssertEqual(user.id, "42")
        XCTAssertEqual(user.name, "某UP主")
        XCTAssertEqual(user.sign, "签名 加粗")
        XCTAssertEqual(user.avatarURL, "https://i0.hdslb.com/u.jpg")
        XCTAssertEqual(user.level, 6)
        XCTAssertEqual(user.videoCount, 88)
        XCTAssertEqual(user.fans, 123000)

        let searchRequest = try XCTUnwrap(StubURLProtocol.requests().last)
        let items = queryItems(of: searchRequest)
        XCTAssertEqual(items["search_type"], "bili_user")
        XCTAssertEqual(items["page"], "2")
    }

    // MARK: - Errors

    private func assertBiliError(
        _ expected: BiliError,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ body: () async throws -> Void
    ) async {
        do {
            try await body()
            XCTFail("Expected error \(expected)", file: file, line: line)
        } catch let error as BiliError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }

    func testRiskControlAndNotLoggedInAndNotFoundCodes() async {
        StubURLProtocol.install { _ in StubURLProtocol.Response(json: ["code": -352, "message": "风控", "data": ["list": []]]) }
        await assertBiliError(.riskControl) {
            _ = try await self.makeClient().fetchNewMusic()
        }

        StubURLProtocol.install { _ in StubURLProtocol.Response(json: ["code": -101, "message": "未登录", "data": NSNull()]) }
        await assertBiliError(.notLoggedIn) {
            _ = try await self.makeClient().fetchNewMusic()
        }

        StubURLProtocol.install { _ in StubURLProtocol.Response(json: ["code": -404, "message": "啥都木有", "data": NSNull()]) }
        await assertBiliError(.notFound) {
            _ = try await self.makeClient().fetchNewMusic()
        }
    }

    func testHTTPStatusMapping() async {
        StubURLProtocol.install { _ in StubURLProtocol.Response(status: 412, body: Data()) }
        await assertBiliError(.rateLimited) {
            _ = try await self.makeClient().fetchNewMusic()
        }

        StubURLProtocol.install { _ in StubURLProtocol.Response(status: 429, body: Data()) }
        await assertBiliError(.rateLimited) {
            _ = try await self.makeClient().fetchNewMusic()
        }

        StubURLProtocol.install { _ in StubURLProtocol.Response(status: 404, body: Data()) }
        await assertBiliError(.notFound) {
            _ = try await self.makeClient().fetchNewMusic()
        }

        StubURLProtocol.install { _ in StubURLProtocol.Response(status: 500, body: Data()) }
        await assertBiliError(.server(500, "请求失败（500）")) {
            _ = try await self.makeClient().fetchNewMusic()
        }
    }

    func testDecodingFailuresAndEmptyData() async {
        StubURLProtocol.install { _ in StubURLProtocol.Response(status: 200, body: Data("not-json".utf8)) }
        await assertBiliError(.decoding("返回数据格式异常")) {
            _ = try await self.makeClient().fetchNewMusic()
        }

        StubURLProtocol.install { _ in StubURLProtocol.Response(json: ["code": 0]) }
        await assertBiliError(.decoding("返回数据为空")) {
            _ = try await self.makeClient().fetchNewMusic()
        }
    }

    func testNetworkFailureMapsToNetworkError() async {
        StubURLProtocol.install { _ in throw URLError(.notConnectedToInternet) }
        await assertBiliError(.network) {
            _ = try await self.makeClient().fetchNewMusic()
        }
    }

    // MARK: - Audio resolution

    private func videoTrack(cid: String? = "456") -> Track {
        Track(
            id: "BV1xx411c7mD",
            title: "晴天",
            artist: "周杰伦",
            album: nil,
            coverURL: nil,
            duration: 269,
            bvid: "BV1xx411c7mD",
            aid: "123",
            cid: cid
        )
    }

    func testResolveAudioHighQualitySelectsHighestOrdinaryStream() async throws {
        StubURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/view" {
                return StubURLProtocol.Response(json: [
                    "code": 0,
                    "data": [
                        "bvid": "BV1xx411c7mD",
                        "aid": 123,
                        "cid": 456,
                        "title": "晴天",
                        "duration": 269
                    ]
                ])
            }
            XCTAssertEqual(request.url?.path, "/x/player/playurl")
            return StubURLProtocol.Response(json: self.dashPayload())
        }
        let client = makeClient()
        let resolved = try await client.resolveAudio(track: videoTrack(), quality: .high)
        XCTAssertEqual(resolved.url.absoluteString, "https://cdn.example.com/high.m4s")
        XCTAssertEqual(resolved.backupURLs.map(\.absoluteString), ["https://cdn.example.com/b.m4s"])
        XCTAssertEqual(resolved.qualityLabel, "AAC · 192 kbps")
        XCTAssertFalse(resolved.isLosslessFallback)
        XCTAssertEqual(resolved.format, "m4a")
        XCTAssertEqual(resolved.headers["Referer"], "https://www.bilibili.com")
        XCTAssertNotNil(resolved.headers["User-Agent"])

        let requests = StubURLProtocol.requests()
        XCTAssertEqual(requests.map { path(of: $0) }, ["/x/web-interface/view", "/x/player/playurl"])
        XCTAssertEqual(queryItems(of: requests[0])["bvid"], "BV1xx411c7mD")
        let request = try XCTUnwrap(requests.last)
        XCTAssertEqual(queryItems(of: request), [
            "bvid": "BV1xx411c7mD",
            "cid": "456",
            "qn": "0",
            "fnver": "0",
            "fnval": "16",
            "fourk": "1"
        ])
    }

    func testResolveAudioLosslessSelectsFlac() async throws {
        StubURLProtocol.install { _ in StubURLProtocol.Response(json: self.dashPayload()) }
        let client = makeClient()
        let resolved = try await client.resolveAudio(track: videoTrack(), quality: .lossless)
        XCTAssertEqual(resolved.url.absoluteString, "https://cdn.example.com/hifi.flac")
        XCTAssertEqual(resolved.qualityLabel, "FLAC · 900 kbps")
        XCTAssertFalse(resolved.isLosslessFallback)
        XCTAssertEqual(resolved.format, "flac")
    }

    func testResolveAudioLosslessFallsBackAndMarksFlag() async throws {
        StubURLProtocol.install { _ in StubURLProtocol.Response(json: self.dashPayloadWithoutFlac()) }
        let client = makeClient()
        let resolved = try await client.resolveAudio(track: videoTrack(), quality: .lossless)
        XCTAssertEqual(resolved.url.absoluteString, "https://cdn.example.com/high.m4s")
        XCTAssertTrue(resolved.isLosslessFallback)
        XCTAssertEqual(resolved.qualityLabel, "AAC · 192 kbps（音源未提供无损）")
    }

    func testResolveAudioStandardSelectsLowestStream() async throws {
        StubURLProtocol.install { _ in StubURLProtocol.Response(json: self.dashPayload()) }
        let client = makeClient()
        let resolved = try await client.resolveAudio(track: videoTrack(), quality: .standard)
        XCTAssertEqual(resolved.url.absoluteString, "https://cdn.example.com/low.m4s")
        XCTAssertEqual(resolved.qualityLabel, "AAC · 67 kbps")
    }

    func testResolveAudioFetchesVideoDetailWhenCIDMissing() async throws {
        StubURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/view" {
                return StubURLProtocol.Response(json: [
                    "code": 0,
                    "data": [
                        "bvid": "BV1xx411c7mD",
                        "aid": 123,
                        "cid": 456,
                        "title": "晴天",
                        "pic": "http://i0.hdslb.com/a.jpg",
                        "duration": 269,
                        "owner": ["name": "周杰伦"],
                        "pages": [["cid": 456, "duration": 269]]
                    ]
                ])
            }
            XCTAssertEqual(request.url?.path, "/x/player/playurl")
            return StubURLProtocol.Response(json: self.dashPayload())
        }
        let client = makeClient()
        let resolved = try await client.resolveAudio(track: videoTrack(cid: nil), quality: .high)
        XCTAssertEqual(resolved.qualityLabel, "AAC · 192 kbps")
        let paths = StubURLProtocol.requests().map { path(of: $0) }
        XCTAssertEqual(paths, ["/x/web-interface/view", "/x/player/playurl"])
        XCTAssertEqual(queryItems(of: StubURLProtocol.requests()[0])["bvid"], "BV1xx411c7mD")
    }

    func testResolveAudioFallsBackToAidWhenBVIDQueryFails() async throws {
        StubURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/view" {
                return StubURLProtocol.Response(status: 404, body: Data())
            }
            if request.url?.path == "/x/player/playurl" {
                let items = self.queryItems(of: request)
                if items["bvid"] != nil {
                    return StubURLProtocol.Response(json: ["code": -404, "message": "啥都木有", "data": NSNull()])
                }
                XCTAssertEqual(items["avid"], "123")
                XCTAssertEqual(items["cid"], "456")
                return StubURLProtocol.Response(json: self.dashPayloadWithoutFlac())
            }
            return StubURLProtocol.Response(status: 404, body: Data())
        }
        let client = makeClient()
        let resolved = try await client.resolveAudio(track: videoTrack(), quality: .high)
        XCTAssertEqual(resolved.qualityLabel, "AAC · 192 kbps")
        let paths = StubURLProtocol.requests().map { path(of: $0) }
        XCTAssertEqual(paths, ["/x/web-interface/view", "/x/player/playurl", "/x/player/playurl"])
    }

    func testResolveAudioThrowsWhenNoAudioStream() async {
        StubURLProtocol.install { _ in
            StubURLProtocol.Response(json: ["code": 0, "data": ["dash": ["audio": []]]])
        }
        await assertBiliError(.noAudioStream) {
            _ = try await self.makeClient().resolveAudio(track: self.videoTrack(), quality: .high)
        }
    }

    func testResolveAudioThrowsWhenNoIdentifiers() async {
        let track = Track(
            id: "orphan",
            title: "无标识",
            artist: "未知",
            album: nil,
            coverURL: nil,
            duration: 100,
            bvid: nil,
            aid: nil,
            cid: nil
        )
        StubURLProtocol.install { _ in StubURLProtocol.Response(json: ["code": 0, "data": NSNull()]) }
        await assertBiliError(.noAudioStream) {
            _ = try await self.makeClient().resolveAudio(track: track, quality: .high)
        }
    }

    func testResolveAudioUsesAuthoritativeCIDFromView() async throws {
        StubURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/view" {
                return StubURLProtocol.Response(json: [
                    "code": 0,
                    "data": ["bvid": "BV1xx411c7mD", "aid": 123, "cid": 999, "duration": 269]
                ])
            }
            if request.url?.path == "/x/player/playurl" {
                XCTAssertEqual(self.queryItems(of: request)["cid"], "999")
                return StubURLProtocol.Response(json: self.dashPayload())
            }
            return StubURLProtocol.Response(status: 404, body: Data())
        }
        let client = makeClient()
        let resolved = try await client.resolveAudio(track: videoTrack(cid: "456"), quality: .high)
        XCTAssertEqual(resolved.url.absoluteString, "https://cdn.example.com/high.m4s")
        XCTAssertEqual(StubURLProtocol.requests().map { path(of: $0) }, ["/x/web-interface/view", "/x/player/playurl"])
    }

    func testResolveAudioCandidatesOrdersAACFallbacksThenLossless() async throws {
        StubURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/view" {
                return StubURLProtocol.Response(json: [
                    "code": 0,
                    "data": ["bvid": "BV1xx411c7mD", "aid": 123, "cid": 456, "duration": 269]
                ])
            }
            return StubURLProtocol.Response(json: self.dashPayload())
        }
        let client = makeClient()
        let highCandidates = try await client.resolveAudioCandidates(track: videoTrack(), quality: .high)
        XCTAssertEqual(highCandidates.map(\.url.absoluteString), [
            "https://cdn.example.com/high.m4s",
            "https://cdn.example.com/low.m4s",
            "https://cdn.example.com/hifi.flac"
        ])
        XCTAssertEqual(highCandidates.map(\.qualityLabel), [
            "AAC · 192 kbps",
            "AAC · 67 kbps",
            "FLAC · 900 kbps"
        ])

        let losslessCandidates = try await client.resolveAudioCandidates(track: videoTrack(), quality: .lossless)
        XCTAssertEqual(losslessCandidates.map(\.url.absoluteString), [
            "https://cdn.example.com/hifi.flac",
            "https://cdn.example.com/high.m4s",
            "https://cdn.example.com/low.m4s"
        ])
        XCTAssertFalse(losslessCandidates[0].isLosslessFallback)
    }

    // MARK: - Login and cookies

    func testCookieOnlySentToAPIDomain() async throws {
        StubURLProtocol.install { request in
            switch request.url?.path {
            case "/x/web-interface/nav":
                return StubURLProtocol.Response(json: [
                    "code": 0,
                    "message": "0",
                    "data": [
                        "isLogin": true,
                        "mid": 42,
                        "uname": "测试用户",
                        "face": "//i0.hdslb.com/face.jpg"
                    ]
                ])
            case "/x/passport-login/web/qrcode/generate":
                return StubURLProtocol.Response(json: [
                    "code": 0,
                    "data": ["url": "https://account.bilibili.com/h5/auth?qrcode_key=k1", "qrcode_key": "k1"]
                ])
            default:
                return StubURLProtocol.Response(json: ["code": 0, "data": ["list": []]])
            }
        }
        let client = makeClient(cookieStore: fullCookieStore())
        let status = try await client.fetchLoginStatus()
        XCTAssertTrue(status.isLoggedIn)
        XCTAssertEqual(status.uid, "42")
        XCTAssertEqual(status.uname, "测试用户")
        XCTAssertEqual(status.face, "https://i0.hdslb.com/face.jpg")

        let info = try await client.generateQrCode()
        XCTAssertEqual(info.key, "k1")

        let requests = StubURLProtocol.requests()
        let navRequest = try XCTUnwrap(requests.first { $0.url?.path == "/x/web-interface/nav" })
        XCTAssertEqual(navRequest.url?.host, "api.bilibili.com")
        XCTAssertEqual(navRequest.value(forHTTPHeaderField: "Cookie"), "DedeUserID=42; SESSDATA=abc; bili_jct=def")

        let qrRequest = try XCTUnwrap(requests.first { $0.url?.path == "/x/passport-login/web/qrcode/generate" })
        XCTAssertEqual(qrRequest.url?.host, "passport.bilibili.com")
        XCTAssertNil(qrRequest.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(qrRequest.value(forHTTPHeaderField: "Referer"), "https://passport.bilibili.com/login")
    }

    func testFetchLoginStatusReturnsLoggedOutWithoutCookies() async throws {
        StubURLProtocol.install { _ in
            XCTFail("No request should be sent without stored cookies")
            return StubURLProtocol.Response(json: ["code": 0])
        }
        let status = try await makeClient().fetchLoginStatus()
        XCTAssertEqual(status, .loggedOut)
        XCTAssertTrue(StubURLProtocol.requests().isEmpty)
    }

    func testFetchLoginStatusTreatsNavMinus101AndIsLoginFalseAsLoggedOut() async throws {
        StubURLProtocol.install { _ in
            StubURLProtocol.Response(json: ["code": -101, "message": "账号未登录", "data": NSNull()])
        }
        let notLoggedIn = try await makeClient(cookieStore: fullCookieStore()).fetchLoginStatus()
        XCTAssertEqual(notLoggedIn, .loggedOut)

        StubURLProtocol.install { _ in
            StubURLProtocol.Response(json: [
                "code": 0,
                "message": "0",
                "data": ["isLogin": false, "mid": 0, "uname": ""]
            ])
        }
        let falseLogin = try await makeClient(cookieStore: fullCookieStore()).fetchLoginStatus()
        XCTAssertEqual(falseLogin, .loggedOut)
    }

    func testPollQrCodeMapsStatusesAndCapturesCookies() async throws {
        let cases: [(Int, QRCodePollStatus, Bool)] = [
            (86101, .waiting, false),
            (86090, .scanned, false),
            (86038, .expired, false),
            (0, .confirmed, true)
        ]
        for (innerCode, expectedStatus, confirmed) in cases {
            StubURLProtocol.install { request in
                XCTAssertEqual(request.url?.host, "passport.bilibili.com")
                XCTAssertEqual(request.url?.path, "/x/passport-login/web/qrcode/poll")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Referer"), "https://passport.bilibili.com/login")
                var data: [String: Any] = ["code": innerCode, "message": "msg"]
                if confirmed {
                    data["url"] = "https://passport.biligame.com/crossDomain?DedeUserID=42&SESSDATA=abc&bili_jct=def"
                }
                let json: [String: Any] = ["code": 0, "message": "0", "data": data]
                var headers = ["Content-Type": "application/json"]
                if confirmed {
                    headers["Set-Cookie"] = "SESSDATA=abc; Path=/; Domain=.bilibili.com; Max-Age=15552000"
                }
                return StubURLProtocol.Response(body: TestJSON.data(json), headers: headers)
            }
            let outcome = try await makeClient().pollQrCode(qrcodeKey: "key1")
            XCTAssertEqual(outcome.status, expectedStatus)
            let request = try XCTUnwrap(StubURLProtocol.requests().first)
            XCTAssertEqual(queryItems(of: request)["qrcode_key"], "key1")
            if confirmed {
                XCTAssertEqual(
                    outcome.loginURL,
                    "https://passport.biligame.com/crossDomain?DedeUserID=42&SESSDATA=abc&bili_jct=def"
                )
                XCTAssertEqual(outcome.setCookieHeaders, ["SESSDATA=abc; Path=/; Domain=.bilibili.com; Max-Age=15552000"])
            } else {
                XCTAssertTrue(outcome.setCookieHeaders.isEmpty)
            }
        }
    }

    // MARK: - Recommendations and music search

    func testFetchRecommendVideosSendsParamsAndMapsTrack() async throws {
        StubURLProtocol.install { request in
            XCTAssertEqual(request.url?.path, "/x/web-interface/index/top/rcmd")
            return StubURLProtocol.Response(json: [
                "code": 0,
                "data": [
                    "item": [
                        [
                            "bvid": "BV1xx411c7mD",
                            "id": 12345,
                            "cid": 67890,
                            "goto": "av",
                            "title": "周杰伦《晴天》官方MV",
                            "desc": "音乐",
                            "tid": 3,
                            "tname": "音乐",
                            "tag": "周杰伦 晴天 MV",
                            "pic": "//i0.hdslb.com/cover.jpg",
                            "owner": ["name": "杰威尔音乐", "face": "//i0.hdslb.com/face.jpg"],
                            "stat": ["view": "123.4万"],
                            "duration": 269
                        ]
                    ]
                ]
            ])
        }
        let client = makeClient()
        let videos = try await client.fetchRecommendVideos(seed: 3, ps: 30)
        XCTAssertEqual(videos.count, 1)
        let request = try XCTUnwrap(StubURLProtocol.requests().first)
        XCTAssertEqual(queryItems(of: request), [
            "ps": "30",
            "fresh_type": "3",
            "fresh_idx": "3",
            "fresh_idx_1h": "3",
            "feed_version": "V8"
        ])

        let track = try XCTUnwrap(TrackMapper.recommend(videos[0]))
        XCTAssertEqual(track.id, "BV1xx411c7mD")
        XCTAssertEqual(track.title, "周杰伦《晴天》官方MV")
        XCTAssertEqual(track.artist, "杰威尔音乐")
        XCTAssertEqual(track.uploaderName, "杰威尔音乐")
        XCTAssertEqual(track.videoTitle, "周杰伦《晴天》官方MV")
        XCTAssertEqual(track.bvid, "BV1xx411c7mD")
        XCTAssertEqual(track.aid, "12345")
        XCTAssertEqual(track.cid, "67890")
        XCTAssertEqual(track.source, "recommend")
        XCTAssertEqual(track.coverURL, "https://i0.hdslb.com/cover.jpg")
        XCTAssertEqual(track.playCount, 1_234_000)
        XCTAssertEqual(track.duration, 269, accuracy: 0.001)
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(videos[0]))
    }

    func testSearchVideosSendsMusicFiltersWhenProvided() async throws {
        StubURLProtocol.install { request in
            if request.url?.path == "/x/web-interface/nav" {
                return self.navResponse()
            }
            XCTAssertEqual(request.url?.path, "/x/web-interface/wbi/search/type")
            return StubURLProtocol.Response(json: self.searchPayload(result: []))
        }
        let client = makeClient()
        _ = try await client.searchVideos(
            keyword: "晴天",
            page: 1,
            pageSize: 20,
            tids: 3,
            order: "totalrank",
            duration: 1
        )
        let request = try XCTUnwrap(StubURLProtocol.requests().last)
        let items = queryItems(of: request)
        XCTAssertEqual(items["search_type"], "video")
        XCTAssertEqual(items["tids"], "3")
        XCTAssertEqual(items["order"], "totalrank")
        XCTAssertEqual(items["duration"], "1")
    }
}
