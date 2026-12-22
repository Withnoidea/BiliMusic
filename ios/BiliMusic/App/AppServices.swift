import Foundation

@MainActor
final class AppServices {
    static let shared = AppServices()

    let client: BiliClient
    let downloadService: DownloadService
    let libraryStore: JSONStateStore<LibraryState>
    let settingsStore: JSONStateStore<AppSettings>
    let lyricPreferencesStore: JSONStateStore<LyricPreferences>
    let playerStateStore: JSONStateStore<PersistedPlayerState>

    private init() {
        let client = BiliClient()
        self.client = client
        self.downloadService = DownloadService(client: client)
        self.libraryStore = JSONStateStore(fileName: "library.v1.json", defaultValue: { LibraryState() })
        self.settingsStore = JSONStateStore(fileName: "settings.v1.json", defaultValue: { AppSettings() })
        self.lyricPreferencesStore = JSONStateStore(fileName: "lyrics.v1.json", defaultValue: { LyricPreferences() })
        self.playerStateStore = JSONStateStore(fileName: "player-state.v1.json", defaultValue: { PersistedPlayerState() })
    }
}
