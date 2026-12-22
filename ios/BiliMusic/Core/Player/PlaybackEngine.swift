import Foundation
import AVFoundation

@MainActor
protocol PlaybackEngine: AnyObject {
    var onReady: (() -> Void)? { get set }
    var onItemEnded: (() -> Void)? { get set }
    var onItemFailed: ((String) -> Void)? { get set }
    var onTimeUpdate: ((Double) -> Void)? { get set }
    var hasLoadedItem: Bool { get }
    var currentDuration: Double { get }
    func load(url: URL, headers: [String: String], startAt: Double)
    func play()
    func pause()
    func seek(to seconds: Double)
    func stop()
}

/// AVPlayer engine that routes remote CDN requests through `MediaResourceLoader`:
/// AVPlayer sees a custom scheme, while the loader sends Referer/User-Agent headers
/// with ordinary URLSession range requests. No private AVURLAsset options are used.
@MainActor
final class AVPlayerEngine: NSObject, PlaybackEngine {
    var onReady: (() -> Void)?
    var onItemEnded: (() -> Void)?
    var onItemFailed: ((String) -> Void)?
    var onTimeUpdate: ((Double) -> Void)?

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var itemObservers: [NSObjectProtocol] = []
    private var currentItem: AVPlayerItem?
    private var mediaLoader: MediaResourceLoader?
    private var loadGeneration = 0
    private var pendingStart: Double = 0
    private var pendingPlay = false
    private var startApplied = false
    private var didFail = false

    override init() {
        super.init()
        player.automaticallyWaitsToMinimizeStalling = true
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = CMTimeGetSeconds(time)
            Task { @MainActor [weak self] in
                self?.handleTimeUpdate(seconds)
            }
        }
    }

    var hasLoadedItem: Bool {
        currentItem != nil
    }

    var currentDuration: Double {
        guard let item = currentItem else { return 0 }
        let value = CMTimeGetSeconds(item.duration)
        return value.isFinite && value > 0 ? value : 0
    }

    func load(url: URL, headers: [String: String], startAt: Double) {
        let generation = prepareForNewItem()
        player.pause()
        player.replaceCurrentItem(with: nil)

        let remoteScheme = url.scheme?.lowercased() ?? ""
        let isRemote = remoteScheme == "http" || remoteScheme == "https"
        let asset: AVURLAsset
        if isRemote, !headers.isEmpty, let loader = MediaResourceLoader(upstreamURL: url, headers: headers) {
            let proxied = AVURLAsset(url: loader.resourceURL, options: nil)
            proxied.resourceLoader.setDelegate(loader, queue: loader.queue)
            mediaLoader = loader
            asset = proxied
            DiagnosticsLog.shared.info("播放加载：资源代理，主机 \(url.host ?? "unknown")")
        } else {
            if isRemote, !headers.isEmpty {
                DiagnosticsLog.shared.error("播放加载：CDN 主机不在允许列表，主机 \(url.host ?? "unknown")")
            }
            asset = AVURLAsset(url: url, options: nil)
            DiagnosticsLog.shared.info("播放加载：直连，scheme \(url.scheme ?? "unknown")")
        }

        let item = AVPlayerItem(asset: asset)
        currentItem = item
        pendingStart = startAt.isFinite ? max(0, startAt) : 0
        pendingPlay = false
        startApplied = false
        didFail = false

        let center = NotificationCenter.default
        itemObservers.append(
            center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.handleTrackEnded(generation: generation)
                }
            }
        )
        itemObservers.append(
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] notification in
                let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                let message = error?.localizedDescription ?? "音频播放失败"
                Task { @MainActor [weak self] in
                    self?.fail(message, generation: generation)
                }
            }
        )
        statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] observedItem, _ in
            let rawValue = observedItem.status.rawValue
            let message = AVPlayerEngine.failureMessage(for: observedItem)
            let token = generation
            Task { @MainActor [weak self] in
                self?.handleStatus(generation: token, rawValue: rawValue, message: message)
            }
        }
        player.replaceCurrentItem(with: item)
    }

    func play() {
        pendingPlay = true
        guard let item = currentItem else { return }
        if item.status == .readyToPlay {
            if startApplied {
                player.play()
            } else {
                handleStatus(
                    generation: loadGeneration,
                    rawValue: item.status.rawValue,
                    message: AVPlayerEngine.failureMessage(for: item)
                )
            }
        }
    }

    func pause() {
        pendingPlay = false
        player.pause()
    }

    func seek(to seconds: Double) {
        let targetSeconds = seconds.isFinite ? max(0, seconds) : 0
        pendingStart = targetSeconds
        guard startApplied, let item = currentItem, item.status == .readyToPlay else { return }
        let target = CMTime(seconds: targetSeconds, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        pendingPlay = false
        _ = prepareForNewItem()
        player.pause()
        player.replaceCurrentItem(with: nil)
        startApplied = false
    }

    /// Invalidates all callbacks from the previous item and releases its resource loader.
    @discardableResult
    private func prepareForNewItem() -> Int {
        loadGeneration &+= 1
        statusObservation?.invalidate()
        statusObservation = nil
        for observer in itemObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        itemObservers.removeAll()
        currentItem = nil
        mediaLoader?.invalidate()
        mediaLoader = nil
        return loadGeneration
    }

    private func handleStatus(generation: Int, rawValue: Int, message: String) {
        guard generation == loadGeneration, let item = currentItem else { return }
        guard let status = AVPlayerItem.Status(rawValue: rawValue) else { return }
        if status == .failed {
            fail(message, generation: generation)
            return
        }
        guard status == .readyToPlay, !startApplied, !didFail else { return }
        startApplied = true
        DiagnosticsLog.shared.info("播放状态：readyToPlay")
        if pendingStart > 0.01 {
            let target = CMTime(seconds: pendingStart, preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
                let ok = finished
                let token = generation
                Task { @MainActor [weak self] in
                    guard ok else { return }
                    self?.finishReady(generation: token)
                }
            }
        } else {
            finishReady(generation: generation)
        }
    }

    private func finishReady(generation: Int) {
        guard generation == loadGeneration, currentItem != nil, !didFail else { return }
        onReady?()
        if pendingPlay {
            player.play()
        }
    }

    private func handleTimeUpdate(_ seconds: Double) {
        guard seconds.isFinite else { return }
        onTimeUpdate?(max(0, seconds))
    }

    private func fail(_ message: String, generation: Int) {
        guard generation == loadGeneration, !didFail else { return }
        didFail = true
        pendingPlay = false
        DiagnosticsLog.shared.error("播放失败：\(message)")
        onItemFailed?(message)
    }

    private func handleTrackEnded(generation: Int) {
        guard generation == loadGeneration else { return }
        onItemEnded?()
    }

    private nonisolated static func failureMessage(for item: AVPlayerItem) -> String {
        let statusCode = item.errorLog()?.events.last?.errorStatusCode
        if let error = item.error {
            let nsError = error as NSError
            if let statusCode, statusCode != 0 {
                return "\(nsError.localizedDescription)（HTTP \(statusCode)）"
            }
            return nsError.localizedDescription
        }
        if let statusCode, statusCode != 0 {
            return "音频加载失败（HTTP \(statusCode)）"
        }
        return "音频加载失败"
    }
}
