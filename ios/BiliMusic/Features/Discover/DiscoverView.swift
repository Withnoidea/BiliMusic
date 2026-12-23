import SwiftUI

@MainActor
struct DiscoverView: View {
    @Environment(AppModel.self) private var appModel
    @State private var showCharts = false

    var body: some View {
        let vm = appModel.discover
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    header(vm)
                    Picker("发现内容", selection: $showCharts) {
                        Text("为你推荐").tag(false)
                        Text("音乐榜单").tag(true)
                    }.pickerStyle(.segmented).padding(.horizontal, 20)
                        .accessibilityIdentifier("discoverModePicker")
                        .onChange(of: showCharts) { _, value in
                            vm.select(section: value ? .comprehensive : .recommended)
                        }
                    if showCharts {
                    Picker(
                        "榜单",
                        selection: Binding(
                            get: { vm.section },
                            set: { vm.select(section: $0) }
                        )
                    ) {
                        ForEach(DiscoverSection.allCases.filter { $0 != .recommended }) { section in
                            Text(section.title).tag(section)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    }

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
                .padding(.bottom, 24)
            }
            .background(Theme.groupedBackground.ignoresSafeArea())
            .navigationTitle("发现")
            .task {
                vm.loadIfNeeded()
            }
        }
    }

    private func header(_ vm: DiscoverViewModel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("喜欢的声音，随身带走。").font(.headline).foregroundStyle(Theme.textPrimary)
                    Text(vm.section == .recommended ? "B 站原生推荐 · 音乐中心精选" : "B 站榜单 · 保留原始音源")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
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
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Theme.accent.opacity(0.1), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("discoverLoginButton")
            }
            if let track = vm.tracks.first {
                Button { appModel.play(track: track, in: vm.tracks) } label: {
                    ZStack(alignment: .bottomLeading) {
                        GeometryReader { geometry in
                            RemoteCover(urlString: track.coverURL, size: geometry.size.width, cornerRadius: 20)
                        }.frame(height: 190).clipped()
                        LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("此刻，听点喜欢的").font(.caption).foregroundStyle(.white.opacity(0.85))
                            Text(track.title).font(.title2.bold()).lineLimit(2).foregroundStyle(.white)
                            HStack { Text(track.displayArtist).font(.caption); Spacer(); Image(systemName: "play.circle.fill").font(.title) }
                                .foregroundStyle(.white)
                        }.padding(18)
                    }.frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 20))
                }.buttonStyle(.plain).accessibilityLabel("播放精选：\(track.title)")
            }
            if !vm.tracks.isEmpty {
                ViewThatFits(in: .horizontal) {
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
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Theme.accent.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    if vm.section == .recommended {
                        Button {
                            vm.refreshRecommended()
                        } label: {
                            Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Theme.accent.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.isLoading)
                        .accessibilityIdentifier("discoverRefreshButton")
                    }
                }
                .padding(.top, 4)
                Button { appModel.playAll(vm.tracks) } label: { Label("播放全部", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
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
                            Text("已保存的推荐")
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
