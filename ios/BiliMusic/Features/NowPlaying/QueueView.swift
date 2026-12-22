import SwiftUI

@MainActor
struct QueueView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive

    var body: some View {
        NavigationStack {
            Group {
                if appModel.player.queue.isEmpty {
                    EmptyStateView(
                        icon: "list.bullet",
                        title: "播放队列为空",
                        message: "在歌曲菜单中选择“加入播放队列”或“下一首播放”。"
                    )
                } else {
                    List {
                        Section {
                            ForEach(Array(appModel.player.queue.enumerated()), id: \.element.id) { _, track in
                                HStack(spacing: 10) {
                                    RemoteCover(urlString: track.coverURL, size: 42, cornerRadius: 8)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(track.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                        Text(track.artist.isEmpty ? "未知歌手" : track.artist)
                                            .font(.caption)
                                            .foregroundStyle(Theme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if track.id == appModel.player.currentTrack?.id {
                                        Image(systemName: "waveform")
                                            .foregroundStyle(Theme.accentPink)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    dismiss()
                                    appModel.play(track: track, in: appModel.player.queue)
                                }
                            }
                            .onDelete { offsets in
                                let ids = offsets.map { appModel.player.queue[$0].id }
                                for id in ids {
                                    appModel.player.removeFromQueue(trackID: id)
                                }
                            }
                            .onMove { offsets, destination in
                                appModel.player.moveQueue(fromOffsets: offsets, toOffset: destination)
                            }
                        } footer: {
                            Text("随机播放模式下，拖动排序不会改变已生成的随机顺序。")
                        }
                    }
                    .environment(\.editMode, $editMode)
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("播放队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode == .active ? "完成排序" : "排序") {
                        withAnimation {
                            editMode = editMode == .active ? .inactive : .active
                        }
                    }
                    .disabled(appModel.player.queue.count < 2)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) {
                        appModel.player.clearQueue()
                        dismiss()
                    }
                    .disabled(appModel.player.queue.isEmpty)
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
        }
    }
}
