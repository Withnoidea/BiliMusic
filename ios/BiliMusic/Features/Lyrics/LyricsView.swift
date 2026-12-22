import SwiftUI
import Combine

@MainActor
struct LyricsView: View {
    @Environment(AppModel.self) private var appModel
    @State private var userScrollUntil = Date.distantPast
    @State private var lastScrolledIndex: Int?

    private let timer = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var currentIndex: Int? {
        guard let result = appModel.lyricResult, result.synced, let track = appModel.player.currentTrack else {
            return nil
        }
        let offset = appModel.lyricOffset(for: track.id)
        return LRCParser.activeIndex(lines: result.lines, time: appModel.player.currentTime, offset: offset)
    }

    private var currentOffset: Double {
        guard let track = appModel.player.currentTrack else { return 0 }
        return appModel.lyricOffset(for: track.id)
    }

    var body: some View {
        Group {
            if !appModel.settings.showLyrics {
                EmptyStateView(
                    icon: "text.bubble",
                    title: "歌词显示已关闭",
                    message: "可在设置中重新开启歌词显示。",
                    actionTitle: "开启歌词",
                    action: { appModel.updateSettings { $0.showLyrics = true } }
                )
            } else if appModel.lyricLoading && appModel.lyricResult == nil {
                LoadingStateView(message: "正在匹配歌词…")
            } else if let error = appModel.lyricError, appModel.lyricResult == nil {
                EmptyStateView(
                    icon: "text.bubble",
                    title: "歌词加载失败",
                    message: error,
                    actionTitle: "搜索歌词",
                    action: { appModel.lyricSearchPresented = true }
                )
            } else if let result = appModel.lyricResult {
                if result.lines.isEmpty {
                    EmptyStateView(
                        icon: result.instrumental ? "music.quarternote.3" : "text.bubble",
                        title: result.instrumental ? "纯音乐" : "暂无歌词",
                        message: result.instrumental ? "这首歌没有歌词，请欣赏。" : "没有找到匹配的歌词，可以手动搜索。",
                        actionTitle: "搜索歌词",
                        action: { appModel.lyricSearchPresented = true }
                    )
                } else {
                    lyricsContent(result)
                }
            } else {
                EmptyStateView(
                    icon: "text.bubble",
                    title: "暂无歌词",
                    message: "没有找到匹配的歌词，可以搜索歌曲名或歌手手动选择。",
                    actionTitle: "搜索歌词",
                    action: { appModel.lyricSearchPresented = true }
                )
            }
        }
        .sheet(isPresented: Binding(
            get: { appModel.lyricSearchPresented },
            set: { appModel.lyricSearchPresented = $0 }
        )) {
            LyricSearchSheet()
                .environment(appModel)
        }
    }

    private func lyricsContent(_ result: LyricResult) -> some View {
        VStack(spacing: 0) {
            header(result)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(result.lines.enumerated()), id: \.offset) { index, line in
                            lineView(line: line, index: index, result: result)
                        }
                    }
                    .padding(.vertical, 12)
                }
                .onChange(of: currentIndex) { _, newValue in
                    scrollIfNeeded(proxy: proxy, index: newValue)
                }
                .onReceive(timer) { _ in
                    if Date() >= userScrollUntil,
                       let index = currentIndex,
                       index != lastScrolledIndex {
                        lastScrolledIndex = index
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(index, anchor: .center)
                        }
                    }
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { _ in
                            userScrollUntil = Date().addingTimeInterval(3)
                            lastScrolledIndex = nil
                        }
                )
            }
        }
    }

    private func header(_ result: LyricResult) -> some View {
        let offset = currentOffset
        return HStack(spacing: 6) {
            Text(result.instrumental ? "纯音乐" : (result.synced ? "同步歌词" : "纯文本歌词"))
                .font(.caption2.weight(.medium))
                .foregroundStyle(Theme.textSecondary)
            if let source = result.source {
                BadgeLabel(
                    text: source == "lrclib" ? "LRCLIB" : "QQ 音乐",
                    color: Theme.textSecondary
                )
            }
            Spacer(minLength: 4)
            Button {
                appModel.adjustLyricOffset(by: -0.5)
            } label: {
                Image(systemName: "minus.circle")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("歌词提前 0.5 秒")
            Text(String(format: "%+.1f s", offset))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(abs(offset) > 0.01 ? Theme.accentPink : Theme.textSecondary)
                .frame(minWidth: 46)
            Button {
                appModel.adjustLyricOffset(by: 0.5)
            } label: {
                Image(systemName: "plus.circle")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("歌词延后 0.5 秒")
            Button {
                appModel.lyricSearchPresented = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("搜索歌词")
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }

    private func lineView(line: LyricLine, index: Int, result: LyricResult) -> some View {
        let offset = currentOffset
        let isCurrent = result.synced && index == currentIndex
        let fontSize = appModel.settings.lyricFontSize
        let centered = appModel.settings.lyricAlignment == .center
        let textAlignment: TextAlignment = centered ? .center : .leading
        let frameAlignment: Alignment = centered ? .center : .leading
        return VStack(alignment: centered ? .center : .leading, spacing: 2) {
            Text(line.text)
                .font(.system(size: isCurrent ? fontSize + 4 : fontSize, weight: isCurrent ? .bold : .regular))
                .foregroundStyle(isCurrent ? Theme.textPrimary : Theme.textSecondary.opacity(0.85))
                .multilineTextAlignment(textAlignment)
                .frame(maxWidth: .infinity, alignment: frameAlignment)
            if let translation = line.translation, !translation.isEmpty {
                Text(translation)
                    .font(.system(size: max(12, fontSize - 8)))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .id(index)
        .contentShape(Rectangle())
        .onTapGesture {
            guard result.synced, line.time >= 0 else { return }
            userScrollUntil = Date().addingTimeInterval(3)
            appModel.player.seek(to: max(0, line.time + offset))
        }
        .animation(.easeInOut(duration: 0.2), value: currentIndex)
    }

    private func scrollIfNeeded(proxy: ScrollViewProxy, index: Int?) {
        guard let index, Date() >= userScrollUntil else { return }
        guard index != lastScrolledIndex else { return }
        lastScrolledIndex = index
        withAnimation(.easeInOut(duration: 0.25)) {
            proxy.scrollTo(index, anchor: .center)
        }
    }
}

@MainActor
struct LyricSearchSheet: View {
    @Environment(AppModel.self) private var appModel
    @State private var query = ""
    @State private var seeded = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    TextField("输入歌名或歌手", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.search)
                        .onSubmit {
                            appModel.searchLyrics(query: query)
                        }
                    Button("搜索") {
                        appModel.searchLyrics(query: query)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                }
                .padding()

                if appModel.lyricSearchLoading {
                    LoadingStateView(message: "正在搜索歌词…")
                    Spacer()
                } else if let error = appModel.lyricSearchError {
                    EmptyStateView(
                        icon: "exclamationmark.triangle",
                        title: "搜索失败",
                        message: error,
                        actionTitle: "重试",
                        action: { appModel.searchLyrics(query: query) }
                    )
                    Spacer()
                } else if appModel.lyricCandidates.isEmpty {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: "搜索歌词候选",
                        message: "输入歌曲名或歌手后点击搜索。"
                    )
                    Spacer()
                } else {
                    List {
                        ForEach(appModel.lyricCandidates) { candidate in
                            Button {
                                appModel.chooseLyricCandidate(candidate)
                            } label: {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(candidate.trackName)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                        Text("\(candidate.artistName.isEmpty ? "未知歌手" : candidate.artistName) · \(candidate.albumName.isEmpty ? "未知专辑" : candidate.albumName) · \(Formatters.duration(candidate.duration))")
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                            .lineLimit(2)
                                    }
                                    Spacer()
                                    if candidate.instrumental {
                                        BadgeLabel(text: "纯音乐", color: Theme.textSecondary)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .listStyle(.plain)
                }

                if let track = appModel.player.currentTrack, appModel.hasManualLyric(for: track.id) {
                    Button("恢复自动匹配") {
                        appModel.resetManualLyric()
                    }
                    .padding(.vertical, 10)
                }
            }
            .navigationTitle("搜索歌词")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") {
                        appModel.lyricSearchPresented = false
                    }
                }
            }
        }
        .onAppear {
            guard !seeded else { return }
            seeded = true
            if let track = appModel.player.currentTrack {
                query = [track.title, track.artist].filter { !$0.isEmpty }.joined(separator: " ")
                appModel.searchLyrics(query: query)
            }
        }
    }
}
