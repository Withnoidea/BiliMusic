import Foundation

enum TrackMapper {
    static func musicCenter(_ item: BiliMusicCenterItem, comprehensive: Bool) -> Track? {
        let related = item.relatedArchive
        let bvid = ((comprehensive ? related?.bvid : item.bvid)?.nilIfEmpty) ?? item.bvid?.nilIfEmpty
        guard let bvid else { return nil }
        let rawTitle = item.musicTitle ?? related?.title ?? ""
        let title = cleanedTitle(rawTitle)
        let artist = (item.author ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let durationFromTop = Formatters.parseDuration(item.duration?.value)
        let duration = durationFromTop > 0 ? durationFromTop : Formatters.parseDuration(related?.duration?.value)
        let cleanRawTitle = Formatters.stripHTML(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        return Track(
            id: bvid,
            title: title,
            artist: artist.isEmpty ? "未知歌手" : artist,
            album: item.album?.nilIfEmpty,
            coverURL: Formatters.normalizeCoverURL(item.cover ?? related?.cover),
            duration: duration,
            bvid: bvid,
            aid: item.aid?.nonEmpty,
            cid: item.cid?.nonEmpty,
            playCount: Formatters.sanitizePlayCount(item.totalVv),
            source: "music-center",
            uploaderName: artist.isEmpty ? nil : artist,
            videoTitle: cleanRawTitle.isEmpty ? nil : cleanRawTitle
        )
    }

    static func ranking(_ item: BiliRankingItem) -> Track? {
        guard let bvid = item.bvid?.nilIfEmpty else { return nil }
        let artist = (item.author ?? item.owner?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTitle = item.title ?? ""
        let cleanRawTitle = Formatters.stripHTML(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        return Track(
            id: bvid,
            title: cleanedTitle(rawTitle),
            artist: artist.isEmpty ? "未知歌手" : artist,
            album: nil,
            coverURL: Formatters.normalizeCoverURL(item.pic),
            duration: Formatters.parseDuration(item.duration?.value),
            bvid: bvid,
            aid: item.aid?.nonEmpty,
            cid: item.cid?.nonEmpty,
            playCount: Formatters.sanitizePlayCount(item.play ?? item.stat?.view),
            source: "ranking",
            uploaderName: artist.isEmpty ? nil : artist,
            videoTitle: cleanRawTitle.isEmpty ? nil : cleanRawTitle
        )
    }

    static func searchVideo(_ item: BiliSearchVideo) -> Track? {
        let bvid = item.bvid?.nilIfEmpty
        let aid = item.aid?.nonEmpty
        let id = bvid ?? aid.map { "av\($0)" }
        guard let id else { return nil }
        let artist = (item.author ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTitle = item.title ?? ""
        let cleanRawTitle = Formatters.stripHTML(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        return Track(
            id: id,
            title: cleanedTitle(rawTitle),
            artist: artist.isEmpty ? "未知歌手" : artist,
            album: nil,
            coverURL: Formatters.normalizeCoverURL(item.pic),
            duration: Formatters.parseDuration(item.duration?.value),
            bvid: bvid,
            aid: aid,
            cid: nil,
            playCount: Formatters.sanitizePlayCount(item.play),
            source: "search",
            uploaderName: artist.isEmpty ? nil : artist,
            videoTitle: cleanRawTitle.isEmpty ? nil : cleanRawTitle
        )
    }

    /// Maps a Bilibili home-feed video into a playable track, keeping the real
    /// video title as the display title and the UP name as both artist and uploader.
    static func recommend(_ video: BiliRecommendVideo) -> Track? {
        guard let bvid = video.bvid?.nilIfEmpty, MusicFeedFilter.isValidBVID(bvid) else { return nil }
        let rawTitle = video.title ?? ""
        let cleanRawTitle = Formatters.stripHTML(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        let uploader = (video.owner?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return Track(
            id: bvid,
            title: cleanedTitle(rawTitle),
            artist: uploader.isEmpty ? "未知歌手" : uploader,
            album: nil,
            coverURL: Formatters.normalizeCoverURL(video.pic),
            duration: Formatters.parseDuration(video.duration?.value),
            bvid: bvid,
            aid: video.id?.nonEmpty,
            cid: video.cid?.nonEmpty,
            playCount: Formatters.sanitizePlayCount(video.stat?.view),
            source: "recommend",
            uploaderName: uploader.isEmpty ? nil : uploader,
            videoTitle: cleanRawTitle.isEmpty ? nil : cleanRawTitle
        )
    }

    static func searchUser(_ item: BiliSearchUser) -> UserSummary? {
        guard let mid = item.mid?.nonEmpty else { return nil }
        let name = (item.uname ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return UserSummary(
            id: mid,
            name: name,
            avatarURL: Formatters.normalizeCoverURL(item.upic),
            sign: Formatters.stripHTML(item.usign ?? ""),
            fans: Formatters.sanitizePlayCount(item.fans) ?? 0,
            videoCount: Formatters.sanitizePlayCount(item.videos) ?? 0,
            level: Formatters.sanitizePlayCount(item.level) ?? 0
        )
    }

    private static func cleanedTitle(_ raw: String) -> String {
        let value = Formatters.stripHTML(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "未知歌曲" : value
    }
}

extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
