import Foundation
import CryptoKit

/// Bilibili WBI signing, ported from the desktop `src/services/bilibiliApi.ts`.
/// MD5 is used only for Bilibili's request signature, never for credentials or encryption.
enum WBISigner {
    static let mixinKeyEncTab: [Int] = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49,
        33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13, 37, 48, 7, 16, 24, 55, 40, 61,
        26, 17, 0, 1, 60, 51, 30, 4, 22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36,
        20, 34, 44, 52
    ]

    static func mixinKey(imgKey: String, subKey: String) -> String {
        let source = Array((imgKey + subKey).utf8)
        var output: [UInt8] = []
        for index in mixinKeyEncTab.prefix(32) where index >= 0 && index < source.count {
            output.append(source[index])
        }
        return String(decoding: output, as: UTF8.self)
    }

    static func key(fromURL url: String) -> String {
        let last = url.split(separator: "/").last.map(String.init) ?? ""
        return last.split(separator: ".").first.map(String.init) ?? ""
    }

    static func strippedValue(_ value: String) -> String {
        String(value.filter { !"!'()*".contains($0) })
    }

    /// Percent-encodes using the RFC 3986 unreserved set (plus UTF-8 bytes).
    /// This matches `encodeURIComponent` after the desktop code strips `[!'()*]` from values.
    static func encodeURIComponent(_ value: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)
        var output = ""
        output.reserveCapacity(value.utf8.count * 3)
        for byte in value.utf8 {
            if allowed.contains(byte) {
                output.append(Character(UnicodeScalar(byte)))
            } else {
                output.append(String(format: "%%%02X", Int(byte)))
            }
        }
        return output
    }

    static func signedQuery(params: [String: String], imgKey: String, subKey: String, wts: Int) -> String {
        var signed = params
        signed["wts"] = String(wts)
        let query = signed.keys.sorted().map { key in
            let rawValue = strippedValue(signed[key] ?? "")
            return "\(encodeURIComponent(key))=\(encodeURIComponent(rawValue))"
        }.joined(separator: "&")
        let signature = md5Hex(query + mixinKey(imgKey: imgKey, subKey: subKey))
        return query + "&w_rid=" + signature
    }

    static func signedQuery(params: [String: String], imgKey: String, subKey: String, now: Date) -> String {
        let wts = Int(now.timeIntervalSince1970.rounded())
        return signedQuery(params: params, imgKey: imgKey, subKey: subKey, wts: wts)
    }

    static func md5Hex(_ string: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
