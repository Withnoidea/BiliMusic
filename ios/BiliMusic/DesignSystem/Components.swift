import SwiftUI
import UIKit

@MainActor
struct RemoteCover: View {
    let urlString: String?
    var size: CGFloat = 52
    var cornerRadius: CGFloat = Theme.coverRadius

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Theme.secondaryBackground)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: max(14, size * 0.32)))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: urlString) {
            image = await ArtworkLoader.shared.image(for: urlString)
        }
    }
}

@MainActor
struct EmptyStateView: View {
    let icon: String
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundStyle(Theme.textSecondary)
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.center)
            if let message, !message.isEmpty {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .padding(.top, 4)
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity)
    }
}

@MainActor
struct ErrorStateView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        EmptyStateView(
            icon: "wifi.exclamationmark",
            title: "加载失败",
            message: message,
            actionTitle: "重试",
            action: retry
        )
    }
}

@MainActor
struct LoadingStateView: View {
    var message: String = "正在加载…"

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

@MainActor
struct BadgeLabel: View {
    let text: String
    var color: Color = Theme.accentPink

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }
}

@MainActor
struct TrackRow: View {
    let track: Track
    var index: Int?
    var subtitle: String?
    var onPlay: (() -> Void)?

    @Environment(AppModel.self) private var appModel

    var body: some View {
        HStack(spacing: 0) {
        Button {
            if let onPlay {
                onPlay()
            } else {
                appModel.play(track: track, in: [track])
            }
        } label: {
            HStack(spacing: 12) {
                if let index {
                    Text("\(index)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(index <= 3 ? Theme.accentPink : Theme.textSecondary)
                        .frame(width: 24, alignment: .center)
                }
                RemoteCover(urlString: track.coverURL, size: 52)
                VStack(alignment: .leading, spacing: 4) {
                    Text(track.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text(track.displayArtist)
                            .lineLimit(1)
                        if track.duration > 0 {
                            Text("·")
                            Text(Formatters.duration(track.duration))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if appModel.isFavorite(track.id) {
                    Image(systemName: "heart.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.accentPink)
                }
                if appModel.downloads.isDownloaded(track.id) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            menuContent
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(track.title)，\(track.displayArtist)")

        Menu {
            menuContent
        } label: {
            Image(systemName: "ellipsis")
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .foregroundStyle(Theme.textSecondary)
        }
        .accessibilityLabel("\(track.title)的更多操作")
        .accessibilityIdentifier("trackMore-\(track.id)")
        }
    }

    @ViewBuilder
    private var menuContent: some View {
        Button {
            appModel.sourceTrack = track
        } label: {
            Label("查看歌曲与音源", systemImage: "info.circle")
        }
        Button {
            appModel.playNext(track)
        } label: {
            Label("下一首播放", systemImage: "text.line.first.and.arrowtriangle.forward")
        }
        Button {
            appModel.addToQueue(track)
        } label: {
            Label("加入播放队列", systemImage: "text.append")
        }
        Button {
            appModel.toggleFavorite(track)
        } label: {
            Label(appModel.isFavorite(track.id) ? "取消喜欢" : "我喜欢", systemImage: appModel.isFavorite(track.id) ? "heart.slash" : "heart")
        }
        Menu {
            if appModel.library.playlists.isEmpty {
                Text("暂无歌单")
            } else {
                ForEach(appModel.library.playlists) { playlist in
                    Button(playlist.name) {
                        appModel.addTrack(track, toPlaylist: playlist.id)
                    }
                }
            }
        } label: {
            Label("加入歌单", systemImage: "music.note.list")
        }
        Button {
            appModel.download(track)
        } label: {
            Label(appModel.downloads.isDownloaded(track.id) ? "已下载" : "下载", systemImage: "arrow.down.circle")
        }
        .disabled(appModel.downloads.isDownloaded(track.id) || appModel.downloads.hasActiveJob(track.id))
        if let bvid = track.bvid, !bvid.isEmpty {
            Button {
                appModel.openInBilibili(bvid: bvid)
            } label: {
                Label("打开 B 站原视频", systemImage: "safari")
            }
        }
    }
}
