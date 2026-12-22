import XCTest
@testable import BiliMusic

final class AudioStreamSelectorTests: XCTestCase {
    private let low = AudioStream(
        id: 30216,
        bandwidth: 67_000,
        mimeType: "audio/mp4",
        codecs: "mp4a.40.2",
        baseURL: "https://cdn.example.com/low.m4s",
        backupURLs: ["https://cdn.example.com/low-backup.m4s"]
    )
    private let high = AudioStream(
        id: 30280,
        bandwidth: 192_000,
        mimeType: "audio/mp4",
        codecs: "mp4a.40.2",
        baseURL: "https://cdn.example.com/high.m4s",
        backupURLs: []
    )
    private let flac = AudioStream(
        id: 30251,
        bandwidth: 900_000,
        mimeType: "audio/mp4",
        codecs: "fLaC",
        baseURL: "https://cdn.example.com/hifi.flac",
        backupURLs: []
    )

    func testStandardPicksLowestBandwidthOrdinaryStream() throws {
        let selected = try AudioStreamSelector.select(streams: [high, low, flac], quality: .standard)
        XCTAssertEqual(selected.url, low.baseURL)
        XCTAssertEqual(selected.backupURLs, low.backupURLs)
        XCTAssertEqual(selected.qualityLabel, "AAC · 67 kbps")
        XCTAssertFalse(selected.isLosslessFallback)
        XCTAssertEqual(selected.format, "m4a")
    }

    func testHighPicksHighestBandwidthOrdinaryStream() throws {
        let selected = try AudioStreamSelector.select(streams: [low, high, flac], quality: .high)
        XCTAssertEqual(selected.url, high.baseURL)
        XCTAssertEqual(selected.qualityLabel, "AAC · 192 kbps")
        XCTAssertFalse(selected.isLosslessFallback)
    }

    func testLosslessPicksFlacWhenAvailable() throws {
        let selected = try AudioStreamSelector.select(streams: [low, high, flac], quality: .lossless)
        XCTAssertEqual(selected.url, flac.baseURL)
        XCTAssertEqual(selected.qualityLabel, "FLAC · 900 kbps")
        XCTAssertFalse(selected.isLosslessFallback)
        XCTAssertEqual(selected.format, "flac")
    }

    func testLosslessFallsBackToOrdinaryStreamAndMarksLabel() throws {
        let selected = try AudioStreamSelector.select(streams: [low, high], quality: .lossless)
        XCTAssertEqual(selected.url, high.baseURL)
        XCTAssertTrue(selected.isLosslessFallback)
        XCTAssertEqual(selected.qualityLabel, "AAC · 192 kbps（音源未提供无损）")
        XCTAssertEqual(selected.format, "m4a")
    }

    func testLosslessDetectionUsesIDOrCodec() {
        XCTAssertTrue(AudioStreamSelector.isLossless(flac))
        let alac = AudioStream(id: 30250, bandwidth: 800_000, mimeType: "audio/mp4", codecs: "alac", baseURL: "x", backupURLs: [])
        XCTAssertTrue(AudioStreamSelector.isLossless(alac))
        let mimeOnly = AudioStream(id: 1, bandwidth: 800_000, mimeType: "audio/flac", codecs: "", baseURL: "x", backupURLs: [])
        XCTAssertTrue(AudioStreamSelector.isLossless(mimeOnly))
        XCTAssertFalse(AudioStreamSelector.isLossless(high))
    }

    func testOnlyLosslessStreamsStillResolvesForAnyQuality() throws {
        let selected = try AudioStreamSelector.select(streams: [flac], quality: .high)
        XCTAssertEqual(selected.url, flac.baseURL)
        XCTAssertFalse(selected.isLosslessFallback)
    }

    func testEmptyStreamsThrowsNoAudioStream() {
        XCTAssertThrowsError(try AudioStreamSelector.select(streams: [], quality: .high)) { error in
            XCTAssertEqual(error as? BiliError, .noAudioStream)
        }
    }

    func testAvailableStreamsMergesDashSourcesAndSkipsEmptyBaseURL() {
        let flacDTO = BiliDashAudio(
            id: FlexibleString("30251"),
            bandwidth: FlexibleString("900000"),
            mimeType: "audio/mp4",
            codecs: "fLaC",
            baseUrl: "https://cdn.example.com/hifi.flac",
            backupUrl: ["https://cdn.example.com/hifi-backup.flac", ""]
        )
        let dolbyDTO = BiliDashAudio(
            id: FlexibleString("30250"),
            bandwidth: FlexibleString("448000"),
            mimeType: "audio/mp4",
            codecs: "ec-3",
            baseUrl: "https://cdn.example.com/dolby.m4s",
            backupUrl: nil
        )
        let emptyDTO = BiliDashAudio(
            id: FlexibleString("30216"),
            bandwidth: FlexibleString("67000"),
            mimeType: "audio/mp4",
            codecs: "mp4a.40.2",
            baseUrl: "  ",
            backupUrl: nil
        )
        let streams = AudioStreamSelector.availableStreams(
            audio: [emptyDTO, BiliDashAudio(
                id: FlexibleString("30280"),
                bandwidth: FlexibleString("192000"),
                mimeType: "audio/mp4",
                codecs: "mp4a.40.2",
                baseUrl: "https://cdn.example.com/high.m4s",
                backupUrl: []
            )],
            flac: flacDTO,
            dolby: [dolbyDTO]
        )
        XCTAssertEqual(streams.map(\.id), [30280, 30251, 30250])
        XCTAssertEqual(streams[1].backupURLs, ["https://cdn.example.com/hifi-backup.flac"])
        XCTAssertEqual(streams[2].codecs, "ec-3")
    }
}
