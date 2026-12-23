import Foundation

/// Matching is a draft transaction. Only an explicit commit changes LibraryState.
struct ImportReviewDraft: Codable, Sendable {
    var schemaVersion = 1
    var inputText = ""
    var playlists: [ExternalPlaylist] = []
    var items: [PlaylistImportItem] = []
    var selectedIDs: Set<String> = []
    var targetPlaylistID: UUID?
    var committedPlaylistID: UUID?
    var plannedPlaylistID: UUID?

    var selectedTracks: [Track] {
        items.sorted { $0.index < $1.index }.compactMap { item in
            guard selectedIDs.contains(item.id), item.status == .matched,
                  let selected = item.selected, selected.isValid else { return nil }
            return selected.makeTrack(for: item.song)
        }
    }
}
