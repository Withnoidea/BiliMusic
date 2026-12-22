import Foundation
import SwiftUI

@MainActor
struct SettingsView: View {
    @Environment(AppModel.self) private var appModel
    @State private var showClearCacheConfirm = false
    @State private var showDiagnostics = false
    @State private var showLogoutConfirm = false

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        if appModel.auth.isLoggedIn {
                            RemoteCover(urlString: appModel.auth.avatarURL, size: 46, cornerRadius: 23)
                        } else {
                            Image(systemName: "person.crop.circle.fill")
                                .font(.system(size: 42))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(appModel.auth.statusTitle)
                                .font(.body.weight(.medium))
                            if appModel.auth.isLoggedIn, let uid = appModel.auth.uid, !uid.isEmpty {
                                Text("UID \(uid)")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            } else {
                                Text("扫码登录 B 站账号")
                                    .font(.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        Spacer(minLength: 8)
                        if appModel.auth.isLoggedIn {
                            Button("退出登录", role: .destructive) {
                                showLogoutConfirm = true
                            }
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("settingsLogoutButton")
                        } else {
                            Button("扫码登录") {
                                appModel.openLogin()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.accent)
                            .accessibilityIdentifier("settingsLoginButton")
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("账号")
                } footer: {
                    Text("登录凭据仅保存在本机钥匙串，只随 B 站 API 请求发送，不会发送给音频 CDN 或第三方接口。")
                }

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
                    Button {
                        showDiagnostics = true
                    } label: {
                        Label("诊断信息", systemImage: "doc.text.magnifyingglass")
                    }
                    .accessibilityIdentifier("settingsDiagnostics")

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
            .confirmationDialog("确定退出当前 B 站账号？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    appModel.auth.logout()
                    appModel.showToast("已退出登录")
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("退出后将清除本机钥匙串中的 B 站登录凭据。")
            }
            .sheet(isPresented: $showDiagnostics) {
                DiagnosticsView()
            }
        }
    }
}
