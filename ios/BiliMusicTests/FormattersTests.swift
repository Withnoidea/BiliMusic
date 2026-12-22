import XCTest
@testable import BiliMusic

final class FormattersTests: XCTestCase {
    func testParseDurationHandlesSecondsAndClockFormats() {
        XCTAssertEqual(Formatters.parseDuration("245"), 245, accuracy: 0.001)
        XCTAssertEqual(Formatters.parseDuration("245.5"), 245.5, accuracy: 0.001)
        XCTAssertEqual(Formatters.parseDuration("4:05"), 245, accuracy: 0.001)
        XCTAssertEqual(Formatters.parseDuration("03:45"), 225, accuracy: 0.001)
        XCTAssertEqual(Formatters.parseDuration("1:02:03"), 3723, accuracy: 0.001)
        XCTAssertEqual(Formatters.parseDuration(" 2:30 "), 150, accuracy: 0.001)
    }

    func testParseDurationRejectsMissingAndInvalidValues() {
        XCTAssertEqual(Formatters.parseDuration(nil), 0, accuracy: 0.001)
        XCTAssertEqual(Formatters.parseDuration(""), 0, accuracy: 0.001)
        XCTAssertEqual(Formatters.parseDuration("   "), 0, accuracy: 0.001)
        XCTAssertEqual(Formatters.parseDuration("abc"), 0, accuracy: 0.001)
        XCTAssertEqual(Formatters.parseDuration("-30"), 0, accuracy: 0.001)
    }

    func testTimeAndDurationFormatting() {
        XCTAssertEqual(Formatters.time(0), "00:00")
        XCTAssertEqual(Formatters.time(59.9), "00:59")
        XCTAssertEqual(Formatters.time(245), "04:05")
        XCTAssertEqual(Formatters.time(3661), "1:01:01")
        XCTAssertEqual(Formatters.time(-5), "00:00")
        XCTAssertEqual(Formatters.time(.infinity), "00:00")
        XCTAssertEqual(Formatters.duration(0), "--:--")
        XCTAssertEqual(Formatters.duration(.nan), "--:--")
        XCTAssertEqual(Formatters.duration(269), "04:29")
    }

    func testSanitizePlayCount() {
        XCTAssertEqual(Formatters.sanitizePlayCount(FlexibleString("12345")), 12345)
        XCTAssertEqual(Formatters.sanitizePlayCount(FlexibleString("1.5万")), 15000)
        XCTAssertEqual(Formatters.sanitizePlayCount(FlexibleString("2亿")), 200_000_000)
        XCTAssertEqual(Formatters.sanitizePlayCount(FlexibleString("--")), nil)
        XCTAssertNil(Formatters.sanitizePlayCount(nil))
    }

    func testCompactCount() {
        XCTAssertEqual(Formatters.compactCount(nil), "—")
        XCTAssertEqual(Formatters.compactCount(999), "999")
        XCTAssertEqual(Formatters.compactCount(12345), "1.2万")
        XCTAssertEqual(Formatters.compactCount(230_000_000), "2.3亿")
    }

    func testStripHTMLRemovesTagsAndDecodesEntities() {
        XCTAssertEqual(Formatters.stripHTML("<em class=\"keyword\">晴天</em> - 周杰伦"), "晴天 - 周杰伦")
        XCTAssertEqual(Formatters.stripHTML("A &amp; B &lt;3 &quot;hi&quot; &#39;x&#39;"), "A & B <3 \"hi\" 'x'")
        XCTAssertEqual(Formatters.stripHTML("&#x4E2D;&#25991;"), "中文")
        XCTAssertEqual(Formatters.stripHTML("  纯文本  "), "纯文本")
    }

    func testNormalizeHTTPS() {
        XCTAssertEqual(
            Formatters.normalizeCoverURL("//i0.hdslb.com/bfs/archive/a.jpg"),
            "https://i0.hdslb.com/bfs/archive/a.jpg"
        )
        XCTAssertEqual(
            Formatters.normalizeCoverURL("http://i0.hdslb.com/bfs/archive/a.jpg"),
            "https://i0.hdslb.com/bfs/archive/a.jpg"
        )
        XCTAssertEqual(
            Formatters.normalizeCoverURL("https://i0.hdslb.com/bfs/archive/a.jpg"),
            "https://i0.hdslb.com/bfs/archive/a.jpg"
        )
        XCTAssertNil(Formatters.normalizeHTTPS(nil))
        XCTAssertNil(Formatters.normalizeHTTPS("  "))
    }
}
