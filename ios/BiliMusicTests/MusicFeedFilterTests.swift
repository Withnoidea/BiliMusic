import XCTest
@testable import BiliMusic

final class MusicFeedFilterTests: XCTestCase {
    private func video(
        bvid: String? = "BV1xx411c7mD",
        goto: String? = "av",
        title: String = "晴天 MV",
        desc: String = "",
        tid: String? = "3",
        tname: String? = "音乐",
        tag: String = "",
        duration: String = "269",
        owner: String = "音乐UP"
    ) -> BiliRecommendVideo {
        BiliRecommendVideo(
            bvid: bvid,
            id: FlexibleString("123"),
            cid: FlexibleString("456"),
            goto: goto,
            title: title,
            desc: desc,
            tid: tid.map { FlexibleString($0) },
            tname: tname,
            tag: tag,
            pic: "//i0.hdslb.com/a.jpg",
            owner: BiliOwner(name: owner, face: nil),
            stat: BiliStat(view: FlexibleString("1000")),
            duration: FlexibleString(duration)
        )
    }

    func testMusicTIDPassesWithoutKeywords() {
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(title: "随便一个标题", tid: "3")))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(title: "随便一个标题", tid: "31")))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(title: "随便一个标题", tid: "267")))
        XCTAssertTrue(MusicFeedFilter.musicTIDs.contains(267))
        XCTAssertTrue(MusicFeedFilter.musicTIDs.contains(3))
        XCTAssertFalse(MusicFeedFilter.musicTIDs.contains(17))
    }

    func testNonMusicTIDRequiresIncludeKeywordInTitleTagOrDesc() {
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(title: "周杰伦《晴天》官方MV", tid: "17")))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(title: "周杰伦 晴天", tag: "翻唱", tid: "17")))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(title: "周杰伦 晴天", desc: "新歌现场", tid: "17")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(title: "游戏实况 第一期", desc: "高能", tag: "游戏", tid: "17")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(title: "随便一个标题", tid: nil, tag: "", desc: "")))
    }

    func testExcludedKeywordsRejectMusicAndNonMusicCategories() {
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(title: "吉他教学 晴天", tid: "3")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(title: "华语歌单合集", tid: "3")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(title: "Reaction to 晴天 MV", tid: "3")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(title: "耳机开箱评测", tid: "3")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(title: "年度歌曲盘点", tid: "3")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(title: "现场混剪", tid: "3", tag: "教学")))
    }

    func testEnglishKeywordsRespectWordBoundaries() {
        XCTAssertTrue(MusicFeedFilter.containsIncludedKeyword(in: "Ed Sheeran 现场"))
        XCTAssertTrue(MusicFeedFilter.containsIncludedKeyword(in: "晴天Cover"))
        XCTAssertFalse(MusicFeedFilter.containsIncludedKeyword(in: "loved"))
        XCTAssertFalse(MusicFeedFilter.containsIncludedKeyword(in: "pop song"))
        XCTAssertTrue(MusicFeedFilter.containsExcludedKeyword(in: "My Reaction"))
        XCTAssertFalse(MusicFeedFilter.containsExcludedKeyword(in: "reactionary"))
        XCTAssertTrue(MusicFeedFilter.containsExcludedKeyword(in: "吉他教学"))
    }

    func testDurationBounds() {
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(duration: "59")))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(duration: "60")))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(duration: "10:00")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(duration: "10:01")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(duration: "0")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(duration: "")))
    }

    func testGotoAndBVIDValidation() {
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(goto: "ad")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(goto: "live")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(goto: "article")))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(goto: "av")))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(goto: "AV")))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(goto: nil)))
        XCTAssertTrue(MusicFeedFilter.isEligibleVideo(video(goto: "")))

        XCTAssertTrue(MusicFeedFilter.isValidBVID("BV1xx411c7mD"))
        XCTAssertFalse(MusicFeedFilter.isValidBVID("BV123"))
        XCTAssertFalse(MusicFeedFilter.isValidBVID("av123"))
        XCTAssertFalse(MusicFeedFilter.isValidBVID("BV1xx411c7mD-extra"))
        XCTAssertFalse(MusicFeedFilter.isValidBVID("BV1xx411c7m!"))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(bvid: "bad-bvid")))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(bvid: nil)))
        XCTAssertFalse(MusicFeedFilter.isEligibleVideo(video(title: "   ")))
    }

    func testFilterDeduplicatesAndExcludesSeenIDs() {
        let first = video(bvid: "BV1aa411c7mD")
        let duplicate = video(bvid: "BV1aa411c7mD")
        let second = video(bvid: "BV1bb411c7mD")
        let third = video(bvid: "BV1cc411c7mD")
        let filtered = MusicFeedFilter.filterRecommendVideos([first, duplicate, second, third], excluding: ["BV1aa411c7mD"])
        XCTAssertEqual(filtered.compactMap(\.bvid), ["BV1bb411c7mD", "BV1cc411c7mD"])

        let deduped = MusicFeedFilter.filterRecommendVideos([first, duplicate, second])
        XCTAssertEqual(deduped.compactMap(\.bvid), ["BV1aa411c7mD", "BV1bb411c7mD"])
    }

    func testMusicCenterFilterUsesRelaxedDurationAndBlacklist() {
        XCTAssertTrue(MusicFeedFilter.acceptsMusicCenter(title: "晴天", duration: 269))
        XCTAssertTrue(MusicFeedFilter.acceptsMusicCenter(title: "晴天", duration: 0))
        XCTAssertTrue(MusicFeedFilter.acceptsMusicCenter(title: "晴天", duration: 900))
        XCTAssertFalse(MusicFeedFilter.acceptsMusicCenter(title: "晴天", duration: 29))
        XCTAssertFalse(MusicFeedFilter.acceptsMusicCenter(title: "晴天", duration: 901))
        XCTAssertFalse(MusicFeedFilter.acceptsMusicCenter(title: "吉他教学", duration: 269))
        XCTAssertFalse(MusicFeedFilter.acceptsMusicCenter(title: "   ", duration: 269))
    }

    func testTrackMapperRecommendRejectsInvalidBVID() {
        XCTAssertNil(TrackMapper.recommend(video(bvid: "bad-bvid")))
        let track = TrackMapper.recommend(video())
        XCTAssertEqual(track?.id, "BV1xx411c7mD")
        XCTAssertEqual(track?.title, "晴天 MV")
        XCTAssertEqual(track?.artist, "音乐UP")
        XCTAssertEqual(track?.uploaderName, "音乐UP")
        XCTAssertEqual(track?.source, "recommend")
    }
}
