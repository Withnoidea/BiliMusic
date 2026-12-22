import Foundation
import SwiftUI

@MainActor
struct SettingsView: View {
    @Environment(AppModel.self) private var appModel
    @State private var showClearCacheConfirm = false

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("播放音质", selection: Binding(
                        get: { appModel.settings.playQuality },
                        set: { value in appModel.updateSettings { $0.playQuality = value } }
                    )) {
                        ForEach(AudioQuality.allCases) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                    .accessibilityIdentifier("settingsPlayQuality")

                    Picker("下载音质", selection: Binding(
                        get: { appModel.settings.downloadQuality },
                        set: { value in appModel.updateSettings { $0.downloadQuality = value } }
                    )) {
                        ForEach(AudioQuality.allCases) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                    .accessibilityIdentifier("settingsDownloadQuality")
                } header: {
                    Text("音质")
                } footer: {
                    Text("「无损」会优先选择 FLAC / 30251 音源；若音源未提供无损，会自动回退到普通流并在播放页标注。下载音质对新加入队列的任务生效。")
                }

                Section {
                    Picker("外观主题", selection: Binding(
                        get: { appModel.settings.theme },
                        set: { value in appModel.updateSettings { $0.theme = value } }
                    )) {
                        ForEach(AppTheme.allCases) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settingsTheme")
                } header: {
                    Text("外观")
                }

                Section {
                    Toggle("全屏播放页显示歌词", isOn: Binding(
                        get: { appModel.settings.showLyrics },
                        set: { value in appModel.updateSettings { $0.showLyrics = value } }
                    ))
                    .accessibilityIdentifier("settingsShowLyrics")

                    if appModel.settings.showLyrics {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("歌词字号")
                                Spacer()
                                Text("\(Int(appModel.settings.lyricFontSize)) pt")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Slider(
                                value: Binding(
                                    get: { appModel.settings.lyricFontSize },
                                    set: { value in appModel.updateSettings { $0.lyricFontSize = value.rounded() } }
                                ),
                                in: 16...34,
                                step: 1
                            )
                            .tint(Theme.accent)
                            .accessibilityIdentifier("settingsLyricFontSize")
                        }

                        Picker("歌词对齐", selection: Binding(
                            get: { appModel.settings.lyricAlignment },
                            set: { value in appModel.updateSettings { $0.lyricAlignment = value } }
                        )) {
                            ForEach(LyricAlignment.allCases) { alignment in
                                Text(alignment.title).tag(alignment)
                            }
                        }
                        .pickerStyle(.segmented)
                        .accessibilityIdentifier("settingsLyricAlignment")
                    }
                } header: {
                    Text("歌词")
                } footer: {
                    Text("全屏播放页可上下调整歌词偏移（±30 秒，0.5 秒步进），也可手动搜索并切换歌词源。")
                }

                Section {
                    Toggle("自动续播下一首", isOn: Binding(
                        get: { appModel.settings.autoPlay },
                        set: { value in appModel.updateSettings { $0.autoPlay = value } }
                    ))
                    .accessibilityIdentifier("settingsAutoPlay")
                } header: {
                    Text("播放")
                } footer: {
                    Text("关闭后，当前歌曲播完会停在队尾，需要手动点下一首。")
                }

                Section {
                    Button(role: .destructive) {
                        showClearCacheConfirm = true
                    } label: {
                        Label("清除缓存", systemImage: "trash")
                    }
                    .accessibilityIdentifier("settingsClearCache")
                } header: {
                    Text("存储")
                } footer: {
                    Text("清除榜单缓存、封面与歌词缓存，不影响已下载的歌曲、歌单与设置。")
                }

                Section {
                    LabeledContent("版本", value: appVersion)
                    LabeledContent("Bundle ID", value: Bundle.main.bundleIdentifier ?? "com.example.bilimusic")
                    Link(destination: URL(string: "https://github.com/Withnoidea/BiliMusic")!) {
                        LabeledContent("开源仓库", value: "GitHub")
                    }
                } header: {
                    Text("关于")
                } footer: {
                    Text("BiliMusic 不收集任何个人数据，不含第三方统计 SDK，不申请通知、位置或通讯录权限。所有歌单、设置与下载文件仅保存在本机；歌曲音频与歌词来自哔哩哔哩、QQ 音乐歌词与 LRCLIB 的公开接口。")
                }
            }
            .navigationTitle("设置")
            .confirmationDialog("确定清除缓存？", isPresented: $showClearCacheConfirm, titleVisibility: .visible) {
                Button("清除缓存", role: .destructive) {
                    appModel.clearCache()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将清除榜单缓存、封面缓存与歌词缓存，不影响已下载的歌曲与本地数据。")
            }
        }
    }
}
