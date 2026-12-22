import Foundation

struct AudioStream: Sendable, Equatable {
    let id: Int
    let bandwidth: Int
    let mimeType: String
    let codecs: String
    let baseURL: String
    let backupURLs: [String]
}

struct SelectedAudio: Sendable, Equatable {
    let url: String
    let backupURLs: [String]
    let qualityLabel: String
    let isLosslessFallback: Bool
    let format: String
}

enum AudioStreamSelector {
    static func select(streams: [AudioStream], quality: AudioQuality) throws -> SelectedAudio {
        guard !streams.isEmpty else {
            throw BiliError.noAudioStream
        }
        let lossless = streams.filter(isLossless)
        let ordinary = streams.filter { !isLossless($0) }
        let pool: [AudioStream]
        if quality == .lossless && !lossless.isEmpty {
            pool = lossless
        } else if !ordinary.isEmpty {
            pool = ordinary
        } else {
            pool = streams
        }
        let sorted = pool.sorted { left, right in
            if quality == .standard {
                return left.bandwidth < right.bandwidth
            }
            return left.bandwidth > right.bandwidth
        }
        guard let picked = sorted.first else {
            throw BiliError.noAudioStream
        }
        let pickedIsLossless = isLossless(picked)
        return SelectedAudio(
            url: picked.baseURL,
            backupURLs: picked.backupURLs,
            qualityLabel: qualityLabel(for: picked, requested: quality),
            isLosslessFallback: quality == .lossless && !pickedIsLossless,
            format: fileExtension(for: picked)
        )
    }

    static func isLossless(_ stream: AudioStream) -> Bool {
        if stream.id == 30251 {
            return true
        }
        let combined = (stream.mimeType + " " + stream.codecs).lowercased()
        return combined.contains("flac") || combined.contains("alac")
    }

    static func qualityLabel(for stream: AudioStream, requested: AudioQuality) -> String {
        let lossless = isLossless(stream)
        let codec = stream.codecs
        let lowered = codec.lowercased()
        let format: String
        if lowered.contains("alac") {
            format = "ALAC"
        } else if lossless {
            format = "FLAC"
        } else if lowered.contains("mp4a") {
            format = "AAC"
        } else if lowered.contains("ec-3") || lowered.contains("eac3") {
            format = "E-AC-3"
        } else if !codec.isEmpty {
            format = codec.uppercased()
        } else if let mimePart = stream.mimeType.split(separator: "/").last {
            format = mimePart.uppercased()
        } else {
            format = "音频"
        }
        let kbps = Int((Double(stream.bandwidth) / 1000).rounded())
        let suffix = requested == .lossless && !lossless ? "（音源未提供无损）" : ""
        return "\(format) · \(kbps) kbps\(suffix)"
    }

    static func fileExtension(for stream: AudioStream) -> String {
        let combined = (stream.mimeType + " " + stream.codecs).lowercased()
        return combined.contains("flac") ? "flac" : "m4a"
    }

    static func availableStreams(
        audio: [BiliDashAudio]?,
        flac: BiliDashAudio?,
        dolby: [BiliDashAudio]?
    ) -> [AudioStream] {
        var raw: [BiliDashAudio] = []
        raw.append(contentsOf: audio ?? [])
        if let flac {
            raw.append(flac)
        }
        raw.append(contentsOf: dolby ?? [])
        return raw.compactMap { item in
            guard let baseURL = item.baseUrl?.nilIfEmpty else { return nil }
            let id = item.id?.intValue ?? 0
            let bandwidth = item.bandwidth?.intValue ?? 0
            return AudioStream(
                id: id,
                bandwidth: max(0, bandwidth),
                mimeType: item.mimeType ?? "",
                codecs: item.codecs ?? "",
                baseURL: baseURL,
                backupURLs: (item.backupUrl ?? []).filter { !$0.isEmpty }
            )
        }
    }
}
