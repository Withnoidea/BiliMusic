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

/// AVPlayer engine. Resource headers are injected with AVURLAsset's header option.
/// If a device shows 403 responses from the CDN, replace this engine with a local loopback proxy.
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
        removeObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)

        let options: [String: Any] = headers.isEmpty ? [:] : ["AVURLAssetHTTPHeaderFieldsKey": headers]
        let asset = AVURLAsset(url: url, options: options)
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
                    self?.handleTrackEnded()
                }
            }
        )
        itemObservers.append(
            center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] notification in
                let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                let message = error?.localizedDescription ?? "音频播放失败"
                Task { @MainActor [weak self] in
                    self?.fail(message)
                }
            }
        )
        statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] item, _ in
            let rawValue = item.status.rawValue
            let message = item.error?.localizedDescription ?? "音频加载失败"
            Task { @MainActor [weak self] in
                self?.handleStatus(rawValue: rawValue, message: message)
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
                handleStatus(rawValue: item.status.rawValue, message: "音频加载失败")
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
        removeObservers()
        player.pause()
        player.replaceCurrentItem(with: nil)
    }

    private func removeObservers() {
        statusObservation?.invalidate()
        statusObservation = nil
        for observer in itemObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        itemObservers.removeAll()
        currentItem = nil
    }

    private func handleStatus(rawValue: Int, message: String) {
        guard let status = AVPlayerItem.Status(rawValue: rawValue) else { return }
        if status == .failed {
            fail(message)
            return
        }
        guard status == .readyToPlay, !startApplied, !didFail else { return }
        startApplied = true
        if pendingStart > 0.01 {
            let target = CMTime(seconds: pendingStart, preferredTimescale: 600)
            player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.finishReady()
                }
            }
        } else {
            finishReady()
        }
    }

    private func finishReady() {
        guard !didFail else { return }
        onReady?()
        if pendingPlay {
            player.play()
        }
    }

    private func handleTimeUpdate(_ seconds: Double) {
        guard seconds.isFinite else { return }
        onTimeUpdate?(max(0, seconds))
    }

    private func fail(_ message: String) {
        guard !didFail else { return }
        didFail = true
        pendingPlay = false
        onItemFailed?(message)
    }

    private func handleTrackEnded() {
        onItemEnded?()
    }
}
