import Foundation

struct AuthCookie: Codable, Equatable, Sendable {
    let name: String
    let value: String
    let domain: String
    let path: String
    let expiresAt: Date

    var isExpired: Bool {
        isExpired(now: Date())
    }

    func isExpired(now: Date) -> Bool {
        expiresAt <= now
    }

    func matches(host: String, path requestPath: String = "/", now: Date = Date()) -> Bool {
        guard !isExpired(now: now) else { return false }
        let hostName = host.lowercased()
        let normalizedDomain = domain.lowercased().hasPrefix(".") ? String(domain.lowercased().dropFirst()) : domain.lowercased()
        guard hostName == normalizedDomain || hostName.hasSuffix("." + normalizedDomain) else {
            return false
        }
        let cookiePath = path.isEmpty ? "/" : path
        return requestPath.hasPrefix(cookiePath)
    }
}

enum AuthCookieError: Error, LocalizedError, Equatable, Sendable {
    case incompleteCredentials

    var errorDescription: String? {
        switch self {
        case .incompleteCredentials:
            return "扫码成功但登录凭据不完整，请刷新二维码重试"
        }
    }
}

enum AuthCookieLogic {
    static let allowedNames: Set<String> = [
        "SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid"
    ]
    static let requiredNames = ["SESSDATA", "bili_jct", "DedeUserID"]
    static let persistentLifetime: TimeInterval = 180 * 24 * 60 * 60

    /// Splits Set-Cookie header values that were joined with commas while preserving
    /// the comma in Expires dates (there is no cookie-name= after those commas).
    static func splitSetCookieHeaders(_ headers: [String]) -> [String] {
        var result: [String] = []
        for header in headers {
            var current = ""
            var index = header.startIndex
            while index < header.endIndex {
                let character = header[index]
                if character == "," {
                    var probe = header.index(after: index)
                    while probe < header.endIndex, header[probe].isWhitespace {
                        probe = header.index(after: probe)
                    }
                    var name = ""
                    while probe < header.endIndex {
                        let candidate = header[probe]
                        if candidate.isWhitespace || candidate == "=" || candidate == ";" || candidate == "," {
                            break
                        }
                        name.append(candidate)
                        probe = header.index(after: probe)
                    }
                    if !name.isEmpty, probe < header.endIndex, header[probe] == "=" {
                        let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !piece.isEmpty {
                            result.append(piece)
                        }
                        current = ""
                        index = header.index(after: index)
                        continue
                    }
                }
                current.append(character)
                index = header.index(after: index)
            }
            let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty {
                result.append(piece)
            }
        }
        return result
    }

    static func parseSetCookie(_ header: String, now: Date = Date()) -> AuthCookie? {
        let parts = header.split(separator: ";", omittingEmptySubsequences: true).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let pair = parts.first, let equals = pair.firstIndex(of: "="), equals != pair.startIndex else {
            return nil
        }
        let name = String(pair[..<equals]).trimmingCharacters(in: .whitespacesAndNewlines)
        let value = String(pair[pair.index(after: equals)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        var attributes: [String: String] = [:]
        for part in parts.dropFirst() {
            guard let separator = part.firstIndex(of: "=") else { continue }
            let key = String(part[..<separator]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let attributeValue = String(part[part.index(after: separator)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            attributes[key] = attributeValue
        }

        let rawDomain = attributes["domain"] ?? ".bilibili.com"
        let strippedDomain = rawDomain.lowercased().hasPrefix(".") ? String(rawDomain.lowercased().dropFirst()) : rawDomain.lowercased()
        guard strippedDomain == "bilibili.com" else { return nil }
        let path = attributes["path"].flatMap { $0.isEmpty ? nil : $0 } ?? "/"

        var expiresAt = now.addingTimeInterval(persistentLifetime)
        if let maxAgeText = attributes["max-age"], let maxAge = Double(maxAgeText), maxAge.isFinite {
            expiresAt = now.addingTimeInterval(maxAge)
        } else if let expiresText = attributes["expires"], let parsed = parseHTTPDate(expiresText) {
            expiresAt = parsed
        }

        return AuthCookie(
            name: name,
            value: value,
            domain: ".bilibili.com",
            path: path,
            expiresAt: expiresAt
        )
    }

    /// Reads allowlisted credential fields from the callback URL while preserving
    /// percent-encoding (decoding SESSDATA would corrupt the comma-separated value).
    static func cookiesFromLoginURL(_ urlString: String?, now: Date = Date()) -> [AuthCookie] {
        guard let urlString, let components = URLComponents(string: urlString) else { return [] }
        guard let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return [] }
        guard components.user == nil, components.password == nil else { return [] }
        guard let host = components.host?.lowercased(),
              ["bilibili.com", "biligame.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else {
            return []
        }
        guard let rawQuery = components.percentEncodedQuery, !rawQuery.isEmpty else { return [] }

        var result: [AuthCookie] = []
        for pair in rawQuery.split(separator: "&", omittingEmptySubsequences: true) {
            let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let rawName = pieces.first else { continue }
            let name = String(rawName)
            guard allowedNames.contains(name) else { continue }
            let value = pieces.count > 1 ? String(pieces[1]) : ""
            guard !value.isEmpty else { continue }
            result.append(
                AuthCookie(
                    name: name,
                    value: value,
                    domain: ".bilibili.com",
                    path: "/",
                    expiresAt: now.addingTimeInterval(persistentLifetime)
                )
            )
        }
        return result
    }

    /// Parses Set-Cookie headers (and optionally the callback URL) into a complete
    /// credential set. Existing cookies for the same account fill missing fields; a
    /// different DedeUserID never gets merged with the old account.
    static func mergeLoginCookies(
        setCookieHeaders: [String],
        loginURL: String?,
        existing: [AuthCookie],
        now: Date = Date()
    ) throws -> [AuthCookie] {
        var parsed: [String: AuthCookie] = [:]
        for header in splitSetCookieHeaders(setCookieHeaders) {
            guard let cookie = parseSetCookie(header, now: now),
                  allowedNames.contains(cookie.name),
                  !cookie.isExpired(now: now) else {
                continue
            }
            parsed[cookie.name] = cookie
        }
        for cookie in cookiesFromLoginURL(loginURL, now: now) where parsed[cookie.name] == nil {
            parsed[cookie.name] = cookie
        }

        let incomingUid = parsed["DedeUserID"]?.value
        let existingUid = existing.first(where: { $0.name == "DedeUserID" })?.value
        let switchedAccount = incomingUid != nil && existingUid != nil && incomingUid != existingUid
        if !switchedAccount {
            for cookie in existing {
                guard allowedNames.contains(cookie.name),
                      !cookie.isExpired(now: now),
                      parsed[cookie.name] == nil else {
                    continue
                }
                parsed[cookie.name] = cookie
            }
        }

        for name in requiredNames {
            guard let value = parsed[name]?.value, !value.isEmpty else {
                throw AuthCookieError.incompleteCredentials
            }
        }
        return parsed.values.sorted { $0.name < $1.name }
    }

    static func cookieHeader(from cookies: [AuthCookie], host: String, path: String = "/", now: Date = Date()) -> String? {
        let values = cookies
            .filter { allowedNames.contains($0.name) && $0.matches(host: host, path: path, now: now) }
            .sorted { $0.name < $1.name }
            .map { "\($0.name)=\($0.value)" }
        return values.isEmpty ? nil : values.joined(separator: "; ")
    }

    static func parseHTTPDate(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd-MMM-yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss 'GMT'"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) {
                return date
            }
        }
        return nil
    }
}
