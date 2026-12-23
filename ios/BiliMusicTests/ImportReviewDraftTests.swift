import XCTest
@testable import BiliMusic

final class ImportReviewDraftTests: XCTestCase {
    func testDraftRoundTripKeepsOnlyConfirmedSelectionsInOriginalOrder() throws {
        let song = PlaylistImportSong(name: "曲目", artist: "歌手", album: nil, duration: 200, externalID: "1", source: .netease)
        let candidate = PlaylistMatchCandidate(bvid: "BV1rcmd00001", aid: nil, title: "原题", uploader: "UP", coverURL: nil, duration: 200, playCount: 1, score: 200, confidence: .exact, reason: "精确匹配")
        var matched = PlaylistImportItem(index: 0, song: song)
        matched.status = .matched
        matched.selected = candidate
        var review = PlaylistImportItem(index: 1, song: song)
        review.status = .needsReview
        review.selected = candidate
        let draft = ImportReviewDraft(items: [review, matched], selectedIDs: ["0", "1"])
        let decoded = try JSONDecoder().decode(ImportReviewDraft.self, from: JSONEncoder().encode(draft))
        XCTAssertEqual(decoded.items.count, 2)
        XCTAssertEqual(decoded.selectedTracks.map(\.id), [candidate.trackID])
        XCTAssertEqual(decoded.selectedTracks.first?.videoTitle, "原题")
        var unchecked = decoded
        unchecked.selectedIDs = []
        XCTAssertTrue(unchecked.selectedTracks.isEmpty)
    }

    func testTruncatedAndEmptyFilesAreNotComplete() {
        XCTAssertFalse(DownloadLogic.isCompleteFile(size: 0, expected: 0))
        XCTAssertFalse(DownloadLogic.isCompleteFile(size: 100, expected: 200))
        XCTAssertFalse(DownloadLogic.isCompleteFile(size: 201, expected: 200))
        XCTAssertTrue(DownloadLogic.isCompleteFile(size: 200, expected: 200))
        XCTAssertTrue(DownloadLogic.isCompleteFile(size: 200, expected: -1))
    }
}
