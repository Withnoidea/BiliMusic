import SwiftUI

@MainActor
struct MiniPlayerView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        if let track = appModel.player.currentTrack {
            HStack(spacing: 10) {
                RemoteCover(urlString: track.coverURL, size: 42, cornerRadius: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if let error = appModel.player.errorMessage {
                        Text(error)
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    } else {
                        Text(track.artist.isEmpty ? "未知歌手" : track.artist)
                            .font(.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if appModel.player.isLoading && !appModel.player.isPlaying {
                    ProgressView()
                        .frame(width: 36, height: 36)
                } else {
                    Button {
                        appModel.player.togglePlayPause()
                    } label: {
                        Image(systemName: appModel.player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.textPrimary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(appModel.player.isPlaying ? "暂停" : "播放")
                }
                Button {
                    appModel.player.next()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.body)
                        .foregroundStyle(Theme.textPrimary)
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一首")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Theme.separator.opacity(0.25), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            .contentShape(Rectangle())
            .onTapGesture {
                appModel.showNowPlaying = true
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("miniPlayer")
        }
    }
}
