import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class PlayerService {
    private(set) var queue: [Track] = []
    private(set) var currentTrack: Track?
    private(set) var currentIndex: Int?
    private(set) var mode: PlayMode = .sequence
    private(set) var bookmarks: [AudioBookmark] = []

    var isPlaying = false
    var isLoading = false
    var currentTime: Double = 0
    var duration: Double = 0
    var errorMessage: String?
    var audioQualityLabel: String?
    var isLosslessFallback = false

    @ObservationIgnored private let client: BiliClient
    @ObservationIgnored private let downloads: DownloadService
    @ObservationIgnored private let engine: PlaybackEngine
    @ObservationIgnored private var controller = QueueController()
    @ObservationIgnored private let bridge = RemoteCommandBridge()
    @ObservationIgnored private var resolveTask: Task<Void, Never>?
    @ObservationIgnored private var currentResolved: ResolvedAudio?
    @ObservationIgnored private var backupURLs: [URL] = []
    @ObservationIgnored private var triedBackup = false
    @ObservationIgnored private var wantsToPlay = false
    @ObservationIgnored private var currentArtwork: UIImage?
    @ObservationIgnored private var lastPersistAt = Date.distantPast
    @ObservationIgnored private var lastNowPlayingAt = Date.distantPast

    @ObservationIgnored var qualityProvider: () -> AudioQuality = { .high }
    @ObservationIgnored var autoPlayProvider: () -> Bool = { true }
    @ObservationIgnored var onTrackStarted: (Track) -> Void = { _ in }
    @ObservationIgnored var onTrackChanged: (Track?) -> Void = { _ in }
    @ObservationIgnored var onStateChanged: () -> Void = {}

    init(client: BiliClient, downloads: DownloadService, engine: PlaybackEngine? = nil) {
        self.client = client
        self.downloads = downloads
        self.engine = engine ?? AVPlayerEngine()
        configureEngine()
        configureBridge()
    }

    // MARK: - Queue control

    func play(track: Track, in tracks: [Track]? = nil) {
        var list = tracks ?? []
        if list.isEmpty {
            list = [track]
        }
        if !list.contains(where: { $0.id == track.id }) {
            list.insert(track, at: 0)
        }
        controller.play(tracks: list, startAt: track.id)
        syncFromController()
        startCurrent(autoPlay: true, startAt: nil, recordStart: true)
    }

    func playAll(_ tracks: [Track]) {
        guard let first = tracks.first else { return }
        controller.play(tracks: tracks, startAt: first.id)
        syncFromController()
        startCurrent(autoPlay: true, startAt: nil, recordStart: true)
    }

    func playNext(_ track: Track) {
        let hadCurrent = controller.currentTrack != nil
        controller.insertNext(track)
        syncFromController()
        if !hadCurrent {
            startCurrent(autoPlay: true, startAt: nil, recordStart: true)
        } else {
            persistState()
        }
    }

    func addToQueue(_ track: Track) {
        let hadCurrent = controller.currentTrack != nil
        controller.add(tracks: [track])
        syncFromController()
        if !hadCurrent, controller.currentTrack != nil {
            startCurrent(autoPlay: true, startAt: nil, recordStart: true)
        } else {
            persistState()
        }
    }

    func cycleMode() {
        setMode(mode.next)
    }

    func setMode(_ newMode: PlayMode) {
        controller.setMode(newMode)
        syncFromController()
        persistState()
    }

    func next() {
        let oldID = controller.currentID
        guard let target = controller.nextTrack() else {
            if controller.currentTrack != nil {
                seek(to: 0)
            }
            return
        }
        syncFromController()
        if target.id == oldID {
            seek(to: 0)
            return
        }
        startCurrent(autoPlay: true, startAt: nil, recordStart: true)
    }

    func previous() {
        if currentTime > 4 {
            seek(to: 0)
            return
        }
        let oldID = controller.currentID
        guard let target = controller.previousTrack() else {
            seek(to: 0)
            return
        }
        syncFromController()
        if target.id == oldID {
            seek(to: 0)
            return
        }
        startCurrent(autoPlay: true, startAt: nil, recordStart: true)
    }

    func removeFromQueue(trackID: String) {
        let wasCurrent = trackID == controller.currentID
        let wasPlaying = wantsToPlay
        controller.remove(trackID: trackID)
        syncFromController()
        if wasCurrent {
            if controller.currentTrack != nil {
                startCurrent(autoPlay: wasPlaying, startAt: nil, recordStart: wasPlaying)
            } else {
                stopAndClear()
            }
        } else {
            persistState()
        }
    }

    func moveQueue(fromOffsets offsets: IndexSet, toOffset: Int) {
        controller.moveTracks(fromOffsets: offsets, toOffset: toOffset)
        syncFromController()
        persistState()
    }

    func clearQueue() {
        stopAndClear()
    }

    private func stopAndClear() {
        resolveTask?.cancel()
        controller.clear()
        syncFromController()
        engine.stop()
        currentResolved = nil
        backupURLs = []
        wantsToPlay = false
        isPlaying = false
        isLoading = false
        errorMessage = nil
        currentTime = 0
        duration = 0
        audioQualityLabel = nil
        isLosslessFallback = false
        currentArtwork = nil
        onTrackChanged?(nil)
        persistState()
        updateNowPlaying()
    }

    // MARK: - Transport

    func togglePlayPause() {
        if wantsToPlay {
            pause()
        } else {
            resume()
        }
    }

    func resume() {
        guard currentTrack != nil else { return }
        bridge.activateSession()
        if currentResolved == nil || errorMessage != nil {
            startCurrent(autoPlay: true, startAt: currentTime > 0 ? currentTime : nil, recordStart: false)
            return
        }
        wantsToPlay = true
        engine.play()
        isPlaying = true
        persistState()
        updateNowPlaying()
    }

    func pause() {
        guard currentTrack != nil else { return }
        wantsToPlay = false
        engine.pause()
        isPlaying = false
        persistState()
        updateNowPlaying()
    }

    func seek(to seconds: Double) {
        guard currentTrack != nil else { return }
        let upper = duration > 0 ? duration : max(0, currentTime)
        let target = min(max(0, seconds.isFinite ? seconds : 0), upper)
        currentTime = target
        engine.seek(to: target)
        recordBookmarkIfNeeded(time: target, force: true)
        persistState()
        updateNowPlaying()
    }

    // MARK: - Resolution

    private func startCurrent(autoPlay: Bool, startAt: Double?, recordStart: Bool) {
        resolveTask?.cancel()
        guard let track = controller.currentTrack else {
            stopAndClear()
            return
        }
        currentTrack = track
        errorMessage = nil
        currentResolved = nil
        backupURLs = []
        triedBackup = false
        wantsToPlay = autoPlay
        isPlaying = false
        isLoading = true
        let start = max(0, startAt ?? startTime(for: track))
        currentTime = start
        duration = track.duration
        audioQualityLabel = nil
        isLosslessFallback = false
        currentArtwork = nil
        onTrackChanged?(track)
        if recordStart {
            onTrackStarted?(track)
        }
        loadArtwork(for: track)

        let trackID = track.id
        let quality = qualityProvider()
        resolveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resolved: ResolvedAudio
                if let localURL = self.downloads.localURL(for: track) {
                    let ext = localURL.pathExtension.isEmpty ? "m4a" : localURL.pathExtension
                    resolved = ResolvedAudio(
                        url: localURL,
                        backupURLs: [],
                        headers: [:],
                        qualityLabel: "本地文件",
                        isLosslessFallback: false,
                        format: ext
                    )
                } else {
                    resolved = try await self.client.resolveAudio(track: track, quality: quality)
                }
                if Task.isCancelled { return }
                guard self.controller.currentID == trackID else { return }
                self.currentResolved = resolved
                self.backupURLs = resolved.backupURLs
                self.audioQualityLabel = resolved.qualityLabel
                self.isLosslessFallback = resolved.isLosslessFallback
                self.engine.load(url: resolved.url, headers: resolved.headers, startAt: start)
                if autoPlay {
                    self.engine.play()
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                guard self.controller.currentID == trackID else { return }
                self.failCurrent(message: error.localizedDescription)
            }
        }
    }

    private func startTime(for track: Track) -> Double {
        if let bookmark = bookmarks.first(where: { $0.trackID == track.id }) {
            let upper = track.duration > 0 ? max(0, track.duration - 10) : bookmark.time
            let candidate = min(max(0, bookmark.time), max(0, upper))
            if candidate >= 3 {
                return candidate
            }
        }
        return 0
    }

    // MARK: - Engine callbacks

    private func handleEngineReady() {
        isLoading = false
        if engine.currentDuration > 0 {
            duration = engine.currentDuration
        }
        if wantsToPlay {
            isPlaying = true
        }
        persistState()
        updateNowPlaying()
    }

    private func handleTimeUpdate(_ seconds: Double) {
        currentTime = seconds
        if engine.currentDuration > 0 {
            duration = engine.currentDuration
        }
        isLoading = false
        if wantsToPlay {
            isPlaying = true
        }
        recordBookmarkIfNeeded(time: seconds, force: false)

        let now = Date()
        if now.timeIntervalSince(lastNowPlayingAt) >= 1.0 {
            updateNowPlaying()
        }
        if now.timeIntervalSince(lastPersistAt) >= 5.0 {
            persistState()
        }
    }

    private func handleTrackEnded() {
        let shouldAutoPlay = autoPlayProvider()
        let oldID = controller.currentID
        let action = controller.advance(autoPlay: shouldAutoPlay)
        syncFromController()
        switch action {
        case .replay:
            seek(to: 0)
            resume()
        case .play(let track):
            if track.id == oldID {
                seek(to: 0)
                resume()
            } else {
                startCurrent(autoPlay: true, startAt: nil, recordStart: true)
            }
        case .stop:
            wantsToPlay = false
            isPlaying = false
            engine.pause()
            currentTime = 0
            persistState()
            updateNowPlaying()
        }
    }

    private func handleEngineFailure(_ message: String) {
        if !triedBackup, let next = backupURLs.first {
            triedBackup = true
            backupURLs.removeFirst()
            let headers = currentResolved?.headers ?? BiliHeaders.media
            errorMessage = nil
            isLoading = true
            engine.load(url: next, headers: headers, startAt: currentTime)
            if wantsToPlay {
                engine.play()
            }
            return
        }
        failCurrent(message: "播放失败：\(message)")
    }

    private func failCurrent(message: String) {
        wantsToPlay = false
        isPlaying = false
        isLoading = false
        errorMessage = message
        persistState()
        updateNowPlaying()
    }

    // MARK: - State helpers

    private func configureEngine() {
        engine.onReady = { [weak self] in self?.handleEngineReady() }
        engine.onItemEnded = { [weak self] in self?.handleTrackEnded() }
        engine.onItemFailed = { [weak self] message in self?.handleEngineFailure(message) }
        engine.onTimeUpdate = { [weak self] seconds in self?.handleTimeUpdate(seconds) }
    }

    private func configureBridge() {
        bridge.onPlay = { [weak self] in self?.resume() }
        bridge.onPause = { [weak self] in self?.pause() }
        bridge.onTogglePlayPause = { [weak self] in self?.togglePlayPause() }
        bridge.onNext = { [weak self] in self?.next() }
        bridge.onPrevious = { [weak self] in self?.previous() }
        bridge.onSeek = { [weak self] time in self?.seek(to: time) }
        bridge.onInterruptionBegan = { [weak self] in self?.pause() }
        bridge.onRouteLost = { [weak self] in self?.pause() }
        bridge.activate()
    }

    private func syncFromController() {
        queue = controller.queue
        currentTrack = controller.currentTrack
        currentIndex = controller.currentIndex
        mode = controller.mode
    }

    private func loadArtwork(for track: Track) {
        currentArtwork = nil
        let trackID = track.id
        let urlString = track.coverURL
        Task { @MainActor [weak self] in
            let image = await ArtworkLoader.shared.image(for: urlString)
            guard let self, self.currentTrack?.id == trackID else { return }
            self.currentArtwork = image
            self.updateNowPlaying()
        }
    }

    private func recordBookmarkIfNeeded(time: Double, force: Bool) {
        guard let track = currentTrack else { return }
        let total = duration > 0 ? duration : track.duration
        guard total > 900, time >= 3, time < total - 10 else { return }
        if let index = bookmarks.firstIndex(where: { $0.trackID == track.id }) {
            if !force, abs(bookmarks[index].time - time) < 3 {
                return
            }
            bookmarks.remove(at: index)
        }
        bookmarks.insert(AudioBookmark(trackID: track.id, time: time, updatedAt: Date()), at: 0)
        if bookmarks.count > 200 {
            bookmarks.removeLast(bookmarks.count - 200)
        }
    }

    private func updateNowPlaying() {
        lastNowPlayingAt = Date()
        bridge.updateNowPlaying(
            track: currentTrack,
            elapsed: currentTime,
            duration: duration,
            isPlaying: isPlaying,
            artwork: currentArtwork
        )
    }

    private func persistState() {
        lastPersistAt = Date()
        onStateChanged()
    }

    // MARK: - Persistence bridge

    func exportState() -> PersistedPlayerState {
        var state = PersistedPlayerState()
        state.queue = controller.queue
        state.currentID = controller.currentID
        state.progress = currentTime
        state.mode = controller.mode
        state.shuffleOrder = controller.shuffleOrder
        state.bookmarks = bookmarks
        state.wasPlaying = wantsToPlay
        return state
    }

    func restore(state: PersistedPlayerState) {
        guard !state.queue.isEmpty else { return }
        controller = QueueController(
            queue: state.queue,
            currentID: state.currentID,
            mode: state.mode,
            shuffleOrder: state.shuffleOrder
        )
        bookmarks = state.bookmarks
        syncFromController()
        guard controller.currentTrack != nil else { return }
        startCurrent(autoPlay: false, startAt: max(0, state.progress), recordStart: false)
    }
}
