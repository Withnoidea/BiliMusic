import Foundation
import Observation

struct AuthProfileCache: Codable, Sendable {
    var uid: String?
    var uname: String?
    var face: String?

    init(uid: String? = nil, uname: String? = nil, face: String? = nil) {
        self.uid = uid
        self.uname = uname
        self.face = face
    }
}

enum LoginFlowState: Equatable, Sendable {
    case idle
    case loadingQR
    case waiting
    case scanned
    case confirming
    case success
    case expired
    case failed(String)
    case confirmedRetry(String)
}

@MainActor
@Observable
final class AuthService {
    private(set) var state: LoginFlowState = .idle
    private(set) var qrURLString: String?
    private(set) var isLoggedIn = false
    private(set) var username = ""
    private(set) var avatarURL: String?
    private(set) var uid: String?
    private(set) var isRefreshingStatus = false
    var errorMessage: String?

    @ObservationIgnored private let client: BiliClient
    @ObservationIgnored private let cookieStore: CookieStoring
    @ObservationIgnored private let profileStore: JSONStateStore<AuthProfileCache>
    @ObservationIgnored private let pollIntervalNanoseconds: UInt64
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var currentKey: String?
    @ObservationIgnored private var consecutiveErrors = 0
    @ObservationIgnored private var confirmedOutcome: QRCodePollOutcome?

    init(
        client: BiliClient,
        cookieStore: CookieStoring,
        profileStore: JSONStateStore<AuthProfileCache>? = nil,
        pollIntervalNanoseconds: UInt64 = 2_000_000_000
    ) {
        self.client = client
        self.cookieStore = cookieStore
        self.pollIntervalNanoseconds = pollIntervalNanoseconds
        self.profileStore = profileStore ?? JSONStateStore(
            fileName: "auth-profile.v1.json",
            defaultValue: { AuthProfileCache() }
        )
    }

    var statusTitle: String {
        if isLoggedIn {
            return username.isEmpty ? "已登录 B 站" : username
        }
        return "未登录"
    }

    func refreshStatus() async {
        isRefreshingStatus = true
        defer { isRefreshingStatus = false }
        do {
            let status = try await client.fetchLoginStatus()
            if status.isLoggedIn {
                applyLoggedIn(uid: status.uid ?? "", uname: status.uname ?? "", face: status.face, cache: true)
            } else {
                cookieStore.clear()
                profileStore.save(AuthProfileCache())
                clearAccount()
            }
        } catch {
            if let cached = cachedProfileForCurrentCookies() {
                applyLoggedIn(uid: cached.uid ?? "", uname: cached.uname ?? "", face: cached.face, cache: false)
            } else {
                errorMessage = "暂时无法验证登录状态：\(error.localizedDescription)"
            }
        }
    }

    func beginLoginIfNeeded() {
        guard !isLoggedIn else { return }
        switch state {
        case .loadingQR, .waiting, .scanned, .confirming, .confirmedRetry:
            return
        case .idle, .expired, .failed, .success:
            startNewQRCode()
        }
    }

    func startNewQRCode() {
        pollTask?.cancel()
        pollTask = nil
        generation += 1
        let currentGeneration = generation
        qrURLString = nil
        currentKey = nil
        confirmedOutcome = nil
        consecutiveErrors = 0
        errorMessage = nil
        state = .loadingQR

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let info = try await self.client.generateQrCode()
                guard !Task.isCancelled, currentGeneration == self.generation else { return }
                self.qrURLString = info.url
                self.currentKey = info.key
                self.state = .waiting
                self.startPolling(key: info.key, generation: currentGeneration)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, currentGeneration == self.generation else { return }
                self.state = .failed("二维码生成失败：\(error.localizedDescription)")
            }
        }
    }

    func retryConfirmedLogin() {
        guard let outcome = confirmedOutcome else {
            startNewQRCode()
            return
        }
        state = .confirming
        errorMessage = nil
        Task { @MainActor [weak self] in
            await self?.completeConfirmedLogin(outcome)
        }
    }

    /// Stops polling when the sheet closes. A confirmed login remains retryable
    /// without scanning again; an unfinished QR code is discarded.
    func handleSheetDismissed() {
        pollTask?.cancel()
        pollTask = nil
        generation += 1
        switch state {
        case .loadingQR, .waiting, .scanned, .expired, .failed:
            state = .idle
            qrURLString = nil
            currentKey = nil
            confirmedOutcome = nil
        case .idle, .confirming, .success, .confirmedRetry:
            break
        }
    }

    func logout() {
        pollTask?.cancel()
        pollTask = nil
        generation += 1
        cookieStore.clear()
        profileStore.save(AuthProfileCache())
        confirmedOutcome = nil
        qrURLString = nil
        currentKey = nil
        errorMessage = nil
        state = .idle
        clearAccount()
    }

    // MARK: - Polling

    private func startPolling(key: String, generation: Int) {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                guard generation == self.generation, self.currentKey == key else { return }
                do {
                    let outcome = try await self.client.pollQrCode(qrcodeKey: key)
                    guard !Task.isCancelled, generation == self.generation, self.currentKey == key else { return }
                    self.consecutiveErrors = 0
                    self.handlePollOutcome(outcome)
                    switch outcome.status {
                    case .waiting, .scanned:
                        break
                    case .expired, .failed, .confirmed:
                        return
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, generation == self.generation else { return }
                    if let bili = error as? BiliError, bili == .riskControl || bili == .rateLimited {
                        self.state = .failed(bili.localizedDescription)
                        return
                    }
                    self.consecutiveErrors += 1
                    if self.consecutiveErrors >= 3 {
                        self.state = .failed("无法获取扫码状态，请检查网络后重试")
                        return
                    }
                }
                do {
                    try await Task.sleep(nanoseconds: self.pollIntervalNanoseconds)
                } catch {
                    return
                }
            }
        }
    }

    private func handlePollOutcome(_ outcome: QRCodePollOutcome) {
        switch outcome.status {
        case .waiting:
            state = .waiting
        case .scanned:
            state = .scanned
        case .expired:
            state = .expired
        case .failed:
            state = .failed(outcome.message.isEmpty ? "二维码状态异常，请刷新重试" : outcome.message)
        case .confirmed:
            // Remember the single-use confirmation before touching cookies or nav.
            confirmedOutcome = outcome
            state = .confirming
            Task { @MainActor [weak self] in
                await self?.completeConfirmedLogin(outcome)
            }
        }
    }

    private func completeConfirmedLogin(_ outcome: QRCodePollOutcome) async {
        let stageMessageCookies = "手机已确认，但登录凭据保存未完成。请重试完成登录，无需再次扫码。"
        let stageMessageVerification = "手机已确认，登录凭据已保存，但暂时无法验证账号。请检查网络后重试完成登录。"
        do {
            let merged = try AuthCookieLogic.mergeLoginCookies(
                setCookieHeaders: outcome.setCookieHeaders,
                loginURL: outcome.loginURL,
                existing: cookieStore.load()
            )
            guard cookieStore.save(merged) else {
                confirmedOutcome = outcome
                state = .confirmedRetry(stageMessageCookies)
                return
            }
        } catch let authError as AuthCookieError {
            confirmedOutcome = nil
            state = .failed(authError.localizedDescription)
            return
        } catch {
            confirmedOutcome = outcome
            state = .confirmedRetry(stageMessageCookies)
            return
        }

        do {
            let status = try await client.fetchLoginStatus()
            guard status.isLoggedIn else {
                confirmedOutcome = outcome
                state = .confirmedRetry(stageMessageVerification)
                return
            }
            applyLoggedIn(uid: status.uid ?? "", uname: status.uname ?? "", face: status.face, cache: true)
            confirmedOutcome = nil
            currentKey = nil
            qrURLString = nil
            pollTask?.cancel()
            pollTask = nil
            state = .success
        } catch {
            confirmedOutcome = outcome
            state = .confirmedRetry(stageMessageVerification)
        }
    }

    // MARK: - Account state

    private func applyLoggedIn(uid: String, uname: String, face: String?, cache: Bool) {
        self.uid = uid
        username = uname
        avatarURL = face
        isLoggedIn = true
        errorMessage = nil
        if cache {
            profileStore.save(AuthProfileCache(uid: uid, uname: uname, face: face))
        }
    }

    private func clearAccount() {
        isLoggedIn = false
        uid = nil
        username = ""
        avatarURL = nil
        errorMessage = nil
    }

    private func cachedProfileForCurrentCookies() -> AuthProfileCache? {
        let cached: AuthProfileCache = profileStore.load()
        guard let cachedUID = cached.uid, !cachedUID.isEmpty,
              let cookieHeader = cookieStore.cookieHeader(for: "api.bilibili.com"),
              let currentUID = AuthService.uid(fromCookieHeader: cookieHeader),
              currentUID == cachedUID else {
            return nil
        }
        return cached
    }

    private static func uid(fromCookieHeader header: String) -> String? {
        for part in header.split(separator: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let equals = trimmed.firstIndex(of: "=") else { continue }
            let name = String(trimmed[..<equals]).trimmingCharacters(in: .whitespaces)
            if name == "DedeUserID" {
                let value = String(trimmed[trimmed.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
                return value.isEmpty ? nil : value
            }
        }
        return nil
    }
}
