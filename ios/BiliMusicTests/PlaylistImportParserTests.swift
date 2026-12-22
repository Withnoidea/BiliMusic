import XCTest
@testable import BiliMusic

final class PlaylistImportParserTests: XCTestCase {
    func testParsesNeteaseLinksAndNumericIDs() {
        let result = PlaylistImportParser.parse("""
        https://music.163.com/#/playlist?id=123456
        https://music.163.com/playlist/789012
        345678
        """)
        XCTAssertTrue(result.invalidLines.isEmpty)
        XCTAssertFalse(result.truncated)
        XCTAssertEqual(result.links.count, 3)
        XCTAssertEqual(result.links.map(\.source), [.netease, .netease, .netease])
        XCTAssertEqual(result.links.map(\.identifier), ["123456", "789012", "345678"])
    }

    func testParsesQQLinksAndShareKeys() {
        let result = PlaylistImportParser.parse("""
        https://y.qq.com/n/ryqq/playlist/8721389473
        https://y.qq.com/n/yqq/playsquare/1234567.html
        https://y.qq.com/base/fcgi-bin/u?__=AbC123-x
        """)
        XCTAssertTrue(result.invalidLines.isEmpty)
        XCTAssertEqual(result.links.map(\.source), [.qq, .qq, .qq])
        XCTAssertEqual(result.links.map(\.identifier), ["8721389473", "1234567", "AbC123-x"])
    }

    func testDeduplicatesLinksAndCollectsInvalidLines() {
        let result = PlaylistImportParser.parse("""
        https://music.163.com/playlist?id=111
        https://music.163.com/playlist?id=111
        not a link
        https://example.com/playlist/222
        111

        """)
        XCTAssertEqual(result.links.count, 1)
        XCTAssertEqual(result.links.map(\.identifier), ["111"])
        XCTAssertEqual(result.invalidLines, ["not a link", "https://example.com/playlist/222"])
    }

    func testTruncatesAtTenLinks() {
        let lines = (1...12).map { String(1000 + $0) }.joined(separator: "\n")
        let result = PlaylistImportParser.parse(lines)
        XCTAssertEqual(result.links.count, PlaylistImportParser.maxLinks)
        XCTAssertTrue(result.truncated)
        XCTAssertEqual(result.links.last?.identifier, "1010")
    }

    func testEmptyInputAndInvalidLines() {
        let empty = PlaylistImportParser.parse("  \n\n  ")
        XCTAssertTrue(empty.links.isEmpty)
        XCTAssertTrue(empty.invalidLines.isEmpty)
        XCTAssertFalse(empty.truncated)

        let invalid = PlaylistImportParser.parse("hello world")
        XCTAssertTrue(invalid.links.isEmpty)
        XCTAssertEqual(invalid.invalidLines, ["hello world"])
        XCTAssertNil(PlaylistImportParser.parseLine("https://music.163.com/artist?id=1"))
    }
}
