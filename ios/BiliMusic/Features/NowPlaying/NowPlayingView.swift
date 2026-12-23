import SwiftUI
import AVKit

@MainActor
struct NowPlayingView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss

    @State private var sliderValue: Double?
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showSource = false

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
                    if showLyrics {
                        HStack(spacing: 12) {
                            RemoteCover(urlString: track.coverURL, size: 48)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(track.title).font(.headline).lineLimit(2)
                                Text(track.displayArtist).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        lyricsPanel(track)
                    } else {
                        ScrollView {
                            VStack(spacing: 22) {
                                coverAndInfo(track)
                                HStack(spacing: 10) {
                                    if appModel.downloads.isDownloaded(track.id) {
                                        BadgeLabel(text: "已离线保存", color: .green)
                                    }
                                    Button { showSource = true } label: {
                                        Label("查看音源", systemImage: "info.circle").font(.caption)
                                    }.frame(minHeight: 44)
                                }
                            }.frame(maxWidth: .infinity).padding(.vertical, 18)
                        }
                        Spacer(minLength: 0)
                    }
                    if let error = appModel.player.errorMessage {
                        errorBanner(error)
                    }
                    progressSection
                    controls
                    playerTools(track)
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
        .sheet(isPresented: $showSource) {
            if let track = appModel.player.currentTrack { TrackSourceView(track: track).environment(appModel) }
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
            Text(showLyrics ? "歌词" : "正在播放")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Button { showSource = true } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44)
            }.accessibilityLabel("查看歌曲与音源")
        }
    }

    private func coverAndInfo(_ track: Track) -> some View {
        VStack(spacing: 10) {
            RemoteCover(urlString: track.coverURL, size: 260, cornerRadius: 22)
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            VStack(spacing: 4) {
                Text(track.title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(track.displayArtist)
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
            .frame(maxWidth: .infinity, minHeight: 110, maxHeight: .infinity)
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
        HStack(spacing: 4) {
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

    private func playerTools(_ track: Track) -> some View {
        HStack {
            Button { appModel.toggleFavorite(track) } label: {
                Image(systemName: appModel.isFavorite(track.id) ? "heart.fill" : "heart")
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(appModel.isFavorite(track.id) ? "取消喜欢" : "我喜欢")
            Spacer()
            Button { showLyrics.toggle() } label: {
                Image(systemName: showLyrics ? "square.stack" : "text.bubble")
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(showLyrics ? "显示封面" : "显示歌词")
            Spacer()
            AudioRoutePicker().frame(width: 44, height: 44).accessibilityLabel("音频输出")
            Spacer()
            Button { appModel.download(track) } label: {
                Image(systemName: appModel.downloads.isDownloaded(track.id) ? "checkmark.circle" : "arrow.down.circle")
                    .frame(width: 44, height: 44)
            }.accessibilityLabel("离线保存")
        }.foregroundStyle(Theme.accent).padding(.top, 4)
    }
}

@MainActor
private struct AudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .secondaryLabel
        view.activeTintColor = .systemPink
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
