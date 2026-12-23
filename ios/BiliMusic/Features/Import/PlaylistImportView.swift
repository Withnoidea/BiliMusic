import SwiftUI
import UIKit

@MainActor
struct PlaylistImportView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel: PlaylistImportViewModel
    @FocusState private var inputFocused: Bool

    init(appModel: AppModel, targetPlaylistID: UUID?) {
        _viewModel = State(initialValue: PlaylistImportViewModel(appModel: appModel, targetPlaylistID: targetPlaylistID))
    }

    var body: some View {
        let manualPresented = viewModel.manualItemID != nil
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    linkInputSection
                    if viewModel.isFetching {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在获取歌单…")
                                .font(.subheadline)
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    if let error = viewModel.fetchError {
                        messageBanner(error, color: .red)
                    }
                    if !viewModel.playlists.isEmpty {
                        playlistPreviewSection
                    }
                    if !viewModel.items.isEmpty {
                        targetSummary
                        progressSection
                        controlsSection
                        itemListSection
                    } else if viewModel.links.isEmpty && viewModel.fetchError == nil {
                        EmptyStateView(
                            icon: "square.and.arrow.down",
                            title: "导入网易云 / QQ 音乐歌单",
                            message: "粘贴链接并匹配 B 站音源。先核对版本，只有确认后才会加入资料库；关闭页面会保留审核草稿。"
                        )
                        .padding(.top, 12)
                    }
                }
                .padding(16)
                .padding(.bottom, 28)
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("导入歌单")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                if !viewModel.items.isEmpty, !viewModel.isMatching, !viewModel.didCommit {
                    VStack(spacing: 8) {
                        Text("未确认的版本不会自动导入。草稿会保存在本机。")
                            .font(.caption).foregroundStyle(.secondary)
                        Button { viewModel.commitSelection() } label: {
                            Label("确认导入 \(viewModel.selectedCount) 首", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }.buttonStyle(.borderedProminent).tint(Theme.accent)
                            .disabled(viewModel.selectedCount == 0).accessibilityIdentifier("importCommitButton")
                    }.padding().background(.bar)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        dismiss()
                    }
                    .accessibilityIdentifier("importCloseButton")
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { manualPresented },
            set: { if !$0 { viewModel.closeManualSearch() } }
        )) {
            if let item = viewModel.currentManualItem {
                ManualMatchSheet(viewModel: viewModel, item: item)
            }
        }
        .onDisappear {
            viewModel.handleDismissed()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { viewModel.persistReview() }
        }
    }

    // MARK: - Link input

    private var linkInputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("歌单链接")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            ZStack(alignment: .topLeading) {
                if viewModel.inputText.isEmpty {
                    Text("粘贴网易云音乐或 QQ 音乐歌单链接，每行一条（支持歌单链接、纯数字 ID，最多 10 条）")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: Binding(
                    get: { viewModel.inputText },
                    set: { viewModel.inputText = $0 }
                ))
                .font(.subheadline)
                .frame(minHeight: 110)
                .scrollContentBackground(.hidden)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($inputFocused)
                .accessibilityIdentifier("importLinkEditor")
            }
            .background(Theme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 10) {
                Button {
                    inputFocused = false
                    viewModel.fetchPlaylists()
                } label: {
                    Label(viewModel.isFetching ? "解析中…" : "解析歌单", systemImage: "link")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(viewModel.isFetching || viewModel.isMatching || viewModel.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("importParseButton")

                Button {
                    viewModel.inputText = UIPasteboard.general.string ?? ""
                } label: {
                    Label("粘贴", systemImage: "doc.on.clipboard")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("importPasteButton")
            }

            if viewModel.parseTruncated {
                Text("一次最多解析 10 条链接，多余内容已忽略。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if !viewModel.invalidLines.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("以下内容无法识别：")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                    ForEach(Array(viewModel.invalidLines.enumerated()), id: \.offset) { _, line in
                        Text("· \(line)")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    }
                }
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Preview

    private var playlistPreviewSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("已获取歌单")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            VStack(spacing: 10) {
                ForEach(viewModel.playlists) { playlist in
                    HStack(spacing: 12) {
                        RemoteCover(urlString: playlist.coverURL, size: 48)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(playlist.name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text("\(playlist.source.title) · \(playlist.tracks.count) 首")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                            if let detail = playlist.detail, !detail.isEmpty {
                                Text(detail)
                                    .font(.caption2)
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var targetSummary: some View {
        HStack(spacing: 8) {
            Image(systemName: "music.note.list")
                .foregroundStyle(Theme.accent)
            Text(targetDescription)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    private var targetDescription: String {
        if let name = viewModel.targetPlaylistName {
            if viewModel.createsNewPlaylist, viewModel.playlists.count > 1 {
                return "将 \(viewModel.playlists.count) 个歌单合并到新歌单：\(name)"
            }
            return viewModel.createsNewPlaylist ? "将新建歌单：\(name)" : "导入到歌单：\(name)"
        }
        if let id = viewModel.targetPlaylistID,
           let playlist = appModel.library.playlists.first(where: { $0.id == id }) {
            return "导入到歌单：\(playlist.name)"
        }
        return "将按外部歌单名称新建歌单"
    }

    // MARK: - Progress

    private var progressSection: some View {
        let progress = viewModel.progress
        let total = max(1, progress.total > 0 ? progress.total : viewModel.items.count)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(progressTitle(progress.phase))
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("\(progress.completed)/\(progress.total > 0 ? progress.total : viewModel.items.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            if viewModel.isMatching || progress.phase == .paused {
                ProgressView(value: Double(min(progress.completed, total)), total: Double(total))
                    .tint(Theme.accent)
            }
            if viewModel.isMatching, !progress.currentTrackLabel.isEmpty {
                Text("正在匹配：\(progress.currentTrackLabel)")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            if progress.phase == .cooldown, let seconds = progress.cooldownSeconds {
                Label("B 站请求受限，\(seconds) 秒后重试…", systemImage: "hourglass")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            if let error = viewModel.matchError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    BadgeLabel(text: "已匹配 \(progress.matched)", color: .green)
                    BadgeLabel(text: "待确认 \(progress.needsReview)", color: .orange)
                    BadgeLabel(text: "未找到 \(progress.notFound)", color: Theme.textSecondary)
                    BadgeLabel(text: "失败 \(progress.failed)", color: .red)
                    BadgeLabel(text: "已跳过 \(progress.skipped)", color: Theme.textSecondary)
                }
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func progressTitle(_ phase: PlaylistImportPhase) -> String {
        switch phase {
        case .idle: return "准备导入"
        case .fetching: return "正在获取歌单"
        case .searching: return "正在匹配歌曲"
        case .cooldown: return "等待冷却"
        case .retrying: return "正在重试"
        case .paused: return "已暂停"
        case .finished: return viewModel.didCommit ? "导入完成" : "匹配完成，请核对"
        case .cancelled: return "已取消"
        }
    }

    // MARK: - Controls

    @ViewBuilder
    private var controlsSection: some View {
        if viewModel.isMatching {
            HStack(spacing: 10) {
                Button {
                    viewModel.togglePause()
                } label: {
                    Label(viewModel.isPaused ? "继续" : "暂停", systemImage: viewModel.isPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("importPauseButton")

                Button(role: .destructive) {
                    viewModel.cancelImport()
                } label: {
                        Label("停止匹配", systemImage: "xmark.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("importCancelButton")
            }
        } else if viewModel.canStartImport {
            Button {
                inputFocused = false
                viewModel.startImport()
            } label: {
                Label("开始匹配音源", systemImage: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .accessibilityIdentifier("importStartButton")
        } else {
            if hasFailedItem || viewModel.activePlaylistID != nil {
                HStack(spacing: 10) {
                    if hasFailedItem && !viewModel.didCommit {
                        Button {
                            viewModel.retryFailed()
                        } label: {
                            Label("重试失败项", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("importRetryButton")
                    }
                    if viewModel.activePlaylistID != nil {
                        Button {
                            viewModel.openImportedPlaylist()
                            dismiss()
                        } label: {
                            Label("查看歌单", systemImage: "music.note.list")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .accessibilityIdentifier("importOpenPlaylistButton")
                    }
                }
            }
        }
    }

    private var hasFailedItem: Bool {
        viewModel.items.contains { $0.status == .failed }
    }

    // MARK: - Item list

    private var itemListSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(viewModel.didCommit ? "已提交的匹配结果" : "核对歌曲与版本")
                .font(.headline)
                .foregroundStyle(Theme.textPrimary)
            LazyVStack(spacing: 10) {
                ForEach(viewModel.items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                    if item.status == .matched && !viewModel.didCommit {
                        Toggle("导入这首歌", isOn: Binding(
                            get: { viewModel.selectedIDs.contains(item.id) },
                            set: { _ in viewModel.toggleSelection(item) }
                        )).font(.subheadline).padding(.horizontal, 12)
                            .disabled(viewModel.isMatching)
                    }
                    ImportItemRow(
                        item: item,
                        canEdit: !viewModel.isMatching && !viewModel.isFetching && !viewModel.didCommit,
                        onEdit: { viewModel.openManualSearch(for: item) }
                    )
                    }
                }
            }
        }
    }

    private func messageBanner(_ text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(color)
            Text(text)
                .font(.caption)
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Item row

@MainActor
private struct ImportItemRow: View {
    let item: PlaylistImportItem
    let canEdit: Bool
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text("\(item.index + 1)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 24, alignment: .leading)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.song.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    HStack(spacing: 5) {
                        Text(item.song.artist.isEmpty ? "未知歌手" : item.song.artist)
                            .lineLimit(1)
                        if let duration = item.song.duration, duration > 0 {
                            Text("·")
                            Text(Formatters.duration(duration))
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 4)
                BadgeLabel(text: item.status.title, color: statusColor)
            }

            if let selected = item.selected {
                candidateBlock(selected, isSelected: true)
            } else if item.status == .needsReview, let first = item.candidates.first {
                VStack(alignment: .leading, spacing: 3) {
                    Text("候选不足置信度，请手动确认")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    candidateBlock(first, isSelected: false)
                }
            } else if item.status == .notFound {
                Text("B 站搜索没有找到可用候选")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            } else if let message = item.errorMessage, !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if canEdit, canEditItem {
                HStack {
                    Spacer()
                    Button(action: onEdit) {
                        Label(editTitle, systemImage: "magnifyingglass")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityIdentifier("importEditItem\(item.index)")
                }
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var canEditItem: Bool {
        switch item.status {
        case .matched, .needsReview, .notFound, .failed:
            return true
        case .pending, .matching, .skipped:
            return false
        }
    }

    private var editTitle: String {
        switch item.status {
        case .matched, .needsReview:
            return "改选"
        default:
            return "搜索 B 站"
        }
    }

    private var statusColor: Color {
        switch item.status {
        case .matched: return .green
        case .needsReview: return .orange
        case .notFound: return Theme.textSecondary
        case .failed: return .red
        case .matching: return Theme.accent
        case .pending, .skipped: return Theme.textSecondary
        }
    }

    private func candidateBlock(_ candidate: PlaylistMatchCandidate, isSelected: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            RemoteCover(urlString: candidate.coverURL, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Text("UP 主：\(candidate.uploader.isEmpty ? "未知" : candidate.uploader)")
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let bvid = candidate.bvid, !bvid.isEmpty {
                        Text(bvid)
                    } else if let aid = candidate.aid, !aid.isEmpty {
                        Text("av\(aid)")
                    }
                    Text("·")
                    Text(candidate.confidence.title)
                    Text("· \(candidate.score) 分")
                }
                .font(.caption2)
                .foregroundStyle(Theme.textSecondary)
                if !candidate.reason.isEmpty {
                    Text(candidate.reason)
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(Theme.secondaryBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Manual matching

@MainActor
private struct ManualMatchSheet: View {
    @Bindable var viewModel: PlaylistImportViewModel
    let item: PlaylistImportItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("外部歌曲")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                    Text(item.song.name)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    Text(item.song.artist.isEmpty ? "未知歌手" : item.song.artist)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(Theme.textSecondary)
                        TextField("搜索 B 站歌曲", text: $viewModel.manualQuery)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { viewModel.searchManualCandidates() }
                            .accessibilityIdentifier("importManualQueryField")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Theme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button("搜索") {
                        viewModel.searchManualCandidates()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .disabled(viewModel.manualSearchLoading)
                    .accessibilityIdentifier("importManualSearchButton")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

                if viewModel.manualSearchLoading {
                    LoadingStateView(message: "正在搜索 B 站…")
                    Spacer()
                } else if let error = viewModel.manualSearchError, !error.isEmpty {
                    ErrorStateView(message: error, retry: { viewModel.searchManualCandidates() })
                    Spacer()
                } else if viewModel.manualCandidates.isEmpty {
                    EmptyStateView(
                        icon: "music.note.list",
                        title: "没有候选",
                        message: "换一个关键词再搜索。"
                    )
                    Spacer()
                } else {
                    List(viewModel.manualCandidates) { candidate in
                        Button {
                            viewModel.selectCandidate(candidate, for: item.id)
                            dismiss()
                        } label: {
                            CandidateRow(candidate: candidate, isSelected: item.selected?.id == candidate.id)
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    }
                    .listStyle(.plain)
                }
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("手动匹配")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        viewModel.closeManualSearch()
                        dismiss()
                    }
                    .accessibilityIdentifier("importManualCloseButton")
                }
            }
        }
    }
}

@MainActor
private struct CandidateRow: View {
    let candidate: PlaylistMatchCandidate
    let isSelected: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RemoteCover(urlString: candidate.coverURL, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(candidate.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                Text("UP 主：\(candidate.uploader.isEmpty ? "未知" : candidate.uploader)")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let bvid = candidate.bvid, !bvid.isEmpty {
                        Text(bvid)
                    } else if let aid = candidate.aid, !aid.isEmpty {
                        Text("av\(aid)")
                    }
                    if candidate.duration > 0 {
                        Text("·")
                        Text(Formatters.duration(candidate.duration))
                    }
                    Text("· \(candidate.confidence.title) · \(candidate.score) 分")
                }
                .font(.caption2)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                if !candidate.reason.isEmpty {
                    Text(candidate.reason)
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? Theme.accent : Theme.textSecondary)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
