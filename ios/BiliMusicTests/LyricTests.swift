import XCTest
@testable import BiliMusic

final class LRCParserTests: XCTestCase {
    func testParsesBasicSyncedLines() {
        let lrc = """
        [ti:晴天]
        [ar:周杰伦]
        [00:00.50]第一句
        [00:12.34]第二句
        [01:02.345]第三句
        """
        let lines = LRCParser.parse(lrc)
        XCTAssertEqual(lines.count, 3)
        XCTAssertEqual(lines[0].time, 0.5, accuracy: 0.0001)
        XCTAssertEqual(lines[0].text, "第一句")
        XCTAssertEqual(lines[1].time, 12.34, accuracy: 0.0001)
        XCTAssertEqual(lines[2].time, 62.345, accuracy: 0.0001)
        XCTAssertNil(lines[0].translation)
    }

    func testParsesMultipleTimeTagsOnOneLine() {
        let lines = LRCParser.parse("[00:10.00][00:20.00]重复副歌\n[00:15.00]中间")
        XCTAssertEqual(lines.map(\.time), [10, 15, 20])
        XCTAssertEqual(lines.map(\.text), ["重复副歌", "中间", "重复副歌"])
    }

    func testAppliesOffsetAndClampsAtZero() {
        let lines = LRCParser.parse("[offset:500]\n[00:01.00]一\n[00:05.00]二")
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].time, 0.5, accuracy: 0.0001)
        XCTAssertEqual(lines[1].time, 4.5, accuracy: 0.0001)

        let clamped = LRCParser.parse("[offset:2000]\n[00:01.00]一")
        XCTAssertEqual(clamped[0].time, 0, accuracy: 0.0001)
    }

    func testSortsUnsortedLinesAndMergesSameTimestampAsTranslation() {
        let lrc = """
        [00:20.00]Later
        [00:10.00]Hello
        [00:10.00]你好
        [00:10.00]你好
        """
        let lines = LRCParser.parse(lrc)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].time, 10, accuracy: 0.0001)
        XCTAssertEqual(lines[0].text, "Hello")
        XCTAssertEqual(lines[0].translation, "你好")
        XCTAssertEqual(lines[1].text, "Later")
    }

    func testSkipsMetadataAndEmptyTextLines() {
        let lines = LRCParser.parse("[ti:Title]\n[ar:Artist]\n[by:someone]\n[00:01.00]\n[00:02.00]内容")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].text, "内容")
    }

    func testShortAndLongFractions() {
        let lines = LRCParser.parse("[00:01.5]半秒\n[00:02.05]五十毫秒\n[00:03:12]冒号毫秒")
        XCTAssertEqual(lines[0].time, 1.5, accuracy: 0.0001)
        XCTAssertEqual(lines[1].time, 2.05, accuracy: 0.0001)
        XCTAssertEqual(lines[2].time, 3.012, accuracy: 0.0001)
    }

    func testPlainLinesAndMakeResultFallback() {
        let plain = "第一行\n[ti:忽略]\n\n第二行"
        let result = LRCParser.makeResult(
            trackName: "歌",
            artistName: "手",
            sourceId: "12345",
            content: plain,
            instrumental: false
        )
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.synced, false)
        XCTAssertEqual(result?.lines.map(\.text), ["第一行", "第二行"])
        XCTAssertEqual(result?.lines.map(\.time), [-1, -1])
        XCTAssertEqual(result?.source, "qq")
    }

    func testMakeResultWithSyncedContentAndSourceDetection() {
        let result = LRCParser.makeResult(
            trackName: "歌",
            artistName: "手",
            sourceId: "lrclib:99",
            content: "[00:01.00]Hello",
            instrumental: false
        )
        XCTAssertEqual(result?.synced, true)
        XCTAssertEqual(result?.source, "lrclib")
        XCTAssertEqual(result?.lines.count, 1)
    }

    func testInstrumentalAllowsEmptyLinesOtherwiseNil() {
        let instrumental = LRCParser.makeResult(
            trackName: "纯音乐",
            artistName: "某人",
            sourceId: "42",
            content: "",
            instrumental: true
        )
        XCTAssertEqual(instrumental?.instrumental, true)
        XCTAssertEqual(instrumental?.lines.isEmpty, true)
        XCTAssertEqual(instrumental?.synced, false)

        XCTAssertNil(
            LRCParser.makeResult(
                trackName: "无",
                artistName: "无",
                sourceId: "42",
                content: "   ",
                instrumental: false
            )
        )
    }

    func testActiveIndexBinarySearchWithOffset() {
        let lines = [
            LyricLine(time: 1, text: "a", translation: nil),
            LyricLine(time: 5, text: "b", translation: nil),
            LyricLine(time: 10, text: "c", translation: nil)
        ]
        XCTAssertNil(LRCParser.activeIndex(lines: lines, time: 0.5, offset: 0))
        XCTAssertEqual(LRCParser.activeIndex(lines: lines, time: 1, offset: 0), 0)
        XCTAssertEqual(LRCParser.activeIndex(lines: lines, time: 4.9, offset: 0), 0)
        XCTAssertEqual(LRCParser.activeIndex(lines: lines, time: 5, offset: 0), 1)
        XCTAssertEqual(LRCParser.activeIndex(lines: lines, time: 100, offset: 0), 2)
        // Positive offset delays lyrics: at t=1.5 with +1s offset line 0 is not active yet.
        XCTAssertNil(LRCParser.activeIndex(lines: lines, time: 1.5, offset: 1))
        XCTAssertEqual(LRCParser.activeIndex(lines: lines, time: 2, offset: 1), 0)
        XCTAssertNil(LRCParser.activeIndex(lines: [], time: 1, offset: 0))
    }
}

final class LyricMatcherTests: XCTestCase {
    func testCleanTitleRemovesBracketNoiseAndSeparators() {
        XCTAssertEqual(LyricMatcher.cleanTitle("【官方MV】周杰伦 - 晴天"), "周杰伦 晴天")
        XCTAssertEqual(LyricMatcher.cleanTitle("晴天 (Live)"), "晴天")
        XCTAssertEqual(LyricMatcher.cleanTitle("晴天（翻唱）"), "晴天")
        XCTAssertEqual(LyricMatcher.cleanTitle("《晴天》周杰伦 Official Video"), "晴天 周杰伦")
    }

    func testCleanTitleFallsBackToTrimmedRawWhenEverythingRemoved() {
        XCTAssertEqual(LyricMatcher.cleanTitle("   "), "")
        let raw = "官方MV完整版"
        XCTAssertEqual(LyricMatcher.cleanTitle(raw), "官方MV完整版")
    }

    func testQuotedTitles() {
        XCTAssertEqual(LyricMatcher.quotedTitles("《晴天》- 周杰伦"), ["晴天"])
        XCTAssertEqual(LyricMatcher.quotedTitles("翻唱<稻香>合集"), ["稻香"])
        XCTAssertTrue(LyricMatcher.quotedTitles("没有书名号").isEmpty)
    }

    func testQueryCandidatesPreferTitleWithArtist() {
        let candidates = LyricMatcher.queryCandidates(rawTitle: "晴天", artist: "周杰伦")
        XCTAssertEqual(Array(candidates.prefix(2)), ["晴天 周杰伦", "周杰伦 晴天"])
        XCTAssertTrue(candidates.contains("晴天"))
        XCTAssertLessThanOrEqual(candidates.count, 8)
    }

    func testQueryCandidatesFilterMetaTitles() {
        XCTAssertTrue(LyricMatcher.queryCandidates(rawTitle: "BV1xx411c7mD").isEmpty)
        XCTAssertTrue(LyricMatcher.queryCandidates(rawTitle: "av170001").isEmpty)
    }

    func testQueryCandidatesUseQuotedTitleAndOriginalTitle() {
        let candidates = LyricMatcher.queryCandidates(
            rawTitle: "【翻唱】《晴天》",
            artist: "",
            originalTitle: "原曲名"
        )
        XCTAssertTrue(candidates.contains("原曲名"))
        XCTAssertTrue(candidates.contains("晴天"))
    }

    func testNormAndDice() {
        XCTAssertEqual(LyricMatcher.norm("Hello, World!"), "helloworld")
        XCTAssertEqual(LyricMatcher.dice("abc", "abc"), 1, accuracy: 0.0001)
        XCTAssertEqual(LyricMatcher.dice("晴天", "晴天娃娃"), 0.86, accuracy: 0.0001)
        XCTAssertEqual(LyricMatcher.dice("abc", ""), 0, accuracy: 0.0001)
        XCTAssertEqual(LyricMatcher.dice("abcd", "wxyz"), 0, accuracy: 0.0001)
        XCTAssertGreaterThan(LyricMatcher.dice("周杰伦晴天", "周杰伦晴天"), 0.99)
    }

    func testNormIncludes() {
        XCTAssertTrue(LyricMatcher.normIncludes("晴天 (Live)", "晴天"))
        XCTAssertFalse(LyricMatcher.normIncludes("晴天", "晴"))
    }

    func testScoreAndQualifyExactMatch() {
        let context = LyricMatchContext(rawTitle: "晴天", duration: 269, artistName: "周杰伦")
        let candidate = LyricCandidate(
            id: "1",
            songId: "1",
            trackName: "晴天",
            artistName: "周杰伦",
            albumName: "叶惠美",
            duration: 269,
            instrumental: false
        )
        let score = LyricMatcher.scoreCandidate(candidate, context: context)
        XCTAssertEqual(score, 360 + 180 + 130, accuracy: 0.0001)
        XCTAssertTrue(LyricMatcher.qualifies(candidate, context: context, score: score))
    }

    func testScoreRejectsUnrelatedCandidateEvenAboveThreshold() {
        let context = LyricMatchContext(rawTitle: "晴天", duration: 269, artistName: "周杰伦")
        let candidate = LyricCandidate(
            id: "2",
            songId: "2",
            trackName: "稻香",
            artistName: "周杰伦",
            albumName: "",
            duration: 223,
            instrumental: false
        )
        let score = LyricMatcher.scoreCandidate(candidate, context: context)
        XCTAssertEqual(score, 180 - (46 * 1.25), accuracy: 0.0001)
        XCTAssertFalse(LyricMatcher.qualifies(candidate, context: context, score: score))
    }

    func testScoreAppliesAccompanimentAndCoverPenalty() {
        let context = LyricMatchContext(rawTitle: "晴天", duration: 269, artistName: "周杰伦")
        let base = LyricCandidate(
            id: "3",
            songId: "3",
            trackName: "晴天",
            artistName: "周杰伦",
            albumName: "",
            duration: 269,
            instrumental: false
        )
        let karaoke = LyricCandidate(
            id: "4",
            songId: "4",
            trackName: "晴天 (伴奏)",
            artistName: "周杰伦",
            albumName: "",
            duration: 269,
            instrumental: false
        )
        let baseScore = LyricMatcher.scoreCandidate(base, context: context)
        let karaokeScore = LyricMatcher.scoreCandidate(karaoke, context: context)
        XCTAssertLessThan(karaokeScore, baseScore)
        XCTAssertLessThan(karaokeScore, 650 - 120)
    }

    func testLongVideoPenaltyAndQuotedMatch() {
        let context = LyricMatchContext(rawTitle: "《晴天》翻唱合集", duration: 3600, artistName: "")
        let short = LyricCandidate(
            id: "5",
            songId: "5",
            trackName: "晴天",
            artistName: "",
            albumName: "",
            duration: 269,
            instrumental: false
        )
        let score = LyricMatcher.scoreCandidate(short, context: context)
        // quoted match 1.0 * 300 + dice(晴天, context.clean) * 180 + duration diff penalty -360
        XCTAssertLessThan(score, 300)
        XCTAssertTrue(LyricMatcher.qualifies(short, context: context, score: 500))
        XCTAssertFalse(LyricMatcher.qualifies(short, context: context, score: 119.9))
    }
}
