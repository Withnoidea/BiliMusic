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
    @ObservationIgnored private var candidates: [ResolvedAudio] = []
    @ObservationIgnored private var backupsRemaining: [URL] = []
    @ObservationIgnored private var retryPolicy = PlaybackRetryPolicy(candidateCount: 1)
    @ObservationIgnored private var activeAttemptToken = 0
    @ObservationIgnored private var isAttemptReady = false
    @ObservationIgnored private var canReResolveCurrent = false
    @ObservationIgnored private var loadTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var stallWatchdogTask: Task<Void, Never>?
    @ObservationIgnored private var lastKnownTime: Double = 0
    @ObservationIgnored private var lastProgressAt = Date.distantPast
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
        cancelAttemptTimers()
        activeAttemptToken &+= 1
        controller.clear()
        syncFromController()
        engine.stop()
        currentResolved = nil
        candidates = []
        backupsRemaining = []
        retryPolicy = PlaybackRetryPolicy(candidateCount: 1)
        isAttemptReady = false
        canReResolveCurrent = false
        wantsToPlay = false
        isPlaying = false
        isLoading = false
        errorMessage = nil
        currentTime = 0
        duration = 0
        audioQualityLabel = nil
        isLosslessFallback = false
        currentArtwork = nil
        onTrackChanged(nil)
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
        if let activationError = bridge.activateSession() {
            DiagnosticsLog.shared.error(activationError)
        }
        if currentResolved == nil || errorMessage != nil || !engine.hasLoadedItem {
            startCurrent(autoPlay: true, startAt: currentTime > 0 ? currentTime : nil, recordStart: false)
            return
        }
        wantsToPlay = true
        lastProgressAt = Date()
        lastKnownTime = currentTime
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
        lastProgressAt = Date()
        lastKnownTime = target
        engine.seek(to: target)
        recordBookmarkIfNeeded(time: target, force: true)
        persistState()
        updateNowPlaying()
    }

    /// Called after the first frame so audio-session and remote-command setup never
    /// runs synchronously during App.init.
    func prepareAudioSession() {
        if let message = bridge.activate() {
            DiagnosticsLog.shared.error(message)
        }
    }

    // MARK: - Resolution

    private func startCurrent(autoPlay: Bool, startAt: Double?, recordStart: Bool) {
        resolveTask?.cancel()
        cancelAttemptTimers()
        activeAttemptToken &+= 1
        guard let track = controller.currentTrack else {
            stopAndClear()
            return
        }
        currentTrack = track
        errorMessage = nil
        currentResolved = nil
        candidates = []
        backupsRemaining = []
        retryPolicy = PlaybackRetryPolicy(candidateCount: 1)
        wantsToPlay = autoPlay
        isPlaying = false
        isLoading = true
        isAttemptReady = false
        let start = max(0, startAt ?? startTime(for: track))
        let localURL = downloads.localURL(for: track)
        canReResolveCurrent = localURL == nil
        currentTime = start
        lastKnownTime = start
        lastProgressAt = Date()
        duration = track.duration
        audioQualityLabel = nil
        isLosslessFallback = false
        currentArtwork = nil
        onTrackChanged(track)
        if recordStart {
            onTrackStarted(track)
        }
        loadArtwork(for: track)

        let trackID = track.id
        let quality = qualityProvider()
        resolveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resolvedCandidates: [ResolvedAudio]
                if let localURL {
                    let ext = localURL.pathExtension.isEmpty ? "m4a" : localURL.pathExtension
                    resolvedCandidates = [
                        ResolvedAudio(
                            url: localURL,
                            backupURLs: [],
                            headers: [:],
                            qualityLabel: "本地文件",
                            isLosslessFallback: false,
                            format: ext
                        )
                    ]
                } else {
                    resolvedCandidates = try await self.client.resolveAudioCandidates(track: track, quality: quality)
                }
                if Task.isCancelled { return }
                guard self.controller.currentID == trackID else { return }
                self.candidates = resolvedCandidates
                self.retryPolicy = PlaybackRetryPolicy(candidateCount: resolvedCandidates.count)
                self.applyCandidate(at: 0, startAt: start, autoPlay: autoPlay)
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                guard self.controller.currentID == trackID else { return }
                DiagnosticsLog.shared.error("音频解析失败：\(error.localizedDescription)")
                self.failCurrent(message: Self.playbackErrorMessage(for: error))
            }
        }
    }

    private func applyCandidate(at index: Int, startAt: Double, autoPlay: Bool) {
        guard index >= 0, index < candidates.count else {
            failCurrent(message: "未找到可播放的音频流")
            return
        }
        let candidate = candidates[index]
        currentResolved = candidate
        backupsRemaining = candidate.backupURLs
        audioQualityLabel = candidate.qualityLabel
        isLosslessFallback = candidate.isLosslessFallback
        errorMessage = nil
        wantsToPlay = autoPlay
        loadAttempt(url: candidate.url, headers: candidate.headers, startAt: startAt, autoPlay: autoPlay)
    }

    private func loadAttempt(url: URL, headers: [String: String], startAt: Double, autoPlay: Bool) {
        activeAttemptToken &+= 1
        let token = activeAttemptToken
        cancelAttemptTimers()
        isAttemptReady = false
        isLoading = true
        errorMessage = nil
        lastKnownTime = startAt
        lastProgressAt = Date()
        DiagnosticsLog.shared.info("播放加载 #\(token)：\(headers.isEmpty ? "直连" : "资源代理")，起点 \(Int(startAt)) 秒")
        engine.load(url: url, headers: headers, startAt: startAt)
        scheduleLoadTimeout(token: token)
        scheduleStallWatchdog(token: token)
        if autoPlay {
            if let activationError = bridge.activateSession() {
                DiagnosticsLog.shared.error(activationError)
            }
            engine.play()
        }
    }

    private func cancelAttemptTimers() {
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
    }

    private func scheduleLoadTimeout(token: Int) {
        loadTimeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 20_000_000_000)
            } catch {
                return
            }
            guard let self, !Task.isCancelled, token == self.activeAttemptToken, !self.isAttemptReady else { return }
            DiagnosticsLog.shared.error("播放加载超时（20 秒）")
            self.handleEngineFailure("加载超时，请检查网络后重试")
        }
    }

    private func scheduleStallWatchdog(token: Int) {
        stallWatchdogTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                } catch {
                    return
                }
                guard let self, !Task.isCancelled, token == self.activeAttemptToken else { return }
                guard self.wantsToPlay, self.isPlaying, self.isAttemptReady else { continue }
                if Date().timeIntervalSince(self.lastProgressAt) > 12 {
                    DiagnosticsLog.shared.error("播放卡顿超时（12 秒无进度）")
                    self.handleEngineFailure("播放卡顿超时")
                    return
                }
            }
        }
    }

    private static func playbackErrorMessage(for error: Error) -> String {
        if let bili = error as? BiliError {
            switch bili {
            case .noAudioStream:
                return "未找到可播放的音频流"
            case .network:
                return "网络连接失败，请检查网络后重试"
            case .notLoggedIn:
                return "音频需要登录后播放，请在设置中扫码登录"
            default:
                return bili.localizedDescription
            }
        }
        return error.localizedDescription
    }

    private static func playbackFailureMessage(_ message: String) -> String {
        let lowered = message.lowercased()
        if lowered.contains("401") || lowered.contains("403") {
            return "音频链接失效，可尝试登录后重试"
        }
        if lowered.contains("超时") || lowered.contains("timed out") {
            return "播放超时，请检查网络后重试"
        }
        return "播放失败：\(message)"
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
        loadTimeoutTask?.cancel()
        loadTimeoutTask = nil
        isAttemptReady = true
        isLoading = false
        lastKnownTime = currentTime
        lastProgressAt = Date()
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
        if abs(seconds - lastKnownTime) > 0.05 {
            lastKnownTime = seconds
            lastProgressAt = Date()
        }
        if engine.currentDuration > 0 {
            duration = engine.currentDuration
        }
        if isLoading {
            isLoading = false
        }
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
        cancelAttemptTimers()
        DiagnosticsLog.shared.error("播放尝试失败：\(message)")
        errorMessage = nil
        if !backupsRemaining.isEmpty {
            let next = backupsRemaining.removeFirst()
            let headers = currentResolved?.headers ?? BiliHeaders.media
            DiagnosticsLog.shared.info("播放重试：切换备用地址")
            loadAttempt(url: next, headers: headers, startAt: currentTime, autoPlay: wantsToPlay)
            return
        }
        let action = retryPolicy.nextAction(canReResolve: canReResolveCurrent)
        switch action {
        case .reResolve:
            reResolveAndRetry()
        case .nextCandidate(let index):
            DiagnosticsLog.shared.info("播放重试：降级到候选音质 #\(index)")
            applyCandidate(at: index, startAt: currentTime, autoPlay: wantsToPlay)
        case .giveUp:
            failCurrent(message: Self.playbackFailureMessage(message))
        }
    }

    private func reResolveAndRetry() {
        guard canReResolveCurrent, let track = currentTrack else {
            failCurrent(message: "未找到可播放的音频流")
            return
        }
        let trackID = track.id
        let quality = qualityProvider()
        let start = currentTime
        let autoPlay = wantsToPlay
        isLoading = true
        errorMessage = nil
        DiagnosticsLog.shared.info("播放重试：重新解析音频地址")
        resolveTask?.cancel()
        resolveTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let resolved = try await self.client.resolveAudioCandidates(track: track, quality: quality)
                guard !Task.isCancelled, self.controller.currentID == trackID else { return }
                self.candidates = resolved
                self.retryPolicy.replaceCandidates(count: resolved.count)
                self.applyCandidate(at: 0, startAt: start, autoPlay: autoPlay && self.wantsToPlay)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, self.controller.currentID == trackID else { return }
                DiagnosticsLog.shared.error("重新解析失败：\(error.localizedDescription)")
                self.handleEngineFailure(error.localizedDescription)
            }
        }
    }

    private func failCurrent(message: String) {
        cancelAttemptTimers()
        activeAttemptToken &+= 1
        isAttemptReady = false
        wantsToPlay = false
        isPlaying = false
        isLoading = false
        errorMessage = message
        DiagnosticsLog.shared.error("播放终止：\(message)")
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
        bridge.onInterruptionEnded = { [weak self] shouldResume in
            guard let self, shouldResume, self.currentTrack != nil, !self.wantsToPlay else { return }
            self.resume()
        }
        bridge.onRouteLost = { [weak self] in self?.pause() }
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
