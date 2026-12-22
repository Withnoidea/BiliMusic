import XCTest
@testable import BiliMusic

final class DownloadSessionConfigTests: XCTestCase {
    func testBackgroundSessionIdentifierDerivesFromBundleIdentifier() {
        XCTAssertEqual(DownloadLogic.backgroundSessionIdentifier(bundleIdentifier: "com.example.bilimusic"), "com.example.bilimusic.downloads")
        XCTAssertEqual(DownloadLogic.backgroundSessionIdentifier(bundleIdentifier: "  com.foo.app  "), "com.foo.app.downloads")
        XCTAssertEqual(DownloadLogic.backgroundSessionIdentifier(bundleIdentifier: nil), "com.example.bilimusic.downloads")
        XCTAssertEqual(DownloadLogic.backgroundSessionIdentifier(bundleIdentifier: "   "), "com.example.bilimusic.downloads")
        XCTAssertEqual(DownloadLogic.backgroundSessionIdentifier(bundleIdentifier: ""), "com.example.bilimusic.downloads")
    }

    func testReconciledJobsKeepsLiveTasksAndFailsOrphans() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let track = TestData.track("t1")
        let jobs = [
            DownloadJob(id: "live-queued", track: track, state: .queued, percent: 0, error: nil, filename: nil, createdAt: now),
            DownloadJob(id: "live-downloading", track: track, state: .downloading, percent: 40, error: nil, filename: "a.m4a", createdAt: now),
            DownloadJob(id: "orphan-resolving", track: track, state: .resolving, percent: 0, error: nil, filename: nil, createdAt: now),
            DownloadJob(id: "orphan-downloading", track: track, state: .downloading, percent: 55, error: nil, filename: "b.m4a", createdAt: now),
            DownloadJob(id: "done", track: track, state: .completed, percent: 100, error: nil, filename: "c.m4a", createdAt: now),
            DownloadJob(id: "failed", track: track, state: .failed, percent: nil, error: "旧错误", filename: nil, createdAt: now)
        ]
        let reconciled = DownloadLogic.reconciledJobs(
            jobs,
            liveJobIDs: ["live-queued", "live-downloading", "done"]
        )
        XCTAssertEqual(reconciled[0].state, .queued)
        XCTAssertEqual(reconciled[1].state, .downloading)
        XCTAssertEqual(reconciled[1].percent, 40)
        XCTAssertEqual(reconciled[2].state, .failed)
        XCTAssertNil(reconciled[2].percent)
        XCTAssertEqual(reconciled[2].error, "上次下载已中断，点击重试")
        XCTAssertEqual(reconciled[3].state, .failed)
        XCTAssertNil(reconciled[3].percent)
        XCTAssertEqual(reconciled[4].state, .completed)
        XCTAssertEqual(reconciled[4].percent, 100)
        XCTAssertEqual(reconciled[5].state, .failed)
        XCTAssertEqual(reconciled[5].error, "旧错误")
    }
}
