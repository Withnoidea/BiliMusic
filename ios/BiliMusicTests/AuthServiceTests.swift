import XCTest
@testable import BiliMusic

private final class AuthStubURLProtocol: URLProtocol, @unchecked Sendable {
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

    typealias Handler = @Sendable (URLRequest) throws -> Response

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

private final class MemoryCookieStore: CookieStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var cookies: [AuthCookie]
    private var failNextSave = false
    private(set) var saveCount = 0

    init(cookies: [AuthCookie] = []) {
        self.cookies = cookies
    }

    func load() -> [AuthCookie] {
        lock.lock()
        defer { lock.unlock() }
        return cookies
    }

    @discardableResult
    func save(_ cookies: [AuthCookie]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        saveCount += 1
        if failNextSave {
            failNextSave = false
            return false
        }
        self.cookies = cookies
        return true
    }

    func clear() {
        lock.lock()
        cookies = []
        lock.unlock()
    }

    func cookieHeader(for host: String) -> String? {
        AuthCookieLogic.cookieHeader(from: load(), host: host)
    }

    func setFailNextSave(_ value: Bool) {
        lock.lock()
        failNextSave = value
        lock.unlock()
    }
}

@MainActor
final class AuthServiceTests: XCTestCase {
    private func makeTempDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BiliMusicAuthTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makeService(store: MemoryCookieStore, directory: URL) -> AuthService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AuthStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        let client = BiliClient(session: session, cookieStore: store)
        let profileStore = JSONStateStore<AuthProfileCache>(
            fileName: "auth-profile.v1.json",
            directory: directory,
            defaultValue: { AuthProfileCache() }
        )
        return AuthService(
            client: client,
            cookieStore: store,
            profileStore: profileStore,
            pollIntervalNanoseconds: 1_000_000
        )
    }

    private func fullCookies() -> [AuthCookie] {
        let expires = Date().addingTimeInterval(3600)
        return [
            AuthCookie(name: "SESSDATA", value: "abc", domain: ".bilibili.com", path: "/", expiresAt: expires),
            AuthCookie(name: "bili_jct", value: "def", domain: ".bilibili.com", path: "/", expiresAt: expires),
            AuthCookie(name: "DedeUserID", value: "42", domain: ".bilibili.com", path: "/", expiresAt: expires)
        ]
    }

    private func installSuccessStub(navIsLogin: Bool = true, navCode: Int = 0) {
        AuthStubURLProtocol.install { request in
            switch request.url?.path {
            case "/x/passport-login/web/qrcode/generate":
                return AuthStubURLProtocol.Response(json: [
                    "code": 0,
                    "data": [
                        "url": "https://account.bilibili.com/h5/auth?qrcode_key=key1",
                        "qrcode_key": "key1"
                    ]
                ])
            case "/x/passport-login/web/qrcode/poll":
                return AuthStubURLProtocol.Response(
                    body: TestJSON.data([
                        "code": 0,
                        "message": "0",
                        "data": [
                            "code": 0,
                            "message": "成功",
                            "url": "https://passport.biligame.com/crossDomain?DedeUserID=42&SESSDATA=abc&bili_jct=def"
                        ]
                    ]),
                    headers: [
                        "Content-Type": "application/json",
                        "Set-Cookie": "SESSDATA=abc; Path=/; Domain=.bilibili.com; Max-Age=15552000"
                    ]
                )
            case "/x/web-interface/nav":
                if navCode != 0 {
                    return AuthStubURLProtocol.Response(json: [
                        "code": navCode,
                        "message": "账号未登录",
                        "data": NSNull()
                    ])
                }
                return AuthStubURLProtocol.Response(json: [
                    "code": 0,
                    "message": "0",
                    "data": [
                        "isLogin": navIsLogin,
                        "mid": 42,
                        "uname": "测试用户",
                        "face": "//i0.hdslb.com/face.jpg"
                    ]
                ])
            default:
                return AuthStubURLProtocol.Response(json: ["code": 0])
            }
        }
    }

    private func waitUntil(
        timeout: TimeInterval = 10,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @escaping () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                let paths = AuthStubURLProtocol.requests().compactMap { $0.url?.path }.joined(separator: ", ")
                XCTFail("Timed out waiting for condition; captured requests: \(paths)", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testQRLoginSuccessStoresCookiesAndProfile() async {
        installSuccessStub()
        let store = MemoryCookieStore()
        let directory = makeTempDirectory()
        let service = makeService(store: store, directory: directory)

        service.beginLoginIfNeeded()
        await waitUntil { service.isLoggedIn && service.state == .success }

        XCTAssertEqual(service.username, "测试用户")
        XCTAssertEqual(service.uid, "42")
        XCTAssertEqual(service.avatarURL, "https://i0.hdslb.com/face.jpg")
        XCTAssertEqual(Set(store.load().map(\.name)), ["SESSDATA", "DedeUserID", "bili_jct"])

        let cached = JSONStateStore<AuthProfileCache>(
            fileName: "auth-profile.v1.json",
            directory: directory,
            defaultValue: { AuthProfileCache() }
        ).load()
        XCTAssertEqual(cached.uid, "42")
        XCTAssertEqual(cached.uname, "测试用户")

        let paths = AuthStubURLProtocol.requests().map { $0.url?.path ?? "" }
        XCTAssertEqual(paths, [
            "/x/passport-login/web/qrcode/generate",
            "/x/passport-login/web/qrcode/poll",
            "/x/web-interface/nav"
        ])
    }

    func testConfirmedLoginCanRetryAfterSaveFailure() async {
        installSuccessStub()
        let store = MemoryCookieStore()
        store.setFailNextSave(true)
        let service = makeService(store: store, directory: makeTempDirectory())

        service.beginLoginIfNeeded()
        await waitUntil {
            if case .confirmedRetry = service.state { return true }
            return false
        }
        XCTAssertFalse(service.isLoggedIn)
        XCTAssertTrue(store.load().isEmpty)

        service.retryConfirmedLogin()
        await waitUntil { service.isLoggedIn && service.state == .success }
        XCTAssertGreaterThanOrEqual(store.saveCount, 2)
        XCTAssertEqual(Set(store.load().map(\.name)), ["SESSDATA", "DedeUserID", "bili_jct"])
    }

    func testConsecutiveNetworkErrorsStopPolling() async {
        AuthStubURLProtocol.install { request in
            if request.url?.path == "/x/passport-login/web/qrcode/generate" {
                return AuthStubURLProtocol.Response(json: [
                    "code": 0,
                    "data": ["url": "https://account.bilibili.com/h5/auth?qrcode_key=key1", "qrcode_key": "key1"]
                ])
            }
            if request.url?.path == "/x/passport-login/web/qrcode/poll" {
                throw URLError(.notConnectedToInternet)
            }
            return AuthStubURLProtocol.Response(json: ["code": 0])
        }
        let service = makeService(store: MemoryCookieStore(), directory: makeTempDirectory())
        defer { service.handleSheetDismissed() }
        service.beginLoginIfNeeded()
        await waitUntil {
            if case .failed = service.state { return true }
            return false
        }
        let pollCount = AuthStubURLProtocol.requests().filter {
            $0.url?.path == "/x/passport-login/web/qrcode/poll"
        }.count
        XCTAssertEqual(pollCount, 3)
        if case .failed = service.state {} else { XCTFail("Expected failure after three network errors, got \(service.state)") }
    }

    func testRiskControlFailsImmediatelyWithoutRetry() async {
        AuthStubURLProtocol.install { request in
            if request.url?.path == "/x/passport-login/web/qrcode/generate" {
                return AuthStubURLProtocol.Response(json: [
                    "code": 0,
                    "data": ["url": "https://account.bilibili.com/h5/auth?qrcode_key=key1", "qrcode_key": "key1"]
                ])
            }
            if request.url?.path == "/x/passport-login/web/qrcode/poll" {
                return AuthStubURLProtocol.Response(json: [
                    "code": -352,
                    "message": "风控校验失败",
                    "data": NSNull()
                ])
            }
            return AuthStubURLProtocol.Response(json: ["code": 0])
        }
        let service = makeService(store: MemoryCookieStore(), directory: makeTempDirectory())
        service.beginLoginIfNeeded()
        await waitUntil {
            if case .failed = service.state { return true }
            return false
        }
        let pollCount = AuthStubURLProtocol.requests().filter {
            $0.url?.path == "/x/passport-login/web/qrcode/poll"
        }.count
        XCTAssertEqual(pollCount, 1)
    }

    func testLogoutClearsCookiesProfileAndState() async {
        installSuccessStub()
        let store = MemoryCookieStore()
        let directory = makeTempDirectory()
        let service = makeService(store: store, directory: directory)
        service.beginLoginIfNeeded()
        await waitUntil { service.isLoggedIn }

        service.logout()
        XCTAssertFalse(service.isLoggedIn)
        XCTAssertTrue(store.load().isEmpty)
        XCTAssertNil(service.uid)
        XCTAssertEqual(service.state, .idle)
        let cached = JSONStateStore<AuthProfileCache>(
            fileName: "auth-profile.v1.json",
            directory: directory,
            defaultValue: { AuthProfileCache() }
        ).load()
        XCTAssertNil(cached.uid)
    }

    func testRefreshStatusRestoresSessionAndClearsRejectedCookies() async {
        installSuccessStub()
        let store = MemoryCookieStore(cookies: fullCookies())
        let service = makeService(store: store, directory: makeTempDirectory())
        await service.refreshStatus()
        XCTAssertTrue(service.isLoggedIn)
        XCTAssertEqual(service.username, "测试用户")
        XCTAssertEqual(service.uid, "42")

        installSuccessStub(navCode: -101)
        let rejectingStore = MemoryCookieStore(cookies: fullCookies())
        let rejectingService = makeService(store: rejectingStore, directory: makeTempDirectory())
        await rejectingService.refreshStatus()
        XCTAssertFalse(rejectingService.isLoggedIn)
        XCTAssertTrue(rejectingStore.load().isEmpty)
    }
}
