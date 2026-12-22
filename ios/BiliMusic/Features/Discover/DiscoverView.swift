import SwiftUI

@MainActor
struct DiscoverView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        let vm = appModel.discover
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    header(vm)
                    Picker(
                        "榜单",
                        selection: Binding(
                            get: { vm.section },
                            set: { vm.select(section: $0) }
                        )
                    ) {
                        ForEach(DiscoverSection.allCases) { section in
                            Text(section.title).tag(section)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    if vm.section == .ranking {
                        Picker(
                            "分类",
                            selection: Binding(
                                get: { vm.rankingSource },
                                set: { vm.selectRanking($0) }
                            )
                        ) {
                            ForEach(MusicRankingSource.allCases) { source in
                                Text(source.title).tag(source)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16)
                    }

                    content(vm)
                }
                .padding(.top, 8)
                .padding(.bottom, appModel.player.currentTrack != nil ? 102 : 28)
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("发现")
            .task {
                vm.loadIfNeeded()
            }
        }
    }

    private func header(_ vm: DiscoverViewModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("BiliMusic")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(vm.section.title + (vm.section == .ranking ? " · \(vm.rankingSource.title)" : ""))
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.92))
                }
                Spacer(minLength: 0)
                Button {
                    appModel.openLogin()
                } label: {
                    if appModel.auth.isLoggedIn {
                        RemoteCover(urlString: appModel.auth.avatarURL, size: 42, cornerRadius: 21)
                            .overlay(
                                RoundedRectangle(cornerRadius: 21, style: .continuous)
                                    .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                            )
                    } else {
                        HStack(spacing: 5) {
                            Image(systemName: "person.crop.circle")
                            Text("登录")
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.white.opacity(0.2), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("discoverLoginButton")
            }
            if !vm.tracks.isEmpty {
                HStack(spacing: 10) {
                    Button {
                        appModel.playAll(vm.tracks)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accentPink)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        appModel.downloadAll(vm.tracks)
                    } label: {
                        Label("下载全部", systemImage: "arrow.down.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if vm.section == .recommended {
                        Button {
                            vm.refreshRecommended()
                        } label: {
                            Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.white.opacity(0.18), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.isLoading)
                        .accessibilityIdentifier("discoverRefreshButton")
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func content(_ vm: DiscoverViewModel) -> some View {
        if vm.isLoading && vm.tracks.isEmpty {
            LoadingStateView(message: vm.section == .recommended ? "正在加载推荐…" : "正在加载榜单…")
        } else if let error = vm.errorMessage, vm.tracks.isEmpty {
            ErrorStateView(message: error, retry: { vm.retry() })
        } else if vm.tracks.isEmpty {
            EmptyStateView(
                icon: "music.note.list",
                title: "暂无歌曲",
                message: vm.section == .recommended ? "稍后再试或换一批推荐。" : "稍后再试或切换其他榜单。",
                actionTitle: vm.section == .recommended ? "换一批" : "刷新",
                action: {
                    if vm.section == .recommended {
                        vm.refreshRecommended()
                    } else {
                        vm.retry()
                    }
                }
            )
        } else {
            VStack(spacing: 10) {
                if vm.isCached {
                    HStack(spacing: 6) {
                        Image(systemName: "clock.arrow.circlepath")
                        Text(vm.cacheDateText.map { "当前显示缓存内容（\($0)）" } ?? "当前显示缓存内容")
                        Spacer()
                        if vm.isLoading {
                            Text("正在刷新…")
                        } else {
                            Text("网络不可用")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 16)
                }
                LazyVStack(spacing: 0) {
                    ForEach(Array(vm.tracks.enumerated()), id: \.element.id) { index, track in
                        TrackRow(
                            track: track,
                            index: index + 1,
                            subtitle: subtitle(for: track),
                            onPlay: { appModel.play(track: track, in: vm.tracks) }
                        )
                        if index < vm.tracks.count - 1 {
                            Divider()
                                .padding(.leading, 74)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 16)
            }
        }
    }

    private func subtitle(for track: Track) -> String? {
        var parts: [String] = []
        let uploader = (track.uploaderName ?? track.artist).trimmingCharacters(in: .whitespacesAndNewlines)
        if !uploader.isEmpty, uploader != "未知歌手" {
            parts.append(uploader)
        }
        if let bvid = track.bvid?.trimmingCharacters(in: .whitespacesAndNewlines), !bvid.isEmpty {
            parts.append(bvid)
        }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        return track.album?.nilIfEmpty
    }
}
