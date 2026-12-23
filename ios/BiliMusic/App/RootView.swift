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
                    .modifier(PlayerDockModifier())
                    .tabItem { Label("发现", systemImage: "sparkles") }
                    .tag(AppTab.discover)
                SearchView()
                    .modifier(PlayerDockModifier())
                    .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                    .tag(AppTab.search)
                LibraryView()
                    .modifier(PlayerDockModifier())
                    .tabItem { Label("资料库", systemImage: "music.note.list") }
                    .tag(AppTab.library)
                SettingsView()
                    .modifier(PlayerDockModifier())
                    .tabItem { Label("设置", systemImage: "gearshape") }
                    .tag(AppTab.settings)
            }
            .tint(Theme.accent)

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
        .sheet(item: Binding(get: { appModel.sourceTrack }, set: { appModel.sourceTrack = $0 })) { track in
            TrackSourceView(track: track).environment(appModel)
        }
    }
}

@MainActor
private struct PlayerDockModifier: ViewModifier {
    @Environment(AppModel.self) private var appModel

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if appModel.player.currentTrack != nil {
                MiniPlayerView()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.bar)
            }
        }
    }
}
