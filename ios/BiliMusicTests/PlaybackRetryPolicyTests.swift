import XCTest
@testable import BiliMusic

final class PlaybackRetryPolicyTests: XCTestCase {
    func testReResolveOnceThenNextCandidatesThenGiveUp() {
        var policy = PlaybackRetryPolicy(candidateCount: 3)
        XCTAssertEqual(policy.nextAction(canReResolve: true), .reResolve)
        XCTAssertEqual(policy.nextAction(canReResolve: true), .nextCandidate(1))
        XCTAssertEqual(policy.nextAction(canReResolve: true), .nextCandidate(2))
        XCTAssertEqual(policy.nextAction(canReResolve: true), .giveUp)
        XCTAssertEqual(policy.nextAction(canReResolve: true), .giveUp)
    }

    func testSkipsReResolveForLocalFiles() {
        var policy = PlaybackRetryPolicy(candidateCount: 2)
        XCTAssertEqual(policy.nextAction(canReResolve: false), .nextCandidate(1))
        XCTAssertEqual(policy.nextAction(canReResolve: false), .giveUp)
    }

    func testSingleCandidateWithoutReResolveGivesUp() {
        var policy = PlaybackRetryPolicy(candidateCount: 1)
        XCTAssertEqual(policy.nextAction(canReResolve: false), .giveUp)

        var clamped = PlaybackRetryPolicy(candidateCount: 0)
        XCTAssertEqual(clamped.nextAction(canReResolve: false), .giveUp)
    }

    func testReplaceCandidatesResetsIndexButKeepsReResolveState() {
        var policy = PlaybackRetryPolicy(candidateCount: 1)
        XCTAssertEqual(policy.nextAction(canReResolve: true), .reResolve)
        policy.replaceCandidates(count: 2)
        XCTAssertEqual(policy.nextAction(canReResolve: true), .nextCandidate(1))
        XCTAssertEqual(policy.nextAction(canReResolve: true), .giveUp)
    }

    func testBackupURLsAreOrderedAheadOfPolicyByCaller() {
        // Policy starts with the primary candidate index; backups are consumed by the caller first.
        var policy = PlaybackRetryPolicy(candidateCount: 2, candidateIndex: 0, didReResolve: false)
        XCTAssertEqual(policy.candidateIndex, 0)
        XCTAssertFalse(policy.didReResolve)
        XCTAssertEqual(policy.nextAction(canReResolve: false), .nextCandidate(1))
    }
}
