import XCTest
@testable import BiliMusic

final class QueueControllerTests: XCTestCase {
    private let a = TestData.track("a")
    private let b = TestData.track("b")
    private let c = TestData.track("c")
    private let d = TestData.track("d")

    func testPlayDedupesAndSelectsStartTrack() {
        var controller = QueueController()
        controller.play(tracks: [a, b, a, c], startAt: "b")
        XCTAssertEqual(controller.queue.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(controller.currentTrack?.id, "b")
        XCTAssertEqual(controller.currentIndex, 1)
        XCTAssertEqual(controller.shuffleOrder, ["a", "b", "c"])
    }

    func testPlayWithoutValidStartFallsBackToFirst() {
        var controller = QueueController()
        controller.play(tracks: [a, b], startAt: "missing")
        XCTAssertEqual(controller.currentTrack?.id, "a")
    }

    func testAdvanceDecisionMatrix() {
        XCTAssertEqual(QueueController.advanceDecision(mode: .sequence, autoPlay: true, count: 3, index: 0), .play(1))
        XCTAssertEqual(QueueController.advanceDecision(mode: .sequence, autoPlay: true, count: 3, index: 2), .stop)
        XCTAssertEqual(QueueController.advanceDecision(mode: .loop, autoPlay: true, count: 3, index: 2), .play(0))
        XCTAssertEqual(QueueController.advanceDecision(mode: .shuffle, autoPlay: true, count: 3, index: 2), .play(0))
        XCTAssertEqual(QueueController.advanceDecision(mode: .one, autoPlay: true, count: 3, index: 1), .replayCurrent)
        XCTAssertEqual(QueueController.advanceDecision(mode: .one, autoPlay: false, count: 3, index: 1), .replayCurrent)
        XCTAssertEqual(QueueController.advanceDecision(mode: .loop, autoPlay: false, count: 3, index: 1), .stop)
        XCTAssertEqual(QueueController.advanceDecision(mode: .sequence, autoPlay: true, count: 0, index: 0), .stop)
        XCTAssertEqual(QueueController.advanceDecision(mode: .sequence, autoPlay: true, count: 3, index: 3), .stop)
    }

    func testAdvanceSequenceStopsAtEnd() {
        var controller = QueueController()
        controller.play(tracks: [a, b], startAt: "b")
        XCTAssertEqual(controller.advance(autoPlay: true), .stop)
        XCTAssertEqual(controller.currentTrack?.id, "b")
    }

    func testAdvanceLoopWrapsAndUpdatesCurrent() {
        var controller = QueueController()
        controller.play(tracks: [a, b], startAt: "a")
        controller.setMode(.loop)
        XCTAssertEqual(controller.advance(autoPlay: true), .play(b))
        XCTAssertEqual(controller.currentTrack?.id, "b")
        XCTAssertEqual(controller.advance(autoPlay: true), .play(a))
        XCTAssertEqual(controller.currentTrack?.id, "a")
    }

    func testAdvanceOneReplaysCurrent() {
        var controller = QueueController()
        controller.play(tracks: [a, b], startAt: "a")
        controller.setMode(.one)
        XCTAssertEqual(controller.advance(autoPlay: true), .replay(a))
        XCTAssertEqual(controller.currentTrack?.id, "a")
    }

    func testAdvanceAutoPlayOffStopsForNonOneModes() {
        var controller = QueueController()
        controller.play(tracks: [a, b], startAt: "a")
        controller.setMode(.loop)
        XCTAssertEqual(controller.advance(autoPlay: false), .stop)
    }

    func testManualNextMovesInOneModeAndWrapsInLoop() {
        var controller = QueueController()
        controller.play(tracks: [a, b, c], startAt: "a")
        controller.setMode(.one)
        XCTAssertEqual(controller.nextTrack()?.id, "b")
        XCTAssertEqual(controller.nextTrack()?.id, "c")
        XCTAssertEqual(controller.nextTrack()?.id, "a")

        controller.setMode(.sequence)
        controller.play(tracks: [a, b], startAt: "b")
        XCTAssertNil(controller.nextTrack())
        XCTAssertEqual(controller.currentTrack?.id, "b")
    }

    func testPreviousBehavior() {
        var controller = QueueController()
        controller.play(tracks: [a, b, c], startAt: "a")
        XCTAssertNil(controller.previousTrack())
        controller.setMode(.loop)
        XCTAssertEqual(controller.previousTrack()?.id, "c")
        XCTAssertEqual(controller.previousTrack()?.id, "b")
    }

    func testPlayNextInsertsAfterCurrentAndDedupes() {
        var controller = QueueController()
        controller.play(tracks: [a, b, c], startAt: "a")
        controller.insertNext(d)
        XCTAssertEqual(controller.queue.map(\.id), ["a", "d", "b", "c"])
        controller.insertNext(d)
        XCTAssertEqual(controller.queue.map(\.id), ["a", "d", "b", "c"])
        controller.insertNext(a)
        XCTAssertEqual(controller.queue.map(\.id), ["a", "d", "b", "c"])
        XCTAssertEqual(controller.currentTrack?.id, "a")
    }

    func testPlayNextOnEmptyQueueStartsPlayingIt() {
        var controller = QueueController()
        controller.insertNext(a)
        XCTAssertEqual(controller.queue.map(\.id), ["a"])
        XCTAssertEqual(controller.currentTrack?.id, "a")
    }

    func testAddTracksAppendsWithoutDuplicates() {
        var controller = QueueController()
        controller.play(tracks: [a], startAt: "a")
        controller.add(tracks: [b, a, c])
        XCTAssertEqual(controller.queue.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(controller.currentTrack?.id, "a")
    }

    func testRemoveCurrentSelectsNextInOrder() {
        var controller = QueueController()
        controller.play(tracks: [a, b, c], startAt: "b")
        let next = controller.remove(trackID: "b")
        XCTAssertEqual(next?.id, "c")
        XCTAssertEqual(controller.queue.map(\.id), ["a", "c"])
        XCTAssertEqual(controller.currentTrack?.id, "c")
    }

    func testRemoveCurrentAtEndSelectsPrevious() {
        var controller = QueueController()
        controller.play(tracks: [a, b, c], startAt: "c")
        let next = controller.remove(trackID: "c")
        XCTAssertEqual(next?.id, "b")
        XCTAssertEqual(controller.currentTrack?.id, "b")
    }

    func testRemoveLastTrackClearsCurrent() {
        var controller = QueueController()
        controller.play(tracks: [a], startAt: "a")
        let next = controller.remove(trackID: "a")
        XCTAssertNil(next)
        XCTAssertTrue(controller.queue.isEmpty)
        XCTAssertNil(controller.currentID)
    }

    func testRemoveNonCurrentKeepsCurrent() {
        var controller = QueueController()
        controller.play(tracks: [a, b, c], startAt: "a")
        _ = controller.remove(trackID: "b")
        XCTAssertEqual(controller.currentTrack?.id, "a")
        XCTAssertEqual(controller.queue.map(\.id), ["a", "c"])
    }

    func testMoveTracks() {
        var controller = QueueController()
        controller.play(tracks: [a, b, c], startAt: "a")
        controller.moveTracks(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(controller.queue.map(\.id), ["b", "c", "a"])
        controller.moveTracks(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(controller.queue.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(controller.currentTrack?.id, "a")
    }

    func testSetModeShuffleKeepsCurrentFirstAndAllTracks() {
        var controller = QueueController()
        controller.play(tracks: [a, b, c, d], startAt: "c")
        controller.setMode(.shuffle)
        XCTAssertEqual(controller.shuffleOrder.first, "c")
        XCTAssertEqual(Set(controller.shuffleOrder), ["a", "b", "c", "d"])
        XCTAssertEqual(controller.shuffleOrder.count, 4)
        XCTAssertEqual(controller.currentTrack?.id, "c")
    }

    func testShuffledFromUsesSeededRNG() {
        var rng = SeededGenerator(seed: 42)
        let order = QueueController.shuffledFrom([a, b, c, d], currentID: "b", using: &rng)
        XCTAssertEqual(order.first, "b")
        XCTAssertEqual(order.count, 4)
        XCTAssertEqual(Set(order), ["a", "b", "c", "d"])
    }

    func testReconcileShufflePreservesPreviousOrderAndAppendsNew() {
        var rng = SeededGenerator(seed: 7)
        let result = QueueController.reconcileShuffle(
            previousOrder: ["z", "c", "a", "b"],
            tracks: [a, b, c, d],
            currentID: "a",
            using: &rng
        )
        XCTAssertEqual(Array(result.prefix(3)), ["c", "a", "b"])
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(Set(result), ["a", "b", "c", "d"])
    }

    func testClearResetsEverything() {
        var controller = QueueController()
        controller.play(tracks: [a, b], startAt: "a")
        controller.clear()
        XCTAssertTrue(controller.queue.isEmpty)
        XCTAssertNil(controller.currentID)
        XCTAssertTrue(controller.shuffleOrder.isEmpty)
    }

    func testInitRestoresCurrentAndShuffleOrder() {
        let controller = QueueController(
            queue: [a, b, c],
            currentID: "b",
            mode: .shuffle,
            shuffleOrder: ["c", "b", "a"]
        )
        XCTAssertEqual(controller.currentTrack?.id, "b")
        XCTAssertEqual(controller.orderedTracks.map(\.id), ["c", "b", "a"])

        let fallback = QueueController(queue: [a, b], currentID: "missing", mode: .sequence, shuffleOrder: [])
        XCTAssertEqual(fallback.currentTrack?.id, "a")
        XCTAssertEqual(fallback.shuffleOrder, ["a", "b"])
    }

    func testNextInShuffleFollowsShuffleOrder() {
        var controller = QueueController()
        controller.play(tracks: [a, b, c], startAt: "a")
        controller.setMode(.shuffle)
        let order = controller.orderedTracks.map(\.id)
        XCTAssertEqual(order.first, "a")
        let next = controller.nextTrack()
        XCTAssertEqual(next?.id, order[1])
    }
}
