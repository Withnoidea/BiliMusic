import Foundation
import Security

protocol CookieStoring: Sendable {
    func load() -> [AuthCookie]
    @discardableResult func save(_ cookies: [AuthCookie]) -> Bool
    func clear()
    func cookieHeader(for host: String) -> String?
}

struct EmptyCookieStore: CookieStoring {
    func load() -> [AuthCookie] { [] }
    func save(_ cookies: [AuthCookie]) -> Bool { true }
    func clear() {}
    func cookieHeader(for host: String) -> String? { nil }
}

/// Stores Bilibili credentials as one Keychain generic-password item. Values are never
/// written to JSON files, UserDefaults or logs.
final class KeychainCookieStore: CookieStoring, @unchecked Sendable {
    private let service: String
    private let account = "bilibili-cookies"

    init(bundleIdentifier: String? = Bundle.main.bundleIdentifier) {
        let base = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.service = (base.isEmpty ? "com.example.bilimusic" : base) + ".auth"
    }

    func load() -> [AuthCookie] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return []
        }
        return (try? JSONDecoder().decode([AuthCookie].self, from: data)) ?? []
    }

    @discardableResult
    func save(_ cookies: [AuthCookie]) -> Bool {
        guard let data = try? JSONEncoder().encode(cookies) else {
            return false
        }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(baseQuery as CFDictionary)
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    func cookieHeader(for host: String) -> String? {
        AuthCookieLogic.cookieHeader(from: load(), host: host)
    }
}
