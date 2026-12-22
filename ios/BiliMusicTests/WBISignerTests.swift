import XCTest
@testable import BiliMusic

final class WBISignerTests: XCTestCase {
    private let imgKey = "7cd084941338484aae1ad9425b84077c"
    private let subKey = "4932caff0ff746eab6f01bf08b70ac45"

    func testMixinKeyMatchesDesktopTable() {
        XCTAssertEqual(WBISigner.mixinKey(imgKey: imgKey, subKey: subKey), "ea1db124af3c7062474693fa704f4ff8")
        XCTAssertEqual(
            WBISigner.mixinKey(
                imgKey: "11111111111111111111111111111111",
                subKey: "22222222222222222222222222222222"
            ),
            "22112112121121221212212111121221"
        )
    }

    func testKeyFromURL() {
        XCTAssertEqual(
            WBISigner.key(fromURL: "https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png"),
            "7cd084941338484aae1ad9425b84077c"
        )
        XCTAssertEqual(WBISigner.key(fromURL: "https://example.com/a/b.webp"), "b")
        XCTAssertEqual(WBISigner.key(fromURL: ""), "")
    }

    func testStrippedValueRemovesBangQuoteParenStar() {
        XCTAssertEqual(WBISigner.strippedValue("a!b'c(d)e*f"), "abcdef")
        XCTAssertEqual(WBISigner.strippedValue("周杰伦 晴天!*'()"), "周杰伦 晴天")
    }

    func testEncodeURIComponentUsesRFC3986UnreservedSet() {
        XCTAssertEqual(
            WBISigner.encodeURIComponent("周杰伦 晴天~._-aA0"),
            "%E5%91%A8%E6%9D%B0%E4%BC%A6%20%E6%99%B4%E5%A4%A9~._-aA0"
        )
        XCTAssertEqual(WBISigner.encodeURIComponent("a b!()*'"), "a%20b%21%28%29%2A%27")
        XCTAssertEqual(WBISigner.encodeURIComponent("/?&=+"), "%2F%3F%26%3D%2B")
    }

    func testSignedQueryMatchesNodeVectorOne() {
        let params = [
            "search_type": "video",
            "keyword": "周杰伦 晴天!*'()",
            "page": "1",
            "page_size": "20"
        ]
        let query = WBISigner.signedQuery(params: params, imgKey: imgKey, subKey: subKey, wts: 1_700_000_000)
        XCTAssertEqual(
            query,
            "keyword=%E5%91%A8%E6%9D%B0%E4%BC%A6%20%E6%99%B4%E5%A4%A9&page=1&page_size=20&search_type=video&wts=1700000000&w_rid=afa4ee1349451cece35c24b7f0e6be04"
        )
    }

    func testSignedQueryMatchesNodeVectorTwo() {
        let params = [
            "foo": "a b/c?d=e&f",
            "keyword": "中文 + 测试~._-",
            "page": "2"
        ]
        let query = WBISigner.signedQuery(
            params: params,
            imgKey: "11111111111111111111111111111111",
            subKey: "22222222222222222222222222222222",
            wts: 1_700_000_001
        )
        XCTAssertEqual(
            query,
            "foo=a%20b%2Fc%3Fd%3De%26f&keyword=%E4%B8%AD%E6%96%87%20%2B%20%E6%B5%8B%E8%AF%95~._-&page=2&wts=1700000001&w_rid=dc5bd1291a6d7fa7ac07ca9c52bcc5f2"
        )
    }

    func testSignedQueryWithDateOverridesWtsAndSortsKeys() {
        let params = ["z": "1", "a": "2"]
        let query = WBISigner.signedQuery(
            params: params,
            imgKey: imgKey,
            subKey: subKey,
            now: Date(timeIntervalSince1970: 1_700_000_000)
        )
        XCTAssertTrue(query.hasPrefix("a=2&wts=1700000000&z=1&w_rid="))
        XCTAssertEqual(query.split(separator: "&").count, 4)
        XCTAssertEqual(query.components(separatedBy: "w_rid=").count, 2)
        XCTAssertEqual(query.components(separatedBy: "w_rid=")[1].count, 32)
    }

    func testMD5KnownVectors() {
        XCTAssertEqual(WBISigner.md5Hex(""), "d41d8cd98f00b204e9800998ecf8427e")
        XCTAssertEqual(WBISigner.md5Hex("abc"), "900150983cd24fb0d6963f7d28e17f72")
    }
}
