import Foundation

enum PlaybackRetryAction: Equatable, Sendable {
    case reResolve
    case nextCandidate(Int)
    case giveUp
}

/// Orders playback recovery steps after a stream fails: re-resolve once, then try
/// alternative qualities, and finally give up. Backup URLs are handled by PlayerService.
struct PlaybackRetryPolicy: Equatable, Sendable {
    var candidateCount: Int
    var candidateIndex: Int
    var didReResolve: Bool

    init(candidateCount: Int, candidateIndex: Int = 0, didReResolve: Bool = false) {
        self.candidateCount = max(1, candidateCount)
        self.candidateIndex = candidateIndex
        self.didReResolve = didReResolve
    }

    mutating func nextAction(canReResolve: Bool) -> PlaybackRetryAction {
        if !didReResolve && canReResolve {
            didReResolve = true
            return .reResolve
        }
        if candidateIndex + 1 < candidateCount {
            candidateIndex += 1
            return .nextCandidate(candidateIndex)
        }
        return .giveUp
    }

    mutating func replaceCandidates(count: Int) {
        candidateCount = max(1, count)
        candidateIndex = 0
    }
}
