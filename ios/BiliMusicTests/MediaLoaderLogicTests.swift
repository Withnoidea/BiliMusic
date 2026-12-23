import XCTest
import UniformTypeIdentifiers
@testable import BiliMusic

final class MediaLoaderLogicTests: XCTestCase {
    func testCustomURLAndLoaderIDRoundTrip() throws {
        let upstream = try XCTUnwrap(URL(string: "https://upos-sz-mirror.bilivideo.com/audio/abc.m4s?deadline=1"))
        let custom = try XCTUnwrap(MediaLoaderLogic.customURL(for: upstream, id: "loader-1"))
        XCTAssertEqual(custom.scheme, MediaLoaderLogic.scheme)
        XCTAssertEqual(custom.host, "stream")
        XCTAssertEqual(custom.path, "/loader-1/audio.m4s")
        XCTAssertEqual(MediaLoaderLogic.loaderID(from: custom), "loader-1")
        XCTAssertNil(MediaLoaderLogic.loaderID(from: upstream))

        let noExtension = try XCTUnwrap(URL(string: "https://upos.bilivideo.com/stream?id=1"))
        let fallback = try XCTUnwrap(MediaLoaderLogic.customURL(for: noExtension, id: "id"))
        XCTAssertEqual(fallback.path, "/id/audio.m4s")

        let badExtension = try XCTUnwrap(URL(string: "https://upos.bilivideo.com/a/weird.e-t/"))
        let sanitized = try XCTUnwrap(MediaLoaderLogic.customURL(for: badExtension, id: "id2"))
        XCTAssertEqual(sanitized.path, "/id2/audio.m4s")
    }

    func testAllowedHosts() {
        XCTAssertTrue(MediaLoaderLogic.isAllowedHost("bilivideo.com"))
        XCTAssertTrue(MediaLoaderLogic.isAllowedHost("upos-sz-mirror.bilivideo.com"))
        XCTAssertTrue(MediaLoaderLogic.isAllowedHost("UPOS.BILIVIDEO.CN."))
        XCTAssertTrue(MediaLoaderLogic.isAllowedHost("abc.akamaized.net"))
        XCTAssertFalse(MediaLoaderLogic.isAllowedHost("evilbilivideo.com"))
        XCTAssertFalse(MediaLoaderLogic.isAllowedHost("bilivideo.com.evil.com"))
        XCTAssertFalse(MediaLoaderLogic.isAllowedHost("example.com"))
        XCTAssertFalse(MediaLoaderLogic.isAllowedHost(nil))
        XCTAssertFalse(MediaLoaderLogic.isAllowedHost("  "))
    }

    func testSanitizedUpstreamUpgradesHTTPAndRejectsUnsafeURLs() throws {
        let http = try XCTUnwrap(URL(string: "http://upos.bilivideo.com/a.m4s"))
        XCTAssertEqual(MediaLoaderLogic.sanitizedUpstream(http)?.absoluteString, "https://upos.bilivideo.com/a.m4s")

        let port80 = try XCTUnwrap(URL(string: "http://upos.bilivideo.com:80/a.m4s"))
        XCTAssertEqual(MediaLoaderLogic.sanitizedUpstream(port80)?.absoluteString, "https://upos.bilivideo.com/a.m4s")

        let port8082 = try XCTUnwrap(URL(string: "https://upos.bilivideo.com:8082/a.m4s"))
        XCTAssertEqual(MediaLoaderLogic.sanitizedUpstream(port8082)?.port, 8082)

        let badPort = try XCTUnwrap(URL(string: "https://upos.bilivideo.com:8443/a.m4s"))
        XCTAssertNil(MediaLoaderLogic.sanitizedUpstream(badPort))

        let credentials = try XCTUnwrap(URL(string: "https://user:pass@upos.bilivideo.com/a.m4s"))
        XCTAssertNil(MediaLoaderLogic.sanitizedUpstream(credentials))

        let disallowed = try XCTUnwrap(URL(string: "https://example.com/a.m4s"))
        XCTAssertNil(MediaLoaderLogic.sanitizedUpstream(disallowed))

        let ftp = try XCTUnwrap(URL(string: "ftp://upos.bilivideo.com/a.m4s"))
        XCTAssertNil(MediaLoaderLogic.sanitizedUpstream(ftp))
    }

    func testRedirectURLEnforcesHopLimitAndHostAllowlist() throws {
        let allowed = try XCTUnwrap(URL(string: "https://cdn.akamaized.net/a.m4s"))
        let disallowed = try XCTUnwrap(URL(string: "https://evil.example.com/a.m4s"))
        XCTAssertNil(MediaLoaderLogic.redirectURL(from: allowed, hop: 0))
        XCTAssertEqual(MediaLoaderLogic.redirectURL(from: allowed, hop: 1), allowed)
        XCTAssertEqual(MediaLoaderLogic.redirectURL(from: allowed, hop: MediaLoaderLogic.maxRedirects), allowed)
        XCTAssertNil(MediaLoaderLogic.redirectURL(from: allowed, hop: MediaLoaderLogic.maxRedirects + 1))
        XCTAssertNil(MediaLoaderLogic.redirectURL(from: disallowed, hop: 1))
        XCTAssertNil(MediaLoaderLogic.redirectURL(from: nil, hop: 1))
    }

    func testRangeHeaderCalculation() {
        XCTAssertEqual(MediaLoaderLogic.rangeHeader(offset: 0, length: 100, requestsAllToEnd: false), "bytes=0-99")
        XCTAssertEqual(MediaLoaderLogic.rangeHeader(offset: 50, length: 1, requestsAllToEnd: false), "bytes=50-50")
        XCTAssertEqual(MediaLoaderLogic.rangeHeader(offset: 50, length: 0, requestsAllToEnd: false), "bytes=50-")
        XCTAssertEqual(MediaLoaderLogic.rangeHeader(offset: 50, length: 100, requestsAllToEnd: true), "bytes=50-")
        XCTAssertEqual(MediaLoaderLogic.rangeHeader(offset: -10, length: 10, requestsAllToEnd: false), "bytes=0-9")
        XCTAssertEqual(MediaLoaderLogic.rangeHeader(offset: 0, length: Int.max, requestsAllToEnd: false), "bytes=0-")
    }

    func testContentRangeParsing() {
        let parsed = MediaLoaderLogic.parseContentRange("bytes 0-99/1000")
        XCTAssertEqual(parsed?.start, 0)
        XCTAssertEqual(parsed?.end, 99)
        XCTAssertEqual(parsed?.total, 1000)

        let openTotal = MediaLoaderLogic.parseContentRange("bytes 100-199/*")
        XCTAssertEqual(openTotal?.start, 100)
        XCTAssertEqual(openTotal?.end, 199)
        XCTAssertNil(openTotal?.total)

        XCTAssertNil(MediaLoaderLogic.parseContentRange("bytes */1000"))
        XCTAssertNil(MediaLoaderLogic.parseContentRange("invalid"))
        XCTAssertNil(MediaLoaderLogic.parseContentRange(nil))

        XCTAssertEqual(MediaLoaderLogic.parseContentRangeTotal("bytes 0-0/12345"), 12345)
        XCTAssertNil(MediaLoaderLogic.parseContentRangeTotal("bytes 0-0/*"))
    }

    func testContentTypeUTIFallbacks() {
        let audioByMime = MediaLoaderLogic.contentTypeUTI(mimeType: "audio/mp4; codecs=mp4a.40.2", fileExtension: "m4s")
        XCTAssertFalse(audioByMime.isEmpty)

        let expectedM4A = UTType(filenameExtension: "m4a")?.identifier
        XCTAssertEqual(MediaLoaderLogic.contentTypeUTI(mimeType: nil, fileExtension: "m4a"), expectedM4A)

        let audioFallback = MediaLoaderLogic.contentTypeUTI(mimeType: "audio/x-unknown", fileExtension: "zzz")
        XCTAssertEqual(audioFallback, UTType.audio.identifier)

        let dataFallback = MediaLoaderLogic.contentTypeUTI(mimeType: "application/x-unknown", fileExtension: "zzz")
        XCTAssertEqual(dataFallback, UTType.data.identifier)
    }
}
