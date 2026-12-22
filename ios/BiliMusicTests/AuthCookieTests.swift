import XCTest
@testable import BiliMusic

final class AuthCookieTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func cookie(
        _ name: String,
        _ value: String,
        domain: String = ".bilibili.com",
        path: String = "/",
        expiresIn: TimeInterval = 3600
    ) -> AuthCookie {
        AuthCookie(name: name, value: value, domain: domain, path: path, expiresAt: now.addingTimeInterval(expiresIn))
    }

    func testSplitSetCookieHeadersHandlesCommasAndExpiresDates() {
        let combined = "SESSDATA=abc; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/, bili_jct=def; Path=/, DedeUserID=42; Max-Age=15552000"
        let pieces = AuthCookieLogic.splitSetCookieHeaders([combined])
        XCTAssertEqual(pieces.count, 3)
        XCTAssertTrue(pieces[0].hasPrefix("SESSDATA=abc; Expires=Wed, 21 Oct 2026 07:28:00 GMT"))
        XCTAssertTrue(pieces[1].hasPrefix("bili_jct=def"))
        XCTAssertTrue(pieces[2].hasPrefix("DedeUserID=42"))

        let separate = AuthCookieLogic.splitSetCookieHeaders(["SESSDATA=abc; Path=/", "bili_jct=def; Path=/"])
        XCTAssertEqual(separate.count, 2)
    }

    func testParseSetCookieValidatesDomainPathAndExpiry() throws {
        let parsed = try XCTUnwrap(AuthCookieLogic.parseSetCookie(
            "SESSDATA=abc%2Cdef; Path=/; Domain=.bilibili.com; Max-Age=120; HttpOnly; Secure",
            now: now
        ))
        XCTAssertEqual(parsed.name, "SESSDATA")
        XCTAssertEqual(parsed.value, "abc%2Cdef")
        XCTAssertEqual(parsed.domain, ".bilibili.com")
        XCTAssertEqual(parsed.path, "/")
        XCTAssertEqual(parsed.expiresAt, now.addingTimeInterval(120))

        let expiresText = "Wed, 21 Oct 2026 07:28:00 GMT"
        let expectedDate = try XCTUnwrap(AuthCookieLogic.parseHTTPDate(expiresText))
        let dated = try XCTUnwrap(AuthCookieLogic.parseSetCookie(
            "bili_jct=def; Expires=\(expiresText); Path=/",
            now: now
        ))
        XCTAssertEqual(dated.expiresAt, expectedDate)

        let defaultLifetime = try XCTUnwrap(AuthCookieLogic.parseSetCookie("DedeUserID=42", now: now))
        XCTAssertEqual(defaultLifetime.expiresAt, now.addingTimeInterval(AuthCookieLogic.persistentLifetime))
        XCTAssertEqual(defaultLifetime.path, "/")

        XCTAssertNil(AuthCookieLogic.parseSetCookie("SESSDATA=abc; Domain=.evil.com", now: now))
        XCTAssertNil(AuthCookieLogic.parseSetCookie("=missingname; Domain=.bilibili.com", now: now))
        XCTAssertNil(AuthCookieLogic.parseSetCookie("novalue", now: now))

        let expired = try XCTUnwrap(AuthCookieLogic.parseSetCookie("SESSDATA=old; Max-Age=0", now: now))
        XCTAssertTrue(expired.isExpired(now: now))
    }

    func testCookiesFromLoginURLPreservesPercentEncodingAndAllowlist() {
        let url = "https://passport.biligame.com/crossDomain?DedeUserID=42&SESSDATA=abc%2Cdef%2A11&bili_jct=def&sid=xyz&uid=ignored"
        let cookies = AuthCookieLogic.cookiesFromLoginURL(url, now: now)
        let byName = Dictionary(uniqueKeysWithValues: cookies.map { ($0.name, $0.value) })
        XCTAssertEqual(byName["SESSDATA"], "abc%2Cdef%2A11")
        XCTAssertEqual(byName["DedeUserID"], "42")
        XCTAssertEqual(byName["bili_jct"], "def")
        XCTAssertEqual(byName["sid"], "xyz")
        XCTAssertNil(byName["uid"])

        XCTAssertTrue(AuthCookieLogic.cookiesFromLoginURL("https://evil.example.com/?SESSDATA=abc", now: now).isEmpty)
        XCTAssertTrue(AuthCookieLogic.cookiesFromLoginURL(nil, now: now).isEmpty)
    }

    func testMergeLoginCookiesFromHeadersAndURLFallback() throws {
        let headers = [
            "SESSDATA=abc; Path=/; Domain=.bilibili.com; Max-Age=3600",
            "bili_jct=def; Path=/; Domain=.bilibili.com",
            "DedeUserID=42; Path=/; Domain=.bilibili.com"
        ]
        let merged = try AuthCookieLogic.mergeLoginCookies(
            setCookieHeaders: headers,
            loginURL: nil,
            existing: [],
            now: now
        )
        XCTAssertEqual(merged.map(\.name), ["DedeUserID", "SESSDATA", "bili_jct"])

        let fallback = try AuthCookieLogic.mergeLoginCookies(
            setCookieHeaders: ["SESSDATA=abc; Path=/; Domain=.bilibili.com"],
            loginURL: "https://passport.biligame.com/crossDomain?DedeUserID=42&bili_jct=def",
            existing: [],
            now: now
        )
        let values = Dictionary(uniqueKeysWithValues: fallback.map { ($0.name, $0.value) })
        XCTAssertEqual(values["DedeUserID"], "42")
        XCTAssertEqual(values["bili_jct"], "def")
        XCTAssertEqual(values["SESSDATA"], "abc")

        XCTAssertThrowsError(try AuthCookieLogic.mergeLoginCookies(
            setCookieHeaders: ["SESSDATA=abc; Path=/; Domain=.bilibili.com"],
            loginURL: nil,
            existing: [],
            now: now
        )) { error in
            XCTAssertEqual(error as? AuthCookieError, .incompleteCredentials)
        }
    }

    func testMergeLoginCookiesKeepsSameAccountAndDropsSwitchedAccountExtras() throws {
        let existing = [
            cookie("DedeUserID__ckMd5", "oldck"),
            cookie("sid", "oldsid"),
            cookie("DedeUserID", "42")
        ]
        let sameAccount = try AuthCookieLogic.mergeLoginCookies(
            setCookieHeaders: [
                "SESSDATA=abc; Path=/; Domain=.bilibili.com",
                "DedeUserID=42; Path=/; Domain=.bilibili.com",
                "bili_jct=def; Path=/; Domain=.bilibili.com"
            ],
            loginURL: nil,
            existing: existing,
            now: now
        )
        XCTAssertEqual(sameAccount.first { $0.name == "sid" }?.value, "oldsid")
        XCTAssertEqual(sameAccount.first { $0.name == "DedeUserID__ckMd5" }?.value, "oldck")

        let switched = try AuthCookieLogic.mergeLoginCookies(
            setCookieHeaders: [
                "SESSDATA=new; Path=/; Domain=.bilibili.com",
                "DedeUserID=99; Path=/; Domain=.bilibili.com",
                "bili_jct=newdef; Path=/; Domain=.bilibili.com"
            ],
            loginURL: nil,
            existing: existing,
            now: now
        )
        XCTAssertNil(switched.first { $0.name == "sid" })
        XCTAssertNil(switched.first { $0.name == "DedeUserID__ckMd5" })
        XCTAssertEqual(switched.first { $0.name == "DedeUserID" }?.value, "99")
    }

    func testMergeLoginCookiesRejectsExpiredCredentials() {
        let existing = [
            cookie("SESSDATA", "old", expiresIn: -10),
            cookie("bili_jct", "def"),
            cookie("DedeUserID", "42")
        ]
        XCTAssertThrowsError(try AuthCookieLogic.mergeLoginCookies(
            setCookieHeaders: ["SESSDATA=old; Path=/; Domain=.bilibili.com; Max-Age=0"],
            loginURL: nil,
            existing: existing,
            now: now
        )) { error in
            XCTAssertEqual(error as? AuthCookieError, .incompleteCredentials)
        }
    }

    func testCookieMatchingAndHeader() {
        let cookies = [
            cookie("SESSDATA", "abc"),
            cookie("bili_jct", "def"),
            cookie("Expired", "x", expiresIn: -1),
            cookie("OtherDomain", "y", domain: ".example.com")
        ]
        XCTAssertEqual(
            AuthCookieLogic.cookieHeader(from: cookies, host: "api.bilibili.com", now: now),
            "SESSDATA=abc; bili_jct=def"
        )
        XCTAssertNil(AuthCookieLogic.cookieHeader(from: cookies, host: "evilbilibili.com", now: now))
        XCTAssertNil(AuthCookieLogic.cookieHeader(from: cookies, host: "cdn.example.org", now: now))

        let restricted = cookie("bili_jct", "def", path: "/x")
        XCTAssertTrue(restricted.matches(host: "api.bilibili.com", path: "/x/y", now: now))
        XCTAssertFalse(restricted.matches(host: "api.bilibili.com", path: "/y", now: now))

        XCTAssertTrue(cookie("SESSDATA", "abc", expiresIn: -5).isExpired(now: now))
    }
}
