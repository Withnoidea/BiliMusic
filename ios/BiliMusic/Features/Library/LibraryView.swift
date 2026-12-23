import Foundation
import SwiftUI

private enum LibrarySection: String, CaseIterable, Identifiable {
    case overview
    case recent
    case favorites
    case playlists
    case downloads

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "资料库"
        case .recent: return "最近"
        case .favorites: return "我喜欢"
        case .playlists: return "歌单"
        case .downloads: return "下载"
        }
    }
}

private enum LocalTrackSort: String, CaseIterable, Identifiable {
    case title
    case artist
    case album
    case added

    var id: String { rawValue }

    var title: String {
        switch self {
        case .title: return "按标题"
        case .artist: return "按歌手"
        case .album: return "按专辑"
        case .added: return "按添加时间"
        }
    }
}

@MainActor
struct LibraryView: View {
    @Environment(AppModel.self) private var appModel
    @State private var section: LibrarySection = .overview
    @State private var showBatch = false
    @State private var downloadPage = 0
    @State private var showCreatePlaylist = false
    @State private var pendingDeletePlaylist: Playlist?
    @State private var localSearch = ""
    @State private var localSort: LocalTrackSort = .added
    @State private var navigationPath = NavigationPath()

    var body: some View {
        NavigationStack(path: $navigationPath) {
            VStack(spacing: 0) {
                if section != .overview {
                HStack {
                    Button { section = .overview } label: {
                        Label("资料库概览", systemImage: "chevron.left")
                    }.frame(minHeight: 44)
                    Spacer()
                    if section == .favorites || section == .recent {
                        Button("多选") { showBatch = true }.frame(minHeight: 44)
                    }
                }.padding(.horizontal, 20)
                Picker("资料库", selection: $section) {
                    ForEach(LibrarySection.allCases.filter { $0 != .overview }) { item in
                        Text(item.title).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityIdentifier("librarySectionPicker")
                }

                ScrollView {
                    Group {
                        switch section {
                        case .overview:
                            overviewContent
                        case .recent:
                            recentContent
                        case .favorites:
                            favoritesContent
                        case .playlists:
                            playlistsContent
                        case .downloads:
                            downloadsContent
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("资料库")
            .navigationDestination(for: UUID.self) { playlistID in
                PlaylistDetailView(playlistID: playlistID)
            }
            .toolbar {
                if section == .playlists || section == .overview {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            appModel.openPlaylistImport(targetPlaylist: nil)
                        } label: {
                            Label("导入歌单", systemImage: "square.and.arrow.down")
                        }
                        .accessibilityIdentifier("importPlaylistButton")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showCreatePlaylist = true
                        } label: {
                            Label("新建歌单", systemImage: "plus")
                        }
                        .accessibilityIdentifier("createPlaylistButton")
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { appModel.showPlaylistImport },
                set: { if !$0 { appModel.showPlaylistImport = false } }
            )) {
                PlaylistImportView(appModel: appModel, targetPlaylistID: appModel.playlistImportTarget)
                    .environment(appModel)
            }
            .onChange(of: appModel.pendingPlaylistReveal) { _, newValue in
                guard let newValue else { return }
                section = .playlists
                var path = NavigationPath()
                path.append(newValue)
                navigationPath = path
                appModel.pendingPlaylistReveal = nil
            }
            .sheet(isPresented: $showCreatePlaylist) {
                PlaylistEditorSheet(
                    title: "新建歌单",
                    initialName: "",
                    initialDetail: "",
                    onSave: { name, detail in
                        _ = appModel.createPlaylist(name: name, detail: detail)
                    }
                )
            }
            .sheet(isPresented: $showBatch) {
                BatchTrackActionsView(tracks: section == .favorites ? appModel.library.favoriteTracks : appModel.library.recentTracks)
                    .environment(appModel)
            }
            .alert(
                "删除歌单",
                isPresented: Binding(
                    get: { pendingDeletePlaylist != nil },
                    set: { if !$0 { pendingDeletePlaylist = nil } }
                ),
                presenting: pendingDeletePlaylist
            ) { playlist in
                Button("删除", role: .destructive) {
                    appModel.deletePlaylist(id: playlist.id)
                    pendingDeletePlaylist = nil
                }
                Button("取消", role: .cancel) {
                    pendingDeletePlaylist = nil
                }
            } message: { playlist in
                Text("确定删除歌单「\(playlist.name)」吗？此操作不可撤销。")
            }
        }
    }

    // MARK: - Recent / Favorites

    private var overviewContent: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("喜欢的声音，随身带走。")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                shortcut(.favorites, icon: "heart.fill", detail: "\(appModel.library.favoriteTracks.count) 首歌曲", identifier: "libraryFavorites")
                shortcut(.downloads, icon: "arrow.down.circle.fill", detail: "\(appModel.downloads.downloads.count) 首已保存", identifier: "libraryDownloads")
                shortcut(.recent, icon: "clock.arrow.circlepath", detail: "继续上次的旋律", identifier: "libraryRecent")
                shortcut(.playlists, icon: "music.note.list", detail: "\(appModel.library.playlists.count) 个歌单", identifier: "libraryPlaylists")
            }
            Button { appModel.openPlaylistImport() } label: {
                HStack(spacing: 14) {
                    Image(systemName: "square.and.arrow.down").font(.title2).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("把歌单带过来").font(.headline).foregroundStyle(Theme.textPrimary)
                        Text("网易云 / QQ 音乐 · 先核对，再导入").font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(Theme.textSecondary)
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
            }.buttonStyle(.plain).accessibilityIdentifier("libraryImportCard")
            HStack {
                Text("我的歌单").font(.title2.bold())
                Spacer()
                Button { showCreatePlaylist = true } label: { Label("新建", systemImage: "plus") }
                    .font(.subheadline).frame(minHeight: 44)
            }
            if appModel.library.playlists.isEmpty {
                EmptyStateView(icon: "music.note.list", title: "从第一张歌单开始", message: "创建歌单，或把其他平台的收藏带过来。", actionTitle: "新建歌单", action: { showCreatePlaylist = true })
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(appModel.library.playlists) { playlist in
                        NavigationLink(value: playlist.id) { PlaylistCard(playlist: playlist) }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(.horizontal, 20).padding(.top, 6)
    }

    private func shortcut(_ target: LibrarySection, icon: String, detail: String, identifier: String) -> some View {
        Button { section = target } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 6) {
                    Text(target == .downloads ? "离线音乐" : target.title).font(.subheadline.bold()).foregroundStyle(Theme.textPrimary)
                    Text(detail).font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
            }.padding(16).frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain).accessibilityIdentifier(identifier)
    }

    private var recentContent: some View {
        let tracks = appModel.library.recentTracks
        return Group {
            if tracks.isEmpty {
                EmptyStateView(
                    icon: "clock.arrow.circlepath",
                    title: "还没有最近播放",
                    message: "播放过的歌曲会显示在这里，最多保留 50 首。"
                )
                .padding(.top, 40)
            } else {
                VStack(spacing: 10) {
                    LibraryHeaderBar(
                        title: "最近播放",
                        subtitle: "\(tracks.count) 首 · 最多保留 50 首",
                        onPlayAll: { appModel.playAll(tracks) },
                        onDownloadAll: { appModel.downloadAll(tracks) }
                    )
                    TrackListCard(tracks: tracks) { track, index in
                        appModel.play(track: track, in: tracks)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
        }
    }

    private var favoritesContent: some View {
        let tracks = appModel.library.favoriteTracks
        return Group {
            if tracks.isEmpty {
                EmptyStateView(
                    icon: "heart",
                    title: "还没有喜欢的歌曲",
                    message: "在任意列表长按歌曲，选择「我喜欢」即可收藏。"
                )
                .padding(.top, 40)
            } else {
                VStack(spacing: 10) {
                    LibraryHeaderBar(
                        title: "我喜欢",
                        subtitle: "\(tracks.count) 首",
                        onPlayAll: { appModel.playAll(tracks) },
                        onDownloadAll: { appModel.downloadAll(tracks) }
                    )
                    TrackListCard(tracks: tracks) { track, _ in
                        appModel.play(track: track, in: tracks)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
        }
    }

    // MARK: - Playlists

    private var playlistsContent: some View {
        let playlists = appModel.library.playlists
        return Group {
            if playlists.isEmpty {
                EmptyStateView(
                    icon: "music.note.list",
                    title: "还没有歌单",
                    message: "点击右上角「+」创建歌单，或点击「导入歌单」从网易云 / QQ 音乐链接导入。",
                    actionTitle: "新建歌单",
                    action: { showCreatePlaylist = true }
                )
                .padding(.top, 40)
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(playlists) { playlist in
                        NavigationLink(value: playlist.id) {
                            PlaylistCard(playlist: playlist)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                appModel.playAll(playlist.tracks)
                            } label: {
                                Label("播放全部", systemImage: "play.fill")
                            }
                            .disabled(playlist.tracks.isEmpty)
                            Button {
                                appModel.downloadAll(playlist.tracks)
                            } label: {
                                Label("下载全部", systemImage: "arrow.down.circle")
                            }
                            .disabled(playlist.tracks.isEmpty)
                            Button(role: .destructive) {
                                pendingDeletePlaylist = playlist
                            } label: {
                                Label("删除歌单", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
        }
    }

    // MARK: - Downloads

    private var downloadsContent: some View {
        let downloads = appModel.downloads
        let activeJobs = downloads.jobs.filter { $0.isActive || $0.state == .failed }
        let localTracks = filteredLocalTracks(downloads.downloads)
        return VStack(spacing: 16) {
            Picker("离线音乐", selection: $downloadPage) {
                Text("已保存").tag(0)
                Text("下载任务 (\(activeJobs.count))").tag(1)
            }.pickerStyle(.segmented).padding(.horizontal, 16)
            if downloadPage == 1 && !activeJobs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("下载队列")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(activeJobs.enumerated()), id: \.element.id) { index, job in
                            DownloadJobRow(job: job)
                            if index < activeJobs.count - 1 {
                                Divider().padding(.leading, 16)
                            }
                        }
                    }
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }

            if downloadPage == 1 && activeJobs.isEmpty {
                EmptyStateView(icon: "checkmark.circle", title: "没有待处理的下载", message: "歌曲下载完成后会出现在「已保存」。")
            } else if downloadPage == 0 && downloads.downloads.isEmpty {
                EmptyStateView(
                    icon: "arrow.down.circle",
                    title: "还没有下载的歌曲",
                    message: "在歌曲菜单中选择「下载」即可离线播放。"
                )
                .padding(.top, 32)
            } else if downloadPage == 0 && !downloads.downloads.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("本地音乐")
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 4)
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(Theme.textSecondary)
                            TextField("搜索本地音乐", text: $localSearch)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .accessibilityIdentifier("localMusicSearchField")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Menu {
                            Picker("排序", selection: $localSort) {
                                ForEach(LocalTrackSort.allCases) { sort in
                                    Text(sort.title).tag(sort)
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .frame(width: 40, height: 38)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .accessibilityLabel("排序方式")
                        .accessibilityIdentifier("localMusicSortMenu")
                    }
                    .padding(.horizontal, 16)

                    if localTracks.isEmpty {
                        EmptyStateView(
                            icon: "magnifyingglass",
                            title: "没有匹配的本地歌曲",
                            message: "换个关键词或排序方式试试。"
                        )
                        .padding(.top, 16)
                    } else {
                        TrackListCard(tracks: localTracks) { track, _ in
                            appModel.play(track: track, in: localTracks)
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
    }

    private func filteredLocalTracks(_ items: [DownloadedTrack]) -> [Track] {
        let query = localSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered: [(DownloadedTrack, Track)]
        if query.isEmpty {
            filtered = items.map { ($0, $0.track) }
        } else {
            filtered = items.compactMap { item in
                let track = item.track
                let haystack = [track.title, track.artist, track.album ?? ""].joined(separator: " ").lowercased()
                return haystack.contains(query) ? (item, track) : nil
            }
        }
        let sorted: [(DownloadedTrack, Track)]
        switch localSort {
        case .title:
            sorted = filtered.sorted { $0.1.title.localizedStandardCompare($1.1.title) == .orderedAscending }
        case .artist:
            sorted = filtered.sorted { $0.1.artist.localizedStandardCompare($1.1.artist) == .orderedAscending }
        case .album:
            sorted = filtered.sorted {
                ($0.1.album ?? "").localizedStandardCompare($1.1.album ?? "") == .orderedAscending
            }
        case .added:
            sorted = filtered.sorted { $0.0.downloadedAt > $1.0.downloadedAt }
        }
        return sorted.map { $0.1 }
    }
}

// MARK: - Shared pieces

@MainActor
private struct LibraryHeaderBar: View {
    let title: String
    let subtitle: String
    let onPlayAll: () -> Void
    let onDownloadAll: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button(action: onPlayAll) {
                Label("播放全部", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .controlSize(.small)
            Button(action: onDownloadAll) {
                Image(systemName: "arrow.down.circle")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("下载全部")
        }
        .padding(.horizontal, 4)
    }
}

@MainActor
private struct TrackListCard: View {
    let tracks: [Track]
    let onPlay: (Track, Int) -> Void

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                TrackRow(track: track, onPlay: { onPlay(track, index) })
                if index < tracks.count - 1 {
                    Divider().padding(.leading, 16)
                }
            }
        }
        .padding(.horizontal, 6)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

@MainActor
private struct PlaylistCard: View {
    let playlist: Playlist

    var body: some View {
        HStack(spacing: 12) {
            RemoteCover(urlString: playlist.coverURL ?? playlist.tracks.first?.coverURL, size: 60)
            VStack(alignment: .leading, spacing: 5) {
                Text(playlist.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if let detail = playlist.detail?.nilIfEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Text("\(playlist.tracks.count) 首歌曲")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

@MainActor
private struct DownloadJobRow: View {
    let job: DownloadJob
    @Environment(AppModel.self) private var appModel

    private var stateText: String {
        switch job.state {
        case .queued: return "排队中"
        case .resolving: return "正在获取音频地址…"
        case .downloading:
            if let percent = job.percent {
                return String(format: "下载中 %.0f%%", percent)
            }
            return "下载中"
        case .completed: return "已完成"
        case .failed: return "下载失败"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RemoteCover(urlString: job.track.coverURL, size: 44)
            VStack(alignment: .leading, spacing: 5) {
                Text(job.track.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                if job.state == .downloading {
                    ProgressView(value: min(100, max(0, job.percent ?? 0)), total: 100)
                        .tint(Theme.accent)
                }
                Text(stateText)
                    .font(.caption)
                    .foregroundStyle(job.state == .failed ? Color.red : Theme.textSecondary)
                if let error = job.error, job.state == .failed {
                    Text(error)
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                if job.state == .failed {
                    Button("重试") {
                        appModel.downloads.retry(job.id)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button {
                    appModel.downloads.cancel(job.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(job.state == .failed ? "移除任务" : "取消下载")
            }
        }
        .padding(12)
    }
}

// MARK: - Playlist editor

@MainActor
private struct PlaylistEditorSheet: View {
    let title: String
    let initialName: String
    let initialDetail: String
    let onSave: (String, String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var detail: String

    init(title: String, initialName: String, initialDetail: String, onSave: @escaping (String, String) -> Void) {
        self.title = title
        self.initialName = initialName
        self.initialDetail = initialDetail
        self.onSave = onSave
        _name = State(initialValue: initialName)
        _detail = State(initialValue: initialDetail)
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("歌单名称", text: $name)
                        .accessibilityIdentifier("playlistNameField")
                }
                Section("描述（可选）") {
                    TextField("写点简介…", text: $detail, axis: .vertical)
                        .lineLimit(3...6)
                        .accessibilityIdentifier("playlistDetailField")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(trimmedName, detail)
                        dismiss()
                    }
                    .disabled(trimmedName.isEmpty)
                    .accessibilityIdentifier("playlistSaveButton")
                }
            }
        }
    }
}

// MARK: - Playlist detail

@MainActor
private struct PlaylistDetailView: View {
    let playlistID: UUID

    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    @State private var showEdit = false
    @State private var showAddTracks = false
    @State private var showBatchActions = false
    @State private var showDeleteConfirm = false
    @State private var pendingRemoveTrack: Track?
    @State private var editMode: EditMode = .inactive

    private var playlist: Playlist? {
        appModel.library.playlists.first(where: { $0.id == playlistID })
    }

    var body: some View {
        Group {
            if let playlist {
                content(playlist)
            } else {
                EmptyStateView(
                    icon: "music.note.list",
                    title: "歌单不存在",
                    message: "该歌单可能已被删除。"
                )
            }
        }
        .background(Theme.groupedBackground.ignoresSafeArea())
        .navigationTitle(playlist?.name ?? "歌单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let playlist {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode == .active ? "完成排序" : "排序") {
                        withAnimation {
                            editMode = editMode == .active ? .inactive : .active
                        }
                    }
                    .disabled(playlist.tracks.count < 2)
                    .accessibilityIdentifier("playlistSortButton")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showBatchActions = true } label: {
                            Label("多选管理", systemImage: "checklist")
                        }
                        Button {
                            showEdit = true
                        } label: {
                            Label("编辑信息", systemImage: "pencil")
                        }
                        Button {
                            showAddTracks = true
                        } label: {
                            Label("添加歌曲", systemImage: "plus.circle")
                        }
                        Button {
                            appModel.openPlaylistImport(targetPlaylist: playlistID)
                        } label: {
                            Label("导入到本歌单", systemImage: "square.and.arrow.down")
                        }
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Label("删除歌单", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("playlistMoreMenu")
                }
            }
        }
        .sheet(isPresented: $showEdit) {
            if let playlist {
                PlaylistEditorSheet(
                    title: "编辑歌单",
                    initialName: playlist.name,
                    initialDetail: playlist.detail ?? "",
                    onSave: { name, detail in
                        appModel.updatePlaylist(id: playlistID, name: name, detail: detail)
                    }
                )
            }
        }
        .sheet(isPresented: $showAddTracks) {
            PlaylistTrackPickerSheet(playlistID: playlistID)
                .environment(appModel)
        }
        .sheet(isPresented: $showBatchActions) {
            if let playlist { BatchTrackActionsView(tracks: playlist.tracks).environment(appModel) }
        }
        .alert("删除歌单", isPresented: $showDeleteConfirm) {
            Button("删除", role: .destructive) {
                appModel.deletePlaylist(id: playlistID)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("确定删除歌单「\(playlist?.name ?? "")」吗？此操作不可撤销。")
        }
        .alert(
            "移除歌曲",
            isPresented: Binding(
                get: { pendingRemoveTrack != nil },
                set: { if !$0 { pendingRemoveTrack = nil } }
            ),
            presenting: pendingRemoveTrack
        ) { track in
            Button("移除", role: .destructive) {
                appModel.removeTrack(track.id, fromPlaylist: playlistID)
                pendingRemoveTrack = nil
            }
            Button("取消", role: .cancel) {
                pendingRemoveTrack = nil
            }
        } message: { track in
            Text("从歌单中移除「\(track.title)」？")
        }
    }

    @ViewBuilder
    private func content(_ playlist: Playlist) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        RemoteCover(urlString: playlist.coverURL ?? playlist.tracks.first?.coverURL, size: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(playlist.name)
                                .font(.headline)
                                .foregroundStyle(Theme.textPrimary)
                            if let detail = playlist.detail?.nilIfEmpty {
                                Text(detail)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Text("\(playlist.tracks.count) 首歌曲")
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    HStack(spacing: 10) {
                        Button {
                            appModel.playAll(playlist.tracks)
                        } label: {
                            Label("播放全部", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .disabled(playlist.tracks.isEmpty)

                        Button {
                            appModel.downloadAll(playlist.tracks)
                        } label: {
                            Label("下载全部", systemImage: "arrow.down.circle")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(playlist.tracks.isEmpty)
                    }
                    Button {
                        showAddTracks = true
                    } label: {
                        Label("添加歌曲", systemImage: "plus.circle")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                }
                .padding(.vertical, 4)
            }

            Section {
                if playlist.tracks.isEmpty {
                    EmptyStateView(
                        icon: "music.note",
                        title: "歌单还是空的",
                        message: "点击「添加歌曲」从最近播放、我喜欢或已下载的歌曲中选择，也可以在右上角菜单选择「导入到本歌单」。"
                    )
                } else {
                    ForEach(Array(playlist.tracks.enumerated()), id: \.element.id) { index, track in
                        TrackRow(
                            track: track,
                            index: index + 1,
                            subtitle: track.album?.nilIfEmpty,
                            onPlay: { appModel.play(track: track, in: playlist.tracks) }
                        )
                        .listRowInsets(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingRemoveTrack = track
                            } label: {
                                Label("移除", systemImage: "trash")
                            }
                        }
                        .contextMenu {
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
                                Label(
                                    appModel.isFavorite(track.id) ? "取消喜欢" : "我喜欢",
                                    systemImage: appModel.isFavorite(track.id) ? "heart.slash" : "heart"
                                )
                            }
                            Button {
                                appModel.download(track)
                            } label: {
                                Label(
                                    appModel.downloads.isDownloaded(track.id) ? "已下载" : "下载",
                                    systemImage: "arrow.down.circle"
                                )
                            }
                            .disabled(appModel.downloads.isDownloaded(track.id) || appModel.downloads.hasActiveJob(track.id))
                            Divider()
                            Button(role: .destructive) {
                                pendingRemoveTrack = track
                            } label: {
                                Label("从歌单移除", systemImage: "minus.circle")
                            }
                        }
                    }
                    .onMove { offsets, destination in
                        appModel.moveTracks(inPlaylist: playlistID, fromOffsets: offsets, toOffset: destination)
                    }
                }
            } header: {
                HStack {
                    Text("歌曲")
                    Spacer()
                    if playlist.tracks.count > 1 {
                        Text(editMode == .active ? "拖动右侧手柄调整顺序" : "点击左上角「排序」可拖动调整顺序")
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, $editMode)
        .onChange(of: showAddTracks) { _, isPresented in
            if isPresented {
                editMode = .inactive
            }
        }
        .padding(.bottom, appModel.player.currentTrack != nil ? 76 : 0)
    }
}

// MARK: - Add tracks to playlist

@MainActor
private struct PlaylistTrackPickerSheet: View {
    let playlistID: UUID

    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var existingIDs: Set<String> {
        Set(
            appModel.library.playlists
                .first(where: { $0.id == playlistID })?
                .tracks.map(\.id) ?? []
        )
    }

    private var candidates: [Track] {
        var seen = Set<String>()
        var result: [Track] = []
        let sources = appModel.library.recentTracks
            + appModel.library.favoriteTracks
            + appModel.downloads.downloads.map(\.track)
            + appModel.library.playlists.flatMap(\.tracks)
        for track in sources where seen.insert(track.id).inserted {
            result.append(track)
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !trimmed.isEmpty {
            result = result.filter { track in
                let haystack = "\(track.title) \(track.artist)".lowercased()
                return haystack.contains(trimmed)
            }
        }
        let existing = existingIDs
        return result.filter { !existing.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Theme.textSecondary)
                    TextField("搜索歌曲或歌手", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("playlistPickerSearchField")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Theme.secondaryBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if candidates.isEmpty {
                    EmptyStateView(
                        icon: "plus.circle",
                        title: "没有可添加的歌曲",
                        message: "先在发现、搜索或下载中收藏/播放歌曲，或换个关键词。"
                    )
                    .padding(.top, 32)
                    Spacer()
                } else {
                    List(candidates) { track in
                        HStack(spacing: 12) {
                            RemoteCover(urlString: track.coverURL, size: 44)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(track.title)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineLimit(1)
                                Text(track.artist.isEmpty ? "未知歌手" : track.artist)
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Button {
                                appModel.addTrack(track, toPlaylist: playlistID)
                            } label: {
                                Image(systemName: "plus.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("添加 \(track.title)")
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("添加歌曲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("playlistPickerDoneButton")
                }
            }
        }
    }
}
