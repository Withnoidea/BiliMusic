import Foundation

@MainActor
final class AppServices {
    static let shared = AppServices()

    let client: BiliClient
    let downloadService: DownloadService
    let authService: AuthService
    let libraryStore: JSONStateStore<LibraryState>
    let settingsStore: JSONStateStore<AppSettings>
    let lyricPreferencesStore: JSONStateStore<LyricPreferences>
    let playerStateStore: JSONStateStore<PersistedPlayerState>
    let authProfileStore: JSONStateStore<AuthProfileCache>

    private init() {
        let cookieStore = KeychainCookieStore()
        let client = BiliClient(cookieStore: cookieStore)
        let authProfileStore = JSONStateStore(fileName: "auth-profile.v1.json", defaultValue: { AuthProfileCache() })
        self.client = client
        self.authProfileStore = authProfileStore
        self.authService = AuthService(client: client, cookieStore: cookieStore, profileStore: authProfileStore)
        self.downloadService = DownloadService(client: client)
        self.libraryStore = JSONStateStore(fileName: "library.v1.json", defaultValue: { LibraryState() })
        self.settingsStore = JSONStateStore(fileName: "settings.v1.json", defaultValue: { AppSettings() })
        self.lyricPreferencesStore = JSONStateStore(fileName: "lyrics.v1.json", defaultValue: { LyricPreferences() })
        self.playerStateStore = JSONStateStore(fileName: "player-state.v1.json", defaultValue: { PersistedPlayerState() })
    }
}
