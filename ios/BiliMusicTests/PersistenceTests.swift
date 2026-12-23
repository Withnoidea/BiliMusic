import XCTest
@testable import BiliMusic

final class LibraryStateTests: XCTestCase {
    private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    func testRecentTracksDedupeMoveToFrontAndCapAtFifty() {
        var state = LibraryState()
        for index in 0..<55 {
            state.addRecent(TestData.track("t\(index)"))
        }
        XCTAssertEqual(state.recentTracks.count, 50)
        XCTAssertEqual(state.recentTracks.first?.id, "t54")
        XCTAssertEqual(state.recentTracks.last?.id, "t5")

        state.addRecent(TestData.track("t10", title: "更新后的标题"))
        XCTAssertEqual(state.recentTracks.count, 50)
        XCTAssertEqual(state.recentTracks.first?.id, "t10")
        XCTAssertEqual(state.recentTracks.first?.title, "更新后的标题")
        XCTAssertEqual(state.recentTracks.filter { $0.id == "t10" }.count, 1)
    }

    func testToggleFavoriteSetsLikedAtAndRecordsTombstone() {
        var state = LibraryState()
        let track = TestData.track("f1")
        XCTAssertTrue(state.toggleFavorite(track, now: fixedDate))
        XCTAssertTrue(state.isFavorite("f1"))
        XCTAssertEqual(state.favoriteTracks.first?.likedAt, fixedDate)
        XCTAssertTrue(state.deletedFavoriteIDs.isEmpty)

        XCTAssertFalse(state.toggleFavorite(track, now: fixedDate.addingTimeInterval(60)))
        XCTAssertFalse(state.isFavorite("f1"))
        XCTAssertEqual(state.deletedFavoriteIDs.map(\.id), ["f1"])

        XCTAssertTrue(state.toggleFavorite(track, now: fixedDate.addingTimeInterval(120)))
        XCTAssertTrue(state.deletedFavoriteIDs.isEmpty)
    }

    func testPlaylistCreateUpdateDeleteWithTombstone() {
        var state = LibraryState()
        let playlist = state.createPlaylist(name: "  我的歌单  ", detail: "  一些描述  ", now: fixedDate)
        XCTAssertEqual(playlist.name, "我的歌单")
        XCTAssertEqual(playlist.detail, "一些描述")
        XCTAssertEqual(state.playlists.count, 1)

        let blank = state.createPlaylist(name: "   ", detail: "  ", now: fixedDate)
        XCTAssertEqual(blank.name, "新建歌单")
        XCTAssertNil(blank.detail)

        state.updatePlaylist(id: playlist.id, name: "新名字", detail: "  ", now: fixedDate.addingTimeInterval(10))
        let updated = state.playlists.first { $0.id == playlist.id }
        XCTAssertEqual(updated?.name, "新名字")
        XCTAssertNil(updated?.detail)

        state.updatePlaylist(id: playlist.id, name: "   ", detail: "保留名字", now: fixedDate.addingTimeInterval(20))
        let kept = state.playlists.first { $0.id == playlist.id }
        XCTAssertEqual(kept?.name, "新名字")
        XCTAssertEqual(kept?.detail, "保留名字")

        state.deletePlaylist(id: playlist.id, now: fixedDate.addingTimeInterval(30))
        XCTAssertFalse(state.playlists.contains { $0.id == playlist.id })
        XCTAssertEqual(state.deletedPlaylistIDs.map(\.id), [playlist.id.uuidString])
    }

    func testPlaylistTrackAddDedupeRemoveAndReorder() {
        var state = LibraryState()
        let playlist = state.createPlaylist(name: "列表", now: fixedDate)
        let a = TestData.track("a")
        let b = TestData.track("b")
        let c = TestData.track("c")

        XCTAssertTrue(state.addTrack(a, toPlaylist: playlist.id, now: fixedDate))
        XCTAssertFalse(state.addTrack(a, toPlaylist: playlist.id, now: fixedDate))
        XCTAssertTrue(state.addTrack(b, toPlaylist: playlist.id, now: fixedDate))
        XCTAssertTrue(state.addTrack(c, toPlaylist: playlist.id, now: fixedDate))
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["a", "b", "c"])

        state.reorderPlaylist(
            id: playlist.id,
            fromOffsets: IndexSet(integer: 0),
            toOffset: 3,
            now: fixedDate.addingTimeInterval(5)
        )
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["b", "c", "a"])

        state.removeTrack(trackID: "c", fromPlaylist: playlist.id, now: fixedDate.addingTimeInterval(10))
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["b", "a"])

        XCTAssertFalse(state.addTrack(a, toPlaylist: UUID(), now: fixedDate))
        state.removeTrack(trackID: "missing", fromPlaylist: playlist.id, now: fixedDate)
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["b", "a"])
    }

    func testDecodingMissingFieldsUsesDefaults() throws {
        let decoder = JSONDecoder()
        let empty = Data("{}".utf8)

        let library = try decoder.decode(LibraryState.self, from: empty)
        XCTAssertEqual(library.schemaVersion, 1)
        XCTAssertTrue(library.recentTracks.isEmpty)
        XCTAssertTrue(library.favoriteTracks.isEmpty)
        XCTAssertTrue(library.playlists.isEmpty)

        let settings = try decoder.decode(AppSettings.self, from: empty)
        XCTAssertEqual(settings.playQuality, .high)
        XCTAssertEqual(settings.downloadQuality, .high)
        XCTAssertEqual(settings.theme, .system)
        XCTAssertTrue(settings.autoPlay)
        XCTAssertTrue(settings.showLyrics)
        XCTAssertEqual(settings.lyricFontSize, 22, accuracy: 0.001)
        XCTAssertEqual(settings.lyricAlignment, .center)

        let playerState = try decoder.decode(PersistedPlayerState.self, from: empty)
        XCTAssertTrue(playerState.queue.isEmpty)
        XCTAssertNil(playerState.currentID)
        XCTAssertEqual(playerState.progress, 0, accuracy: 0.001)
        XCTAssertEqual(playerState.mode, .sequence)
        XCTAssertFalse(playerState.wasPlaying)

        let lyrics = try decoder.decode(LyricPreferences.self, from: empty)
        XCTAssertTrue(lyrics.offsets.isEmpty)
        XCTAssertTrue(lyrics.manual.isEmpty)
    }

    func testPlayModeCycleOrder() {
        XCTAssertEqual(PlayMode.sequence.next, .loop)
        XCTAssertEqual(PlayMode.loop.next, .one)
        XCTAssertEqual(PlayMode.one.next, .shuffle)
        XCTAssertEqual(PlayMode.shuffle.next, .sequence)
    }

    func testCreatePlaylistStoresTrimmedCoverURL() {
        var state = LibraryState()
        let withCover = state.createPlaylist(
            name: "导入的歌单",
            detail: "从网易云音乐导入",
            coverURL: "  https://p1.music.126.net/cover.jpg  ",
            now: fixedDate
        )
        XCTAssertEqual(withCover.coverURL, "https://p1.music.126.net/cover.jpg")
        XCTAssertEqual(withCover.detail, "从网易云音乐导入")
        XCTAssertEqual(state.playlists.first?.id, withCover.id)

        let blankCover = state.createPlaylist(name: "无封面", detail: "", coverURL: "   ", now: fixedDate)
        XCTAssertNil(blankCover.coverURL)
        XCTAssertNil(blankCover.detail)
    }

    func testImportTracksSkipsExistingAndDuplicatesInBatch() {
        var state = LibraryState()
        let playlist = state.createPlaylist(name: "列表", now: fixedDate)
        XCTAssertTrue(state.addTrack(TestData.track("a"), toPlaylist: playlist.id, now: fixedDate))

        let added = state.importTracks(
            [
                TestData.track("a"),
                TestData.track("b"),
                TestData.track("b"),
                TestData.track("c")
            ],
            toPlaylist: playlist.id,
            now: fixedDate.addingTimeInterval(30)
        )
        XCTAssertEqual(added, 2)
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(state.playlists.first?.updatedAt, fixedDate.addingTimeInterval(30))

        let again = state.importTracks([TestData.track("a"), TestData.track("b")], toPlaylist: playlist.id, now: fixedDate.addingTimeInterval(60))
        XCTAssertEqual(again, 0)
        XCTAssertEqual(state.playlists.first?.updatedAt, fixedDate.addingTimeInterval(30))

        XCTAssertEqual(state.importTracks([TestData.track("x")], toPlaylist: UUID(), now: fixedDate), 0)
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["a", "b", "c"])
    }

    func testReplaceTrackPreservesPositionAndHandlesDuplicates() {
        var state = LibraryState()
        let playlist = state.createPlaylist(name: "列表", now: fixedDate)
        let a = TestData.track("a")
        let b = TestData.track("b")
        let c = TestData.track("c")
        XCTAssertTrue(state.addTrack(a, toPlaylist: playlist.id, now: fixedDate))
        XCTAssertTrue(state.addTrack(b, toPlaylist: playlist.id, now: fixedDate))
        XCTAssertTrue(state.addTrack(c, toPlaylist: playlist.id, now: fixedDate))

        let replacement = TestData.track("b", title: "替换后的 b")
        XCTAssertTrue(
            state.replaceTrack(
                inPlaylist: playlist.id,
                oldID: "b",
                with: replacement,
                now: fixedDate.addingTimeInterval(10)
            )
        )
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(state.playlists.first?.tracks[1].title, "替换后的 b")
        XCTAssertEqual(state.playlists.first?.updatedAt, fixedDate.addingTimeInterval(10))

        let moved = TestData.track("c", title: "新的 c")
        XCTAssertTrue(state.replaceTrack(inPlaylist: playlist.id, oldID: "a", with: moved, now: fixedDate.addingTimeInterval(20)))
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["b", "c"])
        XCTAssertEqual(state.playlists.first?.tracks[0].title, "替换后的 b")
        XCTAssertEqual(state.playlists.first?.tracks[1].title, "测试歌曲")
        XCTAssertEqual(state.playlists.first?.updatedAt, fixedDate.addingTimeInterval(20))

        let duplicateOfExisting = TestData.track("b", title: "不应重复")
        XCTAssertTrue(state.replaceTrack(inPlaylist: playlist.id, oldID: "c", with: duplicateOfExisting, now: fixedDate.addingTimeInterval(30)))
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["b"])
        XCTAssertEqual(state.playlists.first?.tracks[0].title, "替换后的 b")

        XCTAssertFalse(state.replaceTrack(inPlaylist: playlist.id, oldID: "missing", with: a, now: fixedDate))
        XCTAssertFalse(state.replaceTrack(inPlaylist: UUID(), oldID: "b", with: a, now: fixedDate))
        XCTAssertEqual(state.playlists.first?.tracks.map(\.id), ["b"])
    }

    func testTrackDecodesLegacyJSONWithoutNewFields() throws {
        let legacy = Data("""
        {
          "id": "BV1xx411c7mD",
          "title": "晴天",
          "artist": "周杰伦",
          "duration": 269,
          "isLocal": false
        }
        """.utf8)
        let track = try JSONDecoder().decode(Track.self, from: legacy)
        XCTAssertEqual(track.id, "BV1xx411c7mD")
        XCTAssertEqual(track.title, "晴天")
        XCTAssertEqual(track.artist, "周杰伦")
        XCTAssertEqual(track.duration, 269, accuracy: 0.001)
        XCTAssertNil(track.album)
        XCTAssertNil(track.coverURL)
        XCTAssertNil(track.bvid)
        XCTAssertNil(track.aid)
        XCTAssertNil(track.cid)
        XCTAssertFalse(track.isLocal)
        XCTAssertNil(track.localFilename)
        XCTAssertNil(track.audioFormat)
        XCTAssertNil(track.audioQualityLabel)
        XCTAssertNil(track.likedAt)
        XCTAssertNil(track.playCount)
        XCTAssertNil(track.source)
        XCTAssertNil(track.uploaderName)
        XCTAssertNil(track.videoTitle)
    }

    func testTrackNewFieldsRoundTrip() throws {
        let track = Track(
            id: "BV1xx411c7mD",
            title: "周杰伦《晴天》官方MV",
            artist: "杰威尔音乐",
            album: nil,
            coverURL: "https://i0.hdslb.com/cover.jpg",
            duration: 269,
            bvid: "BV1xx411c7mD",
            aid: "12345",
            cid: "67890",
            playCount: 1_234_000,
            source: "recommend",
            uploaderName: "杰威尔音乐",
            videoTitle: "周杰伦《晴天》官方MV"
        )
        let data = try JSONEncoder().encode(track)
        let decoded = try JSONDecoder().decode(Track.self, from: data)
        XCTAssertEqual(decoded, track)
        XCTAssertEqual(decoded.source, "recommend")
        XCTAssertEqual(decoded.uploaderName, "杰威尔音乐")
        XCTAssertEqual(decoded.videoTitle, "周杰伦《晴天》官方MV")
    }
}

final class VersionedJSONFileTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BiliMusicTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    func testLoadReturnsDefaultWhenFileMissing() {
        let file = VersionedJSONFile(url: directory.appendingPathComponent("missing.json")) { AppSettings() }
        XCTAssertEqual(file.load().playQuality, .high)
    }

    func testSaveThenLoadRoundTrip() {
        let url = directory.appendingPathComponent("library.v1.json")
        let file = VersionedJSONFile(url: url) { LibraryState() }
        var state = LibraryState()
        let playlist = state.createPlaylist(name: "通勤", detail: "路上听", now: Date(timeIntervalSince1970: 1_700_000_000))
        _ = state.addTrack(TestData.track("a1"), toPlaylist: playlist.id, now: Date(timeIntervalSince1970: 1_700_000_000))
        state.toggleFavorite(TestData.track("f1"), now: Date(timeIntervalSince1970: 1_700_000_000))
        state.addRecent(TestData.track("r1"))

        XCTAssertTrue(file.save(state))
        let loaded = file.load()
        XCTAssertEqual(loaded.playlists.count, 1)
        XCTAssertEqual(loaded.playlists.first?.name, "通勤")
        XCTAssertEqual(loaded.playlists.first?.tracks.map(\.id), ["a1"])
        XCTAssertEqual(loaded.favoriteTracks.map(\.id), ["f1"])
        XCTAssertEqual(loaded.favoriteTracks.first?.likedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(loaded.recentTracks.map(\.id), ["r1"])

        let leftovers = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(leftovers?.filter { $0.hasSuffix(".tmp") }.count, 0)
        XCTAssertTrue(leftovers?.contains("library.v1.json") ?? false)
    }

    func testCorruptFileIsBackedUpAndReturnsDefault() throws {
        let url = directory.appendingPathComponent("settings.v1.json")
        try Data("not-json{{{".utf8).write(to: url)
        let file = VersionedJSONFile(url: url) { AppSettings() }

        let loaded = file.load()
        XCTAssertEqual(loaded.theme, .system)
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("settings.v1.json.corrupt-") })
        XCTAssertTrue(names.contains("settings.v1.json"))
    }

    func testSaveCreatesParentDirectories() {
        let url = directory.appendingPathComponent("nested/deeper/state.json")
        let file = VersionedJSONFile(url: url) { [Int]() }
        XCTAssertTrue(file.save([1, 2, 3]))
        XCTAssertEqual(file.load(), [1, 2, 3])
    }
}

@MainActor
final class JSONStateStoreTests: XCTestCase {
    func testSaveAndLoadThroughStore() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BiliMusicStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = JSONStateStore<AppSettings>(fileName: "settings.v1.json", directory: directory) { AppSettings() }
        var settings = store.load()
        XCTAssertEqual(settings.playQuality, .high)

        settings.playQuality = .lossless
        settings.theme = .dark
        settings.lyricFontSize = 28
        XCTAssertTrue(store.save(settings))

        let reloadedStore = JSONStateStore<AppSettings>(fileName: "settings.v1.json", directory: directory) { AppSettings() }
        let reloaded = reloadedStore.load()
        XCTAssertEqual(reloaded.playQuality, .lossless)
        XCTAssertEqual(reloaded.theme, .dark)
        XCTAssertEqual(reloaded.lyricFontSize, 28, accuracy: 0.001)
    }
}
