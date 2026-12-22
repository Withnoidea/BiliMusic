import SwiftUI

@MainActor
struct RootView: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: Binding(
                get: { appModel.selectedTab },
                set: { appModel.selectedTab = $0 }
            )) {
                DiscoverView()
                    .tabItem { Label("发现", systemImage: "sparkles") }
                    .tag(AppTab.discover)
                SearchView()
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                    .tag(AppTab.search)
                LibraryView()
                    .tabItem { Label("资料库", systemImage: "music.note.list") }
                    .tag(AppTab.library)
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape") }
                    .tag(AppTab.settings)
            }
            .tint(Theme.accent)

            if appModel.player.currentTrack != nil {
                MiniPlayerView()
                    .padding(.horizontal, 12)
                    .padding(.bottom, 58)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let toast = appModel.toastMessage {
                Text(toast)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.82), in: Capsule())
                    .padding(.bottom, appModel.player.currentTrack != nil ? 138 : 80)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.snappy(duration: 0.25), value: appModel.toastMessage)
        .animation(.snappy(duration: 0.25), value: appModel.player.currentTrack?.id)
        .fullScreenCover(isPresented: Binding(
            get: { appModel.showNowPlaying },
            set: { appModel.showNowPlaying = $0 }
        )) {
            NowPlayingView()
                .environment(appModel)
        }
        .sheet(isPresented: Binding(
            get: { appModel.showLogin },
            set: { appModel.showLogin = $0 }
        )) {
            QRLoginView()
                .environment(appModel)
        }
        .preferredColorScheme(appModel.settings.theme.colorScheme)
    }
}
