import SwiftUI

@MainActor
struct BatchTrackActionsView: View {
    let tracks: [Track]
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []

    private var selectedTracks: [Track] { tracks.filter { selected.contains($0.id) } }

    var body: some View {
        NavigationStack {
            List(selection: $selected) {
                ForEach(tracks) { track in
                    HStack(spacing: 12) {
                        RemoteCover(urlString: track.coverURL, size: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(track.title).font(.subheadline)
                            Text(track.displayArtist).font(.caption).foregroundStyle(.secondary)
                        }
                    }.tag(track.id)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("已选择 \(selected.count) 首")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selected.count == tracks.count ? "全不选" : "全选") {
                        selected = selected.count == tracks.count ? [] : Set(tracks.map(\.id))
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 14) {
                    Button { appModel.downloadAll(selectedTracks) } label: {
                        Label("下载所选", systemImage: "arrow.down.circle").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.borderedProminent)
                    Menu {
                        ForEach(appModel.library.playlists) { playlist in
                            Button(playlist.name) {
                                let added = appModel.importAppendTracks(selectedTracks, toPlaylist: playlist.id)
                                appModel.showToast("已加入 \(added) 首歌曲")
                            }
                        }
                        if appModel.library.playlists.isEmpty { Text("请先新建歌单") }
                    } label: {
                        Label("加入歌单", systemImage: "text.badge.plus").frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.bordered)
                }.disabled(selected.isEmpty).padding().background(.bar)
            }
        }.tint(Theme.accent)
    }
}
