import XCTest
@testable import BiliMusic

final class DownloadLogicTests: XCTestCase {
    func testSanitizeFilenameReplacesIllegalCharactersAndTrims() {
        XCTAssertEqual(DownloadLogic.sanitizeFilename("a/b\\c:d*e?f\"g<h>i|j%k"), "a_b_c_d_e_f_g_h_i_j_k")
        XCTAssertEqual(DownloadLogic.sanitizeFilename("\tname\n"), "_name_")
        XCTAssertEqual(DownloadLogic.sanitizeFilename("title...   "), "title")
        XCTAssertEqual(DownloadLogic.sanitizeFilename("   "), "untitled")
        XCTAssertEqual(DownloadLogic.sanitizeFilename(""), "untitled")
    }

    func testSanitizeFilenameTruncatesTo65Characters() {
        let long = String(repeating: "歌", count: 80)
        let sanitized = DownloadLogic.sanitizeFilename(long)
        XCTAssertEqual(sanitized.count, 65)
    }

    func testFilenameCombinesTitleArtistIDAndFormat() {
        let track = Track(
            id: "BV1xx411c7mD",
            title: "晴天",
            artist: "周杰伦",
            album: nil,
            coverURL: nil,
            duration: 269,
            bvid: "BV1xx411c7mD",
            aid: nil,
            cid: nil
        )
        XCTAssertEqual(DownloadLogic.filename(for: track, format: "flac"), "晴天 - 周杰伦_BV1xx411c7mD.flac")
        XCTAssertEqual(DownloadLogic.filename(for: track, format: "M4A"), "晴天 - 周杰伦_BV1xx411c7mD.m4a")
        XCTAssertEqual(DownloadLogic.filename(for: track, format: ""), "晴天 - 周杰伦_BV1xx411c7mD.m4a")

        let unknownArtist = Track(
            id: "a1",
            title: "无题",
            artist: "",
            album: nil,
            coverURL: nil,
            duration: 0,
            bvid: nil,
            aid: nil,
            cid: nil
        )
        XCTAssertEqual(DownloadLogic.filename(for: unknownArtist, format: "mp3"), "无题 - 未知歌手_a1.mp3")
    }

    func testFilenameTruncatesLongIDPart() {
        let track = Track(
            id: String(repeating: "x", count: 60),
            title: "T",
            artist: "A",
            album: nil,
            coverURL: nil,
            duration: 0,
            bvid: nil,
            aid: nil,
            cid: nil
        )
        let name = DownloadLogic.filename(for: track, format: "m4a")
        XCTAssertEqual(name, "T - A_\(String(repeating: "x", count: 28)).m4a")
    }

    func testRecoveredJobsMarksActiveAsFailedAndKeepsOthers() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let track = TestData.track("t1")
        let jobs = [
            DownloadJob(id: "a", track: track, state: .queued, percent: 0, error: nil, filename: nil, createdAt: now),
            DownloadJob(id: "b", track: track, state: .resolving, percent: 0, error: nil, filename: nil, createdAt: now),
            DownloadJob(id: "c", track: track, state: .downloading, percent: 42, error: nil, filename: "x.m4a", createdAt: now),
            DownloadJob(id: "d", track: track, state: .completed, percent: 100, error: nil, filename: "y.m4a", createdAt: now),
            DownloadJob(id: "e", track: track, state: .failed, percent: nil, error: "原错误", filename: nil, createdAt: now)
        ]
        let recovered = DownloadLogic.recoveredJobs(jobs)
        XCTAssertEqual(recovered[0].state, .failed)
        XCTAssertEqual(recovered[0].error, "上次下载已中断，点击重试")
        XCTAssertNil(recovered[0].percent)
        XCTAssertEqual(recovered[1].state, .failed)
        XCTAssertEqual(recovered[2].state, .failed)
        XCTAssertNil(recovered[2].percent)
        XCTAssertEqual(recovered[3].state, .completed)
        XCTAssertEqual(recovered[3].percent, 100)
        XCTAssertEqual(recovered[4].state, .failed)
        XCTAssertEqual(recovered[4].error, "原错误")
    }

    func testFriendlyMessageMapsBiliErrors() {
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: BiliError.rateLimited), "B站暂时限制请求，请稍候再重试")
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: BiliError.notLoggedIn), "音频链接已失效，点击重试将重新获取")
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: BiliError.noAudioStream), "未找到可用音频流")
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: BiliError.notFound), "音频不存在或已失效")
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: BiliError.network), "网络连接中断，请检查网络后重试")
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: BiliError.server(500, "崩溃")), "服务暂时不可用（500）：崩溃")
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: LyricsError.unavailable), "暂时无法连接歌词服务，请稍后重试")
    }

    func testFriendlyMessageMapsURLErrors() {
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: URLError(.notConnectedToInternet)), "网络连接中断，请检查网络后重试")
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: URLError(.timedOut)), "网络连接中断，请检查网络后重试")
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: URLError(.cancelled)), "下载已取消")
        XCTAssertEqual(
            DownloadLogic.friendlyMessage(for: URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP 412"])),
            "B站暂时限制请求，请稍候再重试"
        )
        XCTAssertEqual(
            DownloadLogic.friendlyMessage(for: URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP 403"])),
            "音频链接已失效，点击重试将重新获取"
        )
    }

    func testFriendlyMessageMapsDiskErrors() {
        let outOfSpace = NSError(domain: NSCocoaErrorDomain, code: CocoaError.Code.fileWriteOutOfSpace.rawValue, userInfo: nil)
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: outOfSpace), "磁盘空间不足，请释放空间后重试")
        let noPermission = NSError(domain: NSCocoaErrorDomain, code: CocoaError.Code.fileWriteNoPermission.rawValue, userInfo: nil)
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: noPermission), "无法写入下载目录，请检查存储权限")
        let generic = NSError(domain: "TestDomain", code: 1, userInfo: [NSLocalizedDescriptionKey: "No space left on device"])
        XCTAssertEqual(DownloadLogic.friendlyMessage(for: generic), "磁盘空间不足，请释放空间后重试")
    }

    func testMaxConcurrentIsTwo() {
        XCTAssertEqual(DownloadLogic.maxConcurrent, 2)
    }
}
