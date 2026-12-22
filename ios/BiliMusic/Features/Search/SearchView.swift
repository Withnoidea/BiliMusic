import SwiftUI

@MainActor
struct SearchView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        let vm = appModel.search
        NavigationStack {
            VStack(spacing: 0) {
                Picker(
                    "搜索类型",
                    selection: Binding(
                        get: { vm.kind },
                        set: { vm.setKind($0) }
                    )
                ) {
                    ForEach(SearchKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 8)

                content(vm)
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("搜索")
            .searchable(
                text: Binding(
                    get: { vm.query },
                    set: { vm.setQuery($0) }
                ),
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索歌曲、视频或 UP 主"
            )
        }
    }

    @ViewBuilder
    private func content(_ vm: SearchViewModel) -> some View {
        let keyword = vm.query.trimmingCharacters(in: .whitespacesAndNewlines)
        Group {
            if keyword.isEmpty {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: "搜索音乐",
                    message: "输入关键词，搜索 B 站歌曲、视频或 UP 主。"
                )
            } else if vm.isLoading && vm.videos.isEmpty && vm.users.isEmpty {
                LoadingStateView(message: "正在搜索…")
            } else if let error = vm.errorMessage, vm.videos.isEmpty, vm.users.isEmpty {
                ErrorStateView(message: error, retry: { vm.retry() })
            } else {
                resultsList(vm)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func resultsList(_ vm: SearchViewModel) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if vm.kind != .users {
                    if vm.videos.isEmpty {
                        EmptyStateView(
                            icon: "music.note",
                            title: "没有找到歌曲",
                            message: "换个关键词试试。"
                        )
                    } else {
                        ForEach(Array(vm.videos.enumerated()), id: \.element.id) { index, track in
                            TrackRow(
                                track: track,
                                subtitle: videoSubtitle(track),
                                onPlay: { appModel.play(track: track, in: vm.videos) }
                            )
                            .onAppear {
                                vm.loadMoreVideosIfNeeded(currentID: track.id)
                            }
                            if index < vm.videos.count - 1 {
                                Divider()
                                    .padding(.leading, 74)
                            }
                        }
                    }
                } else {
                    if vm.users.isEmpty {
                        EmptyStateView(
                            icon: "person.2",
                            title: "没有找到 UP 主",
                            message: "换个关键词试试。"
                        )
                    } else {
                        ForEach(vm.users) { user in
                            UserRow(user: user)
                                .onAppear {
                                    vm.loadMoreUsersIfNeeded(currentID: user.id)
                                }
                            Divider()
                                .padding(.leading, 72)
                        }
                    }
                }

                if vm.isLoadingMore {
                    ProgressView()
                        .padding(.vertical, 16)
                } else if let error = vm.errorMessage,
                          !(vm.kind != .users ? vm.videos.isEmpty : vm.users.isEmpty) {
                    Button("加载更多失败，点击重试") {
                        vm.loadMore()
                    }
                    .font(.footnote)
                    .padding(.vertical, 14)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, appModel.player.currentTrack != nil ? 102 : 24)
        }
    }

    private func videoSubtitle(_ track: Track) -> String? {
        var parts: [String] = []
        let uploader = (track.uploaderName ?? track.artist).trimmingCharacters(in: .whitespacesAndNewlines)
        if !uploader.isEmpty, uploader != "未知歌手" {
            parts.append(uploader)
        }
        if let bvid = track.bvid?.trimmingCharacters(in: .whitespacesAndNewlines), !bvid.isEmpty {
            parts.append(bvid)
        } else if let aid = track.aid?.trimmingCharacters(in: .whitespacesAndNewlines), !aid.isEmpty {
            parts.append("av\(aid)")
        }
        if let playCount = track.playCount, playCount > 0 {
            parts.append("播放 \(Formatters.compactCount(playCount))")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

@MainActor
private struct UserRow: View {
    let user: UserSummary
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Button {
            appModel.openUserSpace(mid: user.id)
        } label: {
            HStack(spacing: 12) {
                RemoteCover(urlString: user.avatarURL, size: 48, cornerRadius: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(user.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text("粉丝 \(Formatters.compactCount(user.fans)) · 视频 \(Formatters.compactCount(user.videoCount)) · Lv.\(user.level)")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    if !user.sign.isEmpty {
                        Text(user.sign)
                            .font(.caption2)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
