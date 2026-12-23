import SwiftUI

extension Track {
    var usesUploaderIdentity: Bool {
        ["recommend", "search", "ranking", "music-center"].contains(source ?? "")
    }

    var displayArtist: String {
        if usesUploaderIdentity {
            let name = uploaderName?.nilIfEmpty ?? artist.nilIfEmpty
            return name.map { "UP \($0)" } ?? "UP 主未知"
        }
        return artist.nilIfEmpty ?? "未知歌手"
    }

    var sourceTitle: String {
        switch source {
        case "recommend": return "B 站原生推荐"
        case "music-center": return "B 站音乐中心"
        case "ranking": return "B 站音乐区排行"
        case "search": return "B 站搜索"
        case "netease": return "网易云歌单 · B 站匹配音源"
        case "qq": return "QQ 音乐歌单 · B 站匹配音源"
        default: return isLocal ? "本机音频" : "Bilibili"
        }
    }
}

@MainActor
struct TrackSourceView: View {
    let track: Track
    @Environment(AppModel.self) private var appModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        RemoteCover(urlString: track.coverURL, size: 64)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(track.title).font(.headline)
                            Text(track.displayArtist).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 8)
                }
                Section("音源信息") {
                    detail("来源", track.sourceTitle)
                    detail("原视频标题", track.videoTitle ?? track.title)
                    detail("上传者", track.uploaderName ?? (track.usesUploaderIdentity ? track.artist : "未记录"))
                    if let bvid = track.bvid { detail("BV 号", bvid) }
                    if track.duration > 0 { detail("时长", Formatters.duration(track.duration)) }
                    if let format = track.audioFormat { detail("音频格式", format.uppercased()) }
                    detail("离线状态", appModel.downloads.isDownloaded(track.id) ? "已保存到本机" : "尚未离线保存")
                }
                if track.usesUploaderIdentity {
                    Section {
                        Text("UP 主是视频上传者，不一定是歌曲演唱者。此处保留平台原始署名与视频标题。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let bvid = track.bvid, !bvid.isEmpty {
                    Button { appModel.openInBilibili(bvid: bvid) } label: {
                        Label("打开 B 站原视频", systemImage: "arrow.up.right.square")
                    }
                }
            }
            .navigationTitle("歌曲与音源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline).textSelection(.enabled)
        }.padding(.vertical, 3)
    }
}
