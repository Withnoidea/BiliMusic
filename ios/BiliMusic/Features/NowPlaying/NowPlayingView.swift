import SwiftUI

@MainActor
struct NowPlayingView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss

    @State private var sliderValue: Double?
    @State private var showQueue = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Theme.accentPink.opacity(0.24), Theme.background, Theme.background],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 12) {
                topBar
                if let track = appModel.player.currentTrack {
                    coverAndInfo(track)
                    lyricsPanel(track)
                    if let error = appModel.player.errorMessage {
                        errorBanner(error)
                    }
                    progressSection
                    controls
                } else {
                    Spacer()
                    EmptyStateView(
                        icon: "music.note",
                        title: "暂无播放",
                        message: "从发现、搜索或资料库选择一首歌开始播放。",
                        actionTitle: "关闭",
                        action: { dismiss() }
                    )
                    Spacer()
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .sheet(isPresented: $showQueue) {
            QueueView()
                .environment(appModel)
        }
        .onDisappear {
            sliderValue = nil
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.headline)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("关闭正在播放")
            Spacer()
            Text("正在播放")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Color.clear
                .frame(width: 44, height: 44)
        }
    }

    private func coverAndInfo(_ track: Track) -> some View {
        VStack(spacing: 10) {
            RemoteCover(urlString: track.coverURL, size: 200, cornerRadius: 22)
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            VStack(spacing: 4) {
                Text(track.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(track.artist.isEmpty ? "未知歌手" : track.artist)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                if let label = appModel.player.audioQualityLabel, !label.isEmpty {
                    BadgeLabel(
                        text: label,
                        color: appModel.player.isLosslessFallback ? .orange : Theme.accentPink
                    )
                }
            }
        }
    }

    private func lyricsPanel(_ track: Track) -> some View {
        LyricsView()
            .frame(maxWidth: .infinity, maxHeight: .infinity, minHeight: 110)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Theme.separator.opacity(0.18), lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("重试") {
                appModel.player.resume()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.card.opacity(0.9), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var progressSection: some View {
        let total = max(appModel.player.duration, 0.1)
        let current = min(sliderValue ?? appModel.player.currentTime, total)
        return VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { current },
                    set: { sliderValue = $0 }
                ),
                in: 0...total,
                onEditingChanged: { editing in
                    if !editing, let value = sliderValue {
                        appModel.player.seek(to: value)
                        sliderValue = nil
                    }
                }
            )
            .tint(Theme.accentPink)
            .disabled(appModel.player.duration <= 0)
            HStack {
                Text(Formatters.time(current))
                Spacer()
                Text(Formatters.time(appModel.player.duration))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Theme.textSecondary)
        }
    }

    private var controls: some View {
        HStack(spacing: 16) {
            Button {
                appModel.player.cycleMode()
            } label: {
                Image(systemName: appModel.player.mode.iconName)
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放模式：\(appModel.player.mode.title)")

            Spacer(minLength: 0)

            Button {
                appModel.player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("上一首")

            Button {
                appModel.player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Theme.accentPink)
                    if appModel.player.isLoading && !appModel.player.isPlaying {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: appModel.player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 64, height: 64)
                .shadow(color: Theme.accentPink.opacity(0.35), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(appModel.player.isPlaying ? "暂停" : "播放")

            Button {
                appModel.player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("下一首")

            Spacer(minLength: 0)

            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.body)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("播放队列")
        }
    }
}
