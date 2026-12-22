import Foundation

struct BiliEnvelope<T: Decodable & Sendable>: Decodable, Sendable {
    let code: Int
    let message: String?
    let data: T?
}

/// Decodes values that Bilibili sometimes returns as either numbers or strings.
struct FlexibleString: Decodable, Hashable, Sendable {
    let value: String

    init(_ value: String) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self.value = ""
            return
        }
        if let string = try? container.decode(String.self) {
            self.value = string
            return
        }
        if let int = try? container.decode(Int64.self) {
            self.value = String(int)
            return
        }
        if let double = try? container.decode(Double.self) {
            if double.isFinite, double.rounded() == double, double >= Double(Int64.min), double <= Double(Int64.max) {
                self.value = String(Int64(double))
            } else {
                self.value = String(double)
            }
            return
        }
        throw DecodingError.typeMismatch(
            FlexibleString.self,
            DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Expected a string or number")
        )
    }

    var intValue: Int? {
        Int(value)
    }

    var doubleValue: Double? {
        Double(value)
    }

    var nonEmpty: String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

struct BiliWbiImage: Decodable, Sendable {
    let imgUrl: String?
    let subUrl: String?
}

struct BiliNavData: Decodable, Sendable {
    let isLogin: Bool?
    let mid: FlexibleString?
    let uname: String?
    let face: String?
    let wbiImg: BiliWbiImage?
}

struct BiliNavInfo: Sendable {
    let isLogin: Bool
    let mid: Int?
    let uname: String
    let face: String?
    let imgKey: String
    let subKey: String
}

struct BiliSearchData<Item: Decodable & Sendable>: Decodable, Sendable {
    let result: [Item]?
    let numPages: FlexibleString?
    let numResults: FlexibleString?
}

struct BiliSearchVideo: Decodable, Sendable {
    let bvid: String?
    let aid: FlexibleString?
    let title: String?
    let author: String?
    let play: FlexibleString?
    let duration: FlexibleString?
    let pic: String?
}

struct BiliSearchUser: Decodable, Sendable {
    let mid: FlexibleString?
    let uname: String?
    let usign: String?
    let fans: FlexibleString?
    let videos: FlexibleString?
    let upic: String?
    let level: FlexibleString?
}

struct BiliOwner: Decodable, Sendable {
    let name: String?
    let face: String?
}

struct BiliStat: Decodable, Sendable {
    let view: FlexibleString?
}

struct BiliRankingItem: Decodable, Sendable {
    let bvid: String?
    let aid: FlexibleString?
    let cid: FlexibleString?
    let title: String?
    let pic: String?
    let author: String?
    let owner: BiliOwner?
    let stat: BiliStat?
    let duration: FlexibleString?
    let play: FlexibleString?
}

struct BiliRankingList: Decodable, Sendable {
    let list: [BiliRankingItem]?
}

struct BiliRankingRegionData: Decodable, Sendable {
    let items: [BiliRankingItem]

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let array = try? container.decode([BiliRankingItem].self) {
            self.items = array
            return
        }
        let object = try container.decode(BiliRankingList.self)
        self.items = object.list ?? []
    }
}

struct BiliNewListData: Decodable, Sendable {
    let archives: [BiliRankingItem]?
}

struct BiliRelatedArchive: Decodable, Sendable {
    let bvid: String?
    let aid: FlexibleString?
    let cid: FlexibleString?
    let cover: String?
    let title: String?
    let duration: FlexibleString?
}

struct BiliMusicCenterItem: Decodable, Sendable {
    let musicTitle: String?
    let author: String?
    let bvid: String?
    let aid: FlexibleString?
    let cid: FlexibleString?
    let cover: String?
    let album: String?
    let duration: FlexibleString?
    let relatedArchive: BiliRelatedArchive?
    let totalVv: FlexibleString?
}

struct BiliMusicCenterListData: Decodable, Sendable {
    let list: [BiliMusicCenterItem]?
}

struct BiliPage: Decodable, Sendable {
    let cid: FlexibleString?
    let duration: FlexibleString?
}

struct BiliVideoDetailData: Decodable, Sendable {
    let bvid: String?
    let aid: FlexibleString?
    let cid: FlexibleString?
    let title: String?
    let pic: String?
    let duration: FlexibleString?
    let owner: BiliOwner?
    let pages: [BiliPage]?
}

struct BiliDashAudio: Decodable, Sendable {
    let id: FlexibleString?
    let bandwidth: FlexibleString?
    let mimeType: String?
    let codecs: String?
    let baseUrl: String?
    let backupUrl: [String]?
}

struct BiliFlac: Decodable, Sendable {
    let audio: BiliDashAudio?
}

struct BiliDolby: Decodable, Sendable {
    let audio: [BiliDashAudio]?
}

struct BiliDash: Decodable, Sendable {
    let audio: [BiliDashAudio]?
    let flac: BiliFlac?
    let dolby: BiliDolby?
}

struct BiliPlayURLData: Decodable, Sendable {
    let dash: BiliDash?
}

struct BiliRecommendData: Decodable, Sendable {
    let item: [BiliRecommendVideo]?
}

struct BiliRecommendVideo: Decodable, Sendable {
    let bvid: String?
    let id: FlexibleString?
    let cid: FlexibleString?
    let goto: String?
    let title: String?
    let desc: String?
    let tid: FlexibleString?
    let tname: String?
    let tag: String?
    let pic: String?
    let owner: BiliOwner?
    let stat: BiliStat?
    let duration: FlexibleString?
}

struct BiliQrGenerateData: Decodable, Sendable {
    let url: String?
    let qrcodeKey: String?
}

struct BiliQrPollEnvelope: Decodable, Sendable {
    let code: Int?
    let message: String?
    let data: BiliQrPollData?
}

struct BiliQrPollData: Decodable, Sendable {
    let code: Int?
    let message: String?
    let url: String?
}

struct QRCodeLoginInfo: Sendable, Equatable {
    let url: String
    let key: String
}

enum QRCodePollStatus: Sendable, Equatable {
    case waiting
    case scanned
    case expired
    case confirmed
    case failed
}

struct QRCodePollOutcome: Sendable, Equatable {
    let status: QRCodePollStatus
    let message: String
    let loginURL: String?
    let setCookieHeaders: [String]
}

struct BiliLoginStatus: Sendable, Equatable {
    let isLoggedIn: Bool
    let uid: String?
    let uname: String?
    let face: String?

    static let loggedOut = BiliLoginStatus(isLoggedIn: false, uid: nil, uname: nil, face: nil)
}
