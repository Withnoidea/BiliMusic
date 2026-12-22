import Foundation

enum QueueAction: Equatable, Sendable {
    case replay(Track)
    case play(Track)
    case stop
}

enum QueueDecision: Equatable, Sendable {
    case replayCurrent
    case play(Int)
    case stop
}

struct QueueController: Sendable {
    private(set) var queue: [Track]
    private(set) var currentID: String?
    private(set) var mode: PlayMode
    private(set) var shuffleOrder: [String]

    init() {
        queue = []
        currentID = nil
        mode = .sequence
        shuffleOrder = []
    }

    init(queue: [Track], currentID: String?, mode: PlayMode, shuffleOrder: [String]) {
        let deduped = QueueController.dedupe(queue)
        self.queue = deduped
        self.mode = mode
        if let currentID, deduped.contains(where: { $0.id == currentID }) {
            self.currentID = currentID
        } else {
            self.currentID = deduped.first?.id
        }
        if mode == .shuffle {
            self.shuffleOrder = QueueController.reconcileShuffle(
                previousOrder: shuffleOrder,
                tracks: deduped,
                currentID: self.currentID
            )
        } else {
            self.shuffleOrder = deduped.map(\.id)
        }
    }

    var currentTrack: Track? {
        guard let currentID else { return nil }
        return queue.first { $0.id == currentID }
    }

    var currentIndex: Int? {
        guard let currentID else { return nil }
        return queue.firstIndex { $0.id == currentID }
    }

    /// Order used for next/previous traversal. Shuffle uses the persisted shuffle sequence.
    var orderedTracks: [Track] {
        if mode != .shuffle {
            return queue
        }
        let byID = Dictionary(queue.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = shuffleOrder.compactMap { byID[$0] }
        let present = Set(result.map(\.id))
        result.append(contentsOf: queue.filter { !present.contains($0.id) })
        return result.isEmpty ? queue : result
    }

    mutating func play(tracks: [Track], startAt: String? = nil) {
        let deduped = QueueController.dedupe(tracks)
        queue = deduped
        if let startAt, deduped.contains(where: { $0.id == startAt }) {
            currentID = startAt
        } else {
            currentID = deduped.first?.id
        }
        if mode == .shuffle {
            shuffleOrder = QueueController.shuffledFrom(deduped, currentID: currentID)
        } else {
            shuffleOrder = deduped.map(\.id)
        }
    }

    mutating func setMode(_ newMode: PlayMode) {
        guard newMode != mode else { return }
        if newMode == .shuffle {
            shuffleOrder = QueueController.shuffledFrom(queue, currentID: currentID)
        } else {
            shuffleOrder = queue.map(\.id)
        }
        mode = newMode
    }

    mutating func add(tracks newTracks: [Track]) {
        for track in QueueController.dedupe(newTracks) where !queue.contains(where: { $0.id == track.id }) {
            queue.append(track)
        }
        if mode == .shuffle {
            shuffleOrder = QueueController.reconcileShuffle(
                previousOrder: shuffleOrder,
                tracks: queue,
                currentID: currentID
            )
        } else {
            shuffleOrder = queue.map(\.id)
        }
    }

    mutating func insertNext(_ track: Track) {
        if track.id == currentID {
            return
        }
        queue.removeAll { $0.id == track.id }
        shuffleOrder.removeAll { $0 == track.id }
        if let currentID, let index = queue.firstIndex(where: { $0.id == currentID }) {
            queue.insert(track, at: min(index + 1, queue.count))
        } else {
            queue.insert(track, at: 0)
            currentID = track.id
        }
        if mode == .shuffle {
            if let currentID, let index = shuffleOrder.firstIndex(of: currentID) {
                shuffleOrder.insert(track.id, at: min(index + 1, shuffleOrder.count))
            } else {
                shuffleOrder.insert(track.id, at: 0)
            }
            shuffleOrder = QueueController.reconcileShuffle(
                previousOrder: shuffleOrder,
                tracks: queue,
                currentID: currentID
            )
        } else {
            shuffleOrder = queue.map(\.id)
        }
    }

    /// Removes a track and returns the current track after the mutation.
    @discardableResult
    mutating func remove(trackID: String) -> Track? {
        let orderBefore = orderedTracks
        let indexBefore = orderBefore.firstIndex { $0.id == trackID }
        let wasCurrent = trackID == currentID
        var nextID: String?
        if wasCurrent, let indexBefore {
            if indexBefore + 1 < orderBefore.count {
                nextID = orderBefore[indexBefore + 1].id
            } else if indexBefore > 0 {
                nextID = orderBefore[indexBefore - 1].id
            }
        }
        queue.removeAll { $0.id == trackID }
        shuffleOrder.removeAll { $0 == trackID }
        if wasCurrent {
            if let nextID, queue.contains(where: { $0.id == nextID }) {
                currentID = nextID
            } else {
                currentID = queue.first?.id
            }
        }
        if mode == .shuffle {
            shuffleOrder = QueueController.reconcileShuffle(
                previousOrder: shuffleOrder,
                tracks: queue,
                currentID: currentID
            )
        } else {
            shuffleOrder = queue.map(\.id)
        }
        return currentTrack
    }

    mutating func moveTracks(fromOffsets offsets: IndexSet, toOffset: Int) {
        var tracks = queue
        let sorted = offsets.sorted()
        let moving = sorted.compactMap { $0 < tracks.count ? tracks[$0] : nil }
        guard !moving.isEmpty else { return }
        for offset in sorted.reversed() where offset < tracks.count {
            tracks.remove(at: offset)
        }
        let removedBefore = sorted.filter { $0 < toOffset }.count
        let insertionIndex = max(0, min(tracks.count, toOffset - removedBefore))
        tracks.insert(contentsOf: moving, at: insertionIndex)
        queue = tracks
        if mode != .shuffle {
            shuffleOrder = queue.map(\.id)
        }
    }

    mutating func clear() {
        queue = []
        currentID = nil
        shuffleOrder = []
    }

    /// Natural end of the current track. Mirrors desktop `trackEndAction`.
    mutating func advance(autoPlay: Bool) -> QueueAction {
        let order = orderedTracks
        guard let currentID, let index = order.firstIndex(where: { $0.id == currentID }) else {
            return .stop
        }
        switch QueueController.advanceDecision(mode: mode, autoPlay: autoPlay, count: order.count, index: index) {
        case .replayCurrent:
            return .replay(order[index])
        case .stop:
            return .stop
        case .play(let nextIndex):
            let target = order[nextIndex]
            self.currentID = target.id
            return .play(target)
        }
    }

    /// User pressed Next. Single-loop still moves to the next track manually; sequence stops at the end.
    mutating func nextTrack() -> Track? {
        let order = orderedTracks
        guard let currentID, let index = order.firstIndex(where: { $0.id == currentID }) else {
            return nil
        }
        let target: Track
        if index + 1 < order.count {
            target = order[index + 1]
        } else if mode != .sequence {
            target = order[0]
        } else {
            return nil
        }
        self.currentID = target.id
        return target
    }

    /// User pressed Previous. At the start, loop/shuffle wrap around; sequence returns nil.
    mutating func previousTrack() -> Track? {
        let order = orderedTracks
        guard let currentID, let index = order.firstIndex(where: { $0.id == currentID }) else {
            return nil
        }
        let target: Track
        if index > 0 {
            target = order[index - 1]
        } else if mode == .loop || mode == .shuffle || mode == .one {
            target = order[order.count - 1]
        } else {
            return nil
        }
        self.currentID = target.id
        return target
    }

    static func advanceDecision(mode: PlayMode, autoPlay: Bool, count: Int, index: Int) -> QueueDecision {
        if mode == .one {
            return .replayCurrent
        }
        if !autoPlay || count == 0 || index < 0 || index >= count {
            return .stop
        }
        let next = index + 1
        if next < count {
            return .play(next)
        }
        if mode == .loop || mode == .shuffle {
            return .play(0)
        }
        return .stop
    }

    static func shuffledFrom(_ tracks: [Track], currentID: String?) -> [String] {
        var rng = SystemRandomNumberGenerator()
        return shuffledFrom(tracks, currentID: currentID, using: &rng)
    }

    static func shuffledFrom<G: RandomNumberGenerator>(_ tracks: [Track], currentID: String?, using rng: inout G) -> [String] {
        let ids = tracks.map(\.id)
        var rest = ids.filter { $0 != currentID }
        rest.shuffle(using: &rng)
        if let currentID, ids.contains(currentID) {
            return [currentID] + rest
        }
        return rest
    }

    static func reconcileShuffle(previousOrder: [String], tracks: [Track], currentID: String?) -> [String] {
        var rng = SystemRandomNumberGenerator()
        return reconcileShuffle(previousOrder: previousOrder, tracks: tracks, currentID: currentID, using: &rng)
    }

    static func reconcileShuffle<G: RandomNumberGenerator>(
        previousOrder: [String],
        tracks: [Track],
        currentID: String?,
        using rng: inout G
    ) -> [String] {
        if previousOrder.isEmpty {
            return shuffledFrom(tracks, currentID: currentID, using: &rng)
        }
        let validIDs = Set(tracks.map(\.id))
        var kept: [String] = []
        var seen = Set<String>()
        for id in previousOrder where validIDs.contains(id) && seen.insert(id).inserted {
            kept.append(id)
        }
        var fresh = tracks.map(\.id).filter { !seen.contains($0) }
        fresh.shuffle(using: &rng)
        return kept + fresh
    }

    private static func dedupe(_ tracks: [Track]) -> [Track] {
        var seen = Set<String>()
        return tracks.filter { seen.insert($0.id).inserted }
    }
}
