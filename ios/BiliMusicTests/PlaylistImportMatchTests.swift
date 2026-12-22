import XCTest
@testable import BiliMusic

final class PlaylistImportMatchTests: XCTestCase {
    private func video(
        bvid: String? = "BV1xx411c7mD",
        aid: String? = "123",
        title: String,
        author: String = "",
        play: String? = "1000",
        duration: String? = "4:29",
        pic: String? = nil
    ) -> BiliSearchVideo {
        BiliSearchVideo(
            bvid: bvid,
            aid: aid.map { FlexibleString($0) },
            title: title,
            author: author,
            play: play.map { FlexibleString($0) },
            duration: duration.map { FlexibleString($0) },
            pic: pic
        )
    }

    private func candidate(
        _ id: String,
        score: Int,
        confidence: MatchConfidence,
        valid: Bool = true
    ) -> PlaylistMatchCandidate {
        PlaylistMatchCandidate(
            bvid: valid ? id : nil,
            aid: nil,
            title: "候选 \(id)",
            uploader: "UP",
            coverURL: nil,
            duration: 200,
            playCount: 0,
            score: score,
            confidence: confidence,
            reason: "测试"
        )
    }

    func testCleanTitleStripsHTMLBracketsAndNoise() {
        XCTAssertEqual(
            PlaylistMatchEngine.cleanTitle("【官方MV】周杰伦 - 晴天（高清版）.mp4"),
            "周杰伦 - 晴天"
        )
        XCTAssertEqual(
            PlaylistMatchEngine.cleanTitle("<em class=\"keyword\">晴天</em>"),
            "晴天"
        )
        XCTAssertEqual(PlaylistMatchEngine.cleanTitle("[Live版] 晴天 HQ"), "晴天")
        XCTAssertEqual(PlaylistMatchEngine.normalize("A-b C! 晴天"), "abc晴天")
    }

    func testTitleSimilarityUsesEqualityContainsAndLevenshtein() {
        XCTAssertEqual(PlaylistMatchEngine.titleSimilarity("晴天", "晴天"), 100)
        XCTAssertEqual(PlaylistMatchEngine.titleSimilarity("晴天", "晴天吉他版"), 85)
        XCTAssertEqual(PlaylistMatchEngine.titleSimilarity("abc", "abd"), 100.0 - 1.0 / 3.0 * 200.0, accuracy: 0.001)
        XCTAssertEqual(PlaylistMatchEngine.titleSimilarity("晴天", "七里香"), 0, accuracy: 0.001)
        XCTAssertEqual(PlaylistMatchEngine.titleSimilarity("", "晴天"), 0)
    }

    func testArtistMatchRules() {
        XCTAssertEqual(PlaylistMatchEngine.artistMatch(trackArtist: "", videoTitle: "晴天", videoUploader: "UP"), 30)
        XCTAssertEqual(PlaylistMatchEngine.artistMatch(trackArtist: "周杰伦", videoTitle: "晴天 - 周杰伦", videoUploader: "UP"), 100)
        XCTAssertEqual(PlaylistMatchEngine.artistMatch(trackArtist: "周杰伦", videoTitle: "晴天", videoUploader: "周杰伦官方"), 100)
        XCTAssertEqual(PlaylistMatchEngine.artistMatch(trackArtist: "周杰伦/费玉清", videoTitle: "千里之外 费玉清", videoUploader: "UP"), 80)
        XCTAssertEqual(PlaylistMatchEngine.artistMatch(trackArtist: "周杰伦", videoTitle: "晴天", videoUploader: "其他UP"), 10)
        XCTAssertEqual(PlaylistMatchEngine.primaryArtist("周杰伦 / 费玉清"), "周杰伦")
        XCTAssertEqual(PlaylistMatchEngine.searchQuery(name: "【官方MV】晴天", artist: "周杰伦/费玉清"), "晴天 周杰伦")
    }

    func testDurationScoreAndPlayCountBoost() {
        XCTAssertEqual(PlaylistMatchEngine.durationScore(trackDuration: nil, videoDuration: 200), 50)
        XCTAssertEqual(PlaylistMatchEngine.durationScore(trackDuration: 200, videoDuration: 0), 50)
        XCTAssertEqual(PlaylistMatchEngine.durationScore(trackDuration: 200, videoDuration: 202), 100)
        XCTAssertEqual(PlaylistMatchEngine.durationScore(trackDuration: 200, videoDuration: 208), 80)
        XCTAssertEqual(PlaylistMatchEngine.durationScore(trackDuration: 200, videoDuration: 215), 60)
        XCTAssertEqual(PlaylistMatchEngine.durationScore(trackDuration: 200, videoDuration: 225), 40)
        XCTAssertEqual(PlaylistMatchEngine.durationScore(trackDuration: 200, videoDuration: 260), 20)

        XCTAssertEqual(PlaylistMatchEngine.playCountBoost(1_000_000), 100)
        XCTAssertEqual(PlaylistMatchEngine.playCountBoost(100_000), 70)
        XCTAssertEqual(PlaylistMatchEngine.playCountBoost(10_000), 40)
        XCTAssertEqual(PlaylistMatchEngine.playCountBoost(1_000), 20)
        XCTAssertEqual(PlaylistMatchEngine.playCountBoost(999), 5)
    }

    func testConfidenceRules() {
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 85, artistScore: 80, videoTitle: "晴天"), .exact)
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 84, artistScore: 100, videoTitle: "晴天"), .cover)
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 70, artistScore: 10, videoTitle: "晴天 翻唱"), .cover)
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 69, artistScore: 10, videoTitle: "晴天 翻唱"), .weak)
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 70, artistScore: 10, videoTitle: "晴天 Remix"), .remix)
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 69, artistScore: 10, videoTitle: "晴天 Remix"), .weak)
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 70, artistScore: 10, videoTitle: "晴天 现场"), .live)
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 60, artistScore: 50, videoTitle: "晴天"), .cover)
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 50, artistScore: 0, videoTitle: "晴天"), .weak)
        XCTAssertEqual(PlaylistMatchEngine.detectConfidence(titleSim: 49, artistScore: 0, videoTitle: "晴天"), .none)
    }

    func testScoreCandidateComputesWeightedScoreAndFields() throws {
        let scored = try XCTUnwrap(PlaylistMatchEngine.scoreCandidate(
            video(
                title: "<em class=\"keyword\">晴天</em> - 周杰伦",
                author: "音乐UP",
                play: "12345",
                duration: "4:29",
                pic: "//i0.hdslb.com/a.jpg"
            ),
            name: "晴天",
            artist: "周杰伦",
            duration: 269
        ))
        XCTAssertEqual(scored.title, "晴天 - 周杰伦")
        XCTAssertEqual(scored.uploader, "音乐UP")
        XCTAssertEqual(scored.bvid, "BV1xx411c7mD")
        XCTAssertEqual(scored.aid, "123")
        XCTAssertEqual(scored.coverURL, "https://i0.hdslb.com/a.jpg")
        XCTAssertEqual(scored.duration, 269, accuracy: 0.001)
        XCTAssertEqual(scored.playCount, 12345)
        XCTAssertEqual(scored.confidence, .exact)
        XCTAssertEqual(scored.score, 84)
        XCTAssertTrue(scored.reason.contains("标题匹配"))
        XCTAssertTrue(scored.reason.contains("艺人匹配"))
        XCTAssertTrue(scored.reason.contains("时长接近"))

        XCTAssertNil(PlaylistMatchEngine.scoreCandidate(
            video(bvid: nil, aid: nil, title: "无标识"),
            name: "无标识",
            artist: "歌手",
            duration: 200
        ))
    }

    func testScoreAndSortMergeAndPickBest() {
        let exactVideo = video(bvid: "BV1exact00001", title: "晴天 - 周杰伦", author: "周杰伦", play: "500000", duration: "4:29")
        // "BV1exact00001" has 13 characters; scoring only checks non-empty bvid.
        let weakVideo = video(bvid: "BV1weak000001", title: "晴天 吉他教学", author: "某UP", play: "100", duration: "8:40")
        let sorted = PlaylistMatchEngine.scoreAndSort(
            videos: [weakVideo, exactVideo],
            name: "晴天",
            artist: "周杰伦",
            duration: 269
        )
        XCTAssertEqual(sorted.map(\.id), ["BV1exact00001", "BV1weak000001"])
        XCTAssertGreaterThan(sorted[0].score, sorted[1].score)

        let merged = PlaylistMatchEngine.mergeCandidates(sorted, [sorted[0], candidate("BV1other00001", score: 50, confidence: .cover)])
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged.first?.id, "BV1exact00001")

        let invalidExact = candidate("BV1invalid001", score: 100, confidence: .exact, valid: false)
        let weakValid = candidate("BV1weak000001", score: 40, confidence: .weak)
        XCTAssertTrue(invalidExact.isValid == false)
        XCTAssertEqual(PlaylistMatchEngine.pickBest([invalidExact, weakValid])?.id, "BV1weak000001")
        XCTAssertNil(PlaylistMatchEngine.pickBest([candidate("BV1none000001", score: 80, confidence: .none)]))
        XCTAssertEqual(PlaylistMatchEngine.confidenceRank(.exact), 5)
        XCTAssertEqual(PlaylistMatchEngine.confidenceRank(.none), 0)
    }

    func testMakeTrackUsesExternalMetadataAndBilibiliSource() {
        let song = PlaylistImportSong(
            name: "晴天",
            artist: "周杰伦",
            album: "叶惠美",
            duration: 269,
            externalID: "186016",
            source: .netease
        )
        let candidate = PlaylistMatchCandidate(
            bvid: "BV1xx411c7mD",
            aid: "123",
            title: "周杰伦《晴天》官方MV",
            uploader: "杰威尔音乐",
            coverURL: "https://i0.hdslb.com/cover.jpg",
            duration: 270,
            playCount: 1_000_000,
            score: 95,
            confidence: .exact,
            reason: "标题匹配"
        )
        let track = candidate.makeTrack(for: song)
        XCTAssertEqual(track.id, "BV1xx411c7mD")
        XCTAssertEqual(track.title, "晴天")
        XCTAssertEqual(track.artist, "周杰伦")
        XCTAssertEqual(track.album, "叶惠美")
        XCTAssertEqual(track.duration, 270, accuracy: 0.001)
        XCTAssertEqual(track.bvid, "BV1xx411c7mD")
        XCTAssertEqual(track.aid, "123")
        XCTAssertEqual(track.playCount, 1_000_000)
        XCTAssertEqual(track.source, "netease")
        XCTAssertEqual(track.uploaderName, "杰威尔音乐")
        XCTAssertEqual(track.videoTitle, "周杰伦《晴天》官方MV")
        XCTAssertEqual(track.coverURL, "https://i0.hdslb.com/cover.jpg")
    }
}
