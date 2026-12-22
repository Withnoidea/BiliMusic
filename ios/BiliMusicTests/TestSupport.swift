import Foundation
@testable import BiliMusic

enum TestData {
    static func track(
        _ id: String,
        title: String = "测试歌曲",
        artist: String = "测试歌手",
        duration: Double = 200
    ) -> Track {
        Track(
            id: id,
            title: title,
            artist: artist,
            album: nil,
            coverURL: nil,
            duration: duration,
            bvid: id.hasPrefix("BV") ? id : nil,
            aid: nil,
            cid: nil
        )
    }
}

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}

enum TestJSON {
    static func data(_ object: Any) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data()
    }
}
