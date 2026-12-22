import Foundation
import AVFoundation
import MediaPlayer
import UIKit

@MainActor
final class RemoteCommandBridge: NSObject {
    var onPlay: (() -> Void)?
    var onPause: (() -> Void)?
    var onTogglePlayPause: (() -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onInterruptionBegan: (() -> Void)?
    var onRouteLost: (() -> Void)?

    private var activated = false
    private var notificationObservers: [NSObjectProtocol] = []

    func activate() {
        guard !activated else { return }
        activated = true

        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        let center = NotificationCenter.default
        notificationObservers.append(
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
                let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                Task { @MainActor [weak self] in
                    guard let raw, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                    if type == .began {
                        self?.onInterruptionBegan?()
                    }
                }
            }
        )
        notificationObservers.append(
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
                let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                Task { @MainActor [weak self] in
                    guard let raw, let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
                    if reason == .oldDeviceUnavailable {
                        self?.onRouteLost?()
                    }
                }
            }
        )

        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.isEnabled = true
        commandCenter.changePlaybackPositionCommand.isEnabled = true

        _ = commandCenter.playCommand.addTarget(self, action: #selector(handlePlayCommand(_:)))
        _ = commandCenter.pauseCommand.addTarget(self, action: #selector(handlePauseCommand(_:)))
        _ = commandCenter.togglePlayPauseCommand.addTarget(self, action: #selector(handleToggleCommand(_:)))
        _ = commandCenter.nextTrackCommand.addTarget(self, action: #selector(handleNextCommand(_:)))
        _ = commandCenter.previousTrackCommand.addTarget(self, action: #selector(handlePreviousCommand(_:)))
        _ = commandCenter.changePlaybackPositionCommand.addTarget(self, action: #selector(handleSeekCommand(_:)))

        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    func activateSession() {
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    func updateNowPlaying(
        track: Track?,
        elapsed: Double,
        duration: Double,
        isPlaying: Bool,
        artwork: UIImage?
    ) {
        guard let track else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist.isEmpty ? "未知歌手" : track.artist,
            MPMediaItemPropertyAlbumTitle: track.album ?? "",
            MPMediaItemPropertyPlaybackDuration: max(0, duration),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, elapsed),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    @objc private func handlePlayCommand(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        onPlay?()
        return .success
    }

    @objc private func handlePauseCommand(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        onPause?()
        return .success
    }

    @objc private func handleToggleCommand(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        onTogglePlayPause?()
        return .success
    }

    @objc private func handleNextCommand(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        onNext?()
        return .success
    }

    @objc private func handlePreviousCommand(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        onPrevious?()
        return .success
    }

    @objc private func handleSeekCommand(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let seekEvent = event as? MPChangePlaybackPositionCommandEvent else {
            return .commandFailed
        }
        onSeek?(seekEvent.positionTime)
        return .success
    }
}
