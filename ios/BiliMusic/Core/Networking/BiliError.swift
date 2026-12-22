import Foundation

enum BiliError: Error, LocalizedError, Equatable, Sendable {
    case notLoggedIn
    case riskControl
    case notFound
    case rateLimited
    case network
    case decoding(String)
    case server(Int, String)
    case noAudioStream

    var errorDescription: String? {
        switch self {
        case .notLoggedIn:
            return "需要登录后才能使用该功能"
        case .riskControl:
            return "请求过于频繁，请稍后再试"
        case .notFound:
            return "内容不存在或已失效"
        case .rateLimited:
            return "B站暂时限制请求，请稍候再试"
        case .network:
            return "网络连接失败，请检查网络后重试"
        case .decoding(let detail):
            return detail.isEmpty ? "数据解析失败，请稍后重试" : detail
        case .server(let code, let message):
            if message.isEmpty {
                return "服务暂时不可用（\(code)）"
            }
            return "服务暂时不可用（\(code)）：\(message)"
        case .noAudioStream:
            return "未找到可播放的音频流"
        }
    }
}
