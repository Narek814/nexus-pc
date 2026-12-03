#if DEBUG
import Foundation

/// Deterministic `AccountService` for previews, tests and Debug builds without an account server
/// configuration. Never contacts a server. Compiled only in Debug: Release binaries do not contain it.
public actor FakeAccountService: AccountService {
    /// What the next calls do. Each scenario changes only the calls it is named after; the rest succeed.
    public enum Scenario: String, CaseIterable, Sendable {
        case success
        case credentials
        case signUpFailed
        case weakPassword
        case needsTotp
        case totpInvalid
        case needsEmailConfirmation
        case offline
        case rateLimited
        case appleCancelled
        case appleFailed
        /// Reset link with two-step verification on: `setNewPassword` needs a TOTP code.
        case resetNeedsTotp
        case `internal`
        /// A8: the account has no PCs (`listPcs` → `[]`).
        case noPcs
        /// A8a: one `pc.rebound` (`success` has no events: the empty state).
        case eventRebound
        /// A8a: twelve `pc.rebound` (badge "9+", A5 card with a count), one with an empty name.
        case eventsMany
        /// A8a: one `pc.rebound` plus kinds the app does not know (they must not show).
        case eventsUnknownKind
        /// A9: deletion succeeds (`success` deletes too).
        case deleteSuccess
        /// A9: the server wants a fresh sign-in (`reauth.required`).
        case deleteReauthRequired
        /// A9: `rate.limited` from delete-account.
        case deleteRateLimited
        /// A9: the first delete → `.internal`, the next one succeeds.
        case deleteInternal
        /// A9: two-step verification on: no code → `.totpRequired`, `deleteTotpCode` → success.
        case deleteNeedsTotp
        /// A9 Apple: `apple.code_required`.
        case deleteAppleCodeRequired
        /// A9 Apple: `apple.code_invalid` (nothing deleted).
        case deleteAppleCodeInvalid
        /// A9 Apple: deleted, `apple_revoke: "failed"`.
        case deleteAppleRevokeFailed
        /// A9: deleted, `subscription_active: true`.
        case deleteSubscriptionActive
        /// A10: `appstore-verify` answers `appstore.account_mismatch` (`success` grants Pro).
        case appStoreMismatch
    }

    /// The only code `deleteNeedsTotp` accepts.
    public static let deleteTotpCode = "123456"

    /// A9 steps in call order (`reauth`, `totp`, `delete`), for tests. No secrets are recorded.
    public private(set) var deleteSteps: [String] = []
    private var deleteAttempts = 0

    /// Placeholder account id for the A8a "seen" mark in Debug.
    public static let sampleAccountId = "00000000-0000-4000-8000-00000000fa4e"

    /// Token value that `setNewPassword` treats as an expired link.
    public static let expiredResetToken = "expired"
    public static let rateLimitRetryAfter = 30
    /// Placeholder data for previews; not a real account or key.
    public static let sampleEmail = "name@example.com"
    public static let sampleSecret = "JBSWY3DPEHPK3PXP"

    public private(set) var scenario: Scenario
    private let delay: Duration
    private let now: @Sendable () -> Date
    private var account: AccountSnapshot?
    private var pendingEmail: String?
    private var pendingMethod: SignInMethod = .password

    /// A8 list in memory; created on first use.
    private var pcs: [AccountPc]?
    private var pairedPcId: UUID?

    /// `pairedPcId`: the locally paired PC, so "GAMING-PC" shows as paired with this iPhone.
    public init(scenario: Scenario = .success, signedIn: AccountSnapshot? = nil,
                delay: Duration = .milliseconds(700), now: @escaping @Sendable () -> Date = { Date() },
                pairedPcId: UUID? = nil) {
        self.scenario = scenario
        self.account = signedIn
        self.delay = delay
        self.now = now
        self.pairedPcId = pairedPcId
    }

    /// Debug screens learn the paired PC later than the fake is made; only affects a list not built yet.
    public func setPairedPcId(_ pcId: UUID?) {
        guard pcs == nil else { return }
        pairedPcId = pcId
    }

    public func setScenario(_ scenario: Scenario) {
        self.scenario = scenario
    }

    // MARK: AccountService

    public func signUp(email: String, password: String) async throws {
        try await common()
        if scenario == .signUpFailed { throw AccountError.signUpFailed }
        if scenario == .weakPassword || AccountForms.passwordProblem(password) != nil { throw AccountError.weakPassword }
        pendingEmail = email
        pendingMethod = .password
    }

    public func signIn(email: String, password: String) async throws -> SignInResult {
        try await common()
        switch scenario {
        case .credentials: throw AccountError.credentials
        case .needsTotp, .totpInvalid:
            pendingEmail = email
            pendingMethod = .password
            return .needsTotp
        case .needsEmailConfirmation:
            pendingEmail = email
            return .needsEmailConfirmation
        default:
            signInNow(email: email, method: .password)
            return .signedIn
        }
    }

    public func verifyTotp(code: String) async throws {
        try await common()
        if scenario == .totpInvalid || AccountForms.normalizeTotp(code) == nil { throw AccountError.totpInvalid }
        signInNow(email: pendingEmail ?? Self.sampleEmail, method: .password, totp: true)
    }

    public func signInWithApple(identityToken: Data, nonce: String) async throws {
        try await common()
        if scenario == .appleCancelled { throw AccountError.appleCancelled }
        if scenario == .appleFailed { throw AccountError.appleFailed }
        signInNow(email: Self.sampleEmail, method: .apple)
    }

    /// No web sign-in against a fake server: the Google button reports `.googleFailed`, nothing pretends to work.
    public nonisolated func googleAuthorizeURL(verifier: String) -> URL? { nil }

    public func signInWithGoogle(callbackURL: URL, verifier: String) async throws {
        try await common()
        switch GoogleSignIn.parseCallback(callbackURL) {
        case .code: signInNow(email: Self.sampleEmail, method: .google)
        case let callback where callback.isAccessDenied: throw AccountError.googleCancelled
        default: throw AccountError.googleFailed
        }
    }

    public func deleteGoogleAccount(callbackURL: URL, verifier: String,
                                    totpCode: String?) async throws -> DeleteAccountResult {
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        deleteSteps.append("google")
        guard case .code = GoogleSignIn.parseCallback(callbackURL) else { throw AccountError.googleFailed }
        if scenario == .deleteNeedsTotp {
            guard let totpCode else { throw AccountError.totpRequired }
            deleteSteps.append("totp")
            guard AccountForms.normalizeTotp(totpCode) == Self.deleteTotpCode else { throw AccountError.totpInvalid }
        }
        deleteSteps.append("delete")
        deleteAttempts += 1
        switch scenario {
        case .deleteReauthRequired: throw AccountError.reauthRequired
        case .deleteRateLimited: throw AccountError.rateLimited(retryAfter: Self.rateLimitRetryAfter)
        case .deleteInternal where deleteAttempts == 1: throw AccountError.internal
        default: break
        }
        account = nil
        pendingEmail = nil
        pcs = nil
        return DeleteAccountResult(subscriptionActive: scenario == .deleteSubscriptionActive)
    }

    public func resendConfirmation(email: String) async throws {
        try await common()
        pendingEmail = email
    }

    public func checkEmailConfirmed() async throws -> Bool {
        try await common()
        if scenario == .needsEmailConfirmation { return false }
        signInNow(email: pendingEmail ?? Self.sampleEmail, method: .password)
        return true
    }

    public func requestPasswordReset(email: String) async throws {
        try await common()
    }

    public func setNewPassword(token: String, password: String, totpCode: String?) async throws {
        try await common()
        if token == Self.expiredResetToken { throw AccountError.authRequired }
        if scenario == .resetNeedsTotp {
            guard let totpCode else { throw AccountError.totpRequired }
            if AccountForms.normalizeTotp(totpCode) == nil { throw AccountError.totpInvalid }
        }
        if scenario == .weakPassword || AccountForms.passwordProblem(password) != nil { throw AccountError.weakPassword }
        let totp = scenario == .resetNeedsTotp || (account?.totpEnabled ?? false)
        signInNow(email: pendingEmail ?? Self.sampleEmail, method: .password, totp: totp)
    }

    public func changePassword(current: String, new: String) async throws {
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        if scenario == .credentials { throw AccountError.credentials }
        if scenario == .weakPassword || AccountForms.passwordProblem(new) != nil { throw AccountError.weakPassword }
    }

    public func beginTotpEnrollment() async throws -> TotpEnrollment {
        try await common()
        guard let account else { throw AccountError.authRequired }
        let label = account.email.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return TotpEnrollment(otpauthURI: "otpauth://totp/NexusPC:\(label)?secret=\(Self.sampleSecret)&issuer=NexusPC",
                              secret: Self.sampleSecret)
    }

    public func confirmTotpEnrollment(code: String) async throws {
        try await common()
        guard let current = account else { throw AccountError.authRequired }
        if scenario == .totpInvalid || AccountForms.normalizeTotp(code) == nil { throw AccountError.totpInvalid }
        account = Self.copy(current, totp: true, at: now())
    }

    public func disableTotp(code: String) async throws {
        try await common()
        guard let current = account else { throw AccountError.authRequired }
        if scenario == .totpInvalid || AccountForms.normalizeTotp(code) == nil { throw AccountError.totpInvalid }
        account = Self.copy(current, totp: false, at: now())
    }

    /// Local sign-out works offline too: only this fake's own state is cleared.
    public func signOut() async throws {
        try await Task.sleep(for: delay)
        account = nil
        pendingEmail = nil
    }

    public func signOutEverywhere() async throws {
        try await common()
        account = nil
        pendingEmail = nil
    }

    public func currentAccount() async throws -> AccountSnapshot? {
        try await common()
        guard let account else { return nil }
        let fresh = Self.copy(account, totp: account.totpEnabled, at: now())
        self.account = fresh
        return fresh
    }

    // MARK: A7 PC sign-in (deterministic codes, scenario-wide failures apply first)

    /// Placeholder PC name for previews; not a real PC.
    public static let samplePcName = "GAMING-PC"
    /// Describe → `rebind = false`.
    public static let pcCodeFirstLink = "22222222"
    /// Describe → `rebind = true`.
    public static let pcCodeRebind = "33333333"
    /// Describe succeeds (no `rebind`), approve → `.pcsLimit`.
    public static let pcCodeLimit = "44444444"

    public func describePcLogin(userCode: String) async throws -> PcLoginRequest {
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        switch PcLoginCode.normalize(userCode) {
        case Self.pcCodeFirstLink?:
            return PcLoginRequest(displayName: Self.samplePcName, requestedAt: now(), rebind: false)
        case Self.pcCodeRebind?:
            return PcLoginRequest(displayName: Self.samplePcName, requestedAt: now(), rebind: true)
        case Self.pcCodeLimit?:
            return PcLoginRequest(displayName: Self.samplePcName, requestedAt: now(), rebind: nil)
        default:
            throw AccountError.codeInvalid
        }
    }

    public func approvePcLogin(userCode: String) async throws {
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        switch PcLoginCode.normalize(userCode) {
        case Self.pcCodeFirstLink?, Self.pcCodeRebind?: return
        case Self.pcCodeLimit?: throw AccountError.pcsLimit
        default: throw AccountError.codeInvalid
        }
    }

    // MARK: A8 My Devices (in memory; scenario-wide failures apply first)

    /// Fixed id of "GAMING-PC" when no paired PC is given. Placeholder, not a real PC.
    public static let samplePcId = UUID(uuidString: "6F1C2A4E-0000-4000-8000-000000000001")!
    public static let officePcId = UUID(uuidString: "6F1C2A4E-0000-4000-8000-000000000002")!
    public static let longNamePcId = UUID(uuidString: "6F1C2A4E-0000-4000-8000-000000000003")!
    /// Rename to this name → `.pcNotFound`.
    public static let renameNotFoundName = "notfound"
    /// 64 code points with Cyrillic: the longest name the server accepts.
    public static let longPcName = String(String(repeating: "Длинное имя ПК ", count: 5).prefix(AccountPcName.maxScalars))

    public func listPcs() async throws -> [AccountPc] {
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        if scenario == .noPcs { return [] }
        return currentPcs()
    }

    public func renamePc(pcId: UUID, displayName: String) async throws -> AccountPc {
        guard let name = AccountPcName.validate(displayName) else { throw AccountError.badRequest }
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        var list = scenario == .noPcs ? [] : currentPcs()
        guard name != Self.renameNotFoundName, let index = list.firstIndex(where: { $0.pcId == pcId }) else {
            throw AccountError.pcNotFound
        }
        let old = list[index]
        let renamed = AccountPc(pcId: old.pcId, displayName: name, platform: old.platform,
                                addedAt: old.addedAt, lastSeenAt: old.lastSeenAt)
        list[index] = renamed
        pcs = list
        return renamed
    }

    public func unlinkPc(pcId: UUID) async throws {
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        var list = scenario == .noPcs ? [] : currentPcs()
        guard let index = list.firstIndex(where: { $0.pcId == pcId }) else { throw AccountError.pcNotFound }
        list.remove(at: index)
        pcs = list
    }

    /// Built as server JSON and parsed with `AccountEvent.parseList`, so unknown kinds go through the real filter.
    /// Dates are fixed (not `now`), so the "seen" mark keeps working across Debug launches.
    public func listEvents() async throws -> AccountEventList {
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        let base = Date(timeIntervalSince1970: 1_795_000_000) // 2026-11-18
        func row(_ id: Int, _ kind: String, _ name: Any, hoursAgo: Double) -> [String: Any] {
            let date = base.addingTimeInterval(-hoursAgo * 3600)
            return ["id": id, "kind": kind, "pc_display_name": name,
                    "created_at": ISO8601DateFormatter().string(from: date)]
        }
        var rows: [[String: Any]] = []
        switch scenario {
        case .eventRebound:
            rows = [row(1, "pc.rebound", Self.samplePcName, hoursAgo: 2)]
        case .eventsMany:
            rows = (1...12).map { row($0, "pc.rebound", $0 == 3 ? "\u{202E}\u{200B}" : "PC-\($0)", hoursAgo: Double($0)) }
        case .eventsUnknownKind:
            rows = [row(7, "pc.renamed", "OFFICE", hoursAgo: 1), row(6, "pc.rebound", "OFFICE", hoursAgo: 3),
                    row(5, "account.unknown", NSNull(), hoursAgo: 4)]
        default:
            rows = []
        }
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys])
        return AccountEventList(accountId: Self.sampleAccountId, events: try AccountEvent.parseList(data))
    }

    // MARK: A9 Delete account

    public func deleteAccount(password: String, totpCode: String?) async throws {
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        deleteSteps.append("reauth")
        if scenario == .credentials || password.isEmpty { throw AccountError.credentials }
        if scenario == .deleteNeedsTotp {
            guard let totpCode else { throw AccountError.totpRequired }
            deleteSteps.append("totp")
            guard AccountForms.normalizeTotp(totpCode) == Self.deleteTotpCode else { throw AccountError.totpInvalid }
        }
        deleteSteps.append("delete")
        deleteAttempts += 1
        switch scenario {
        case .deleteReauthRequired: throw AccountError.reauthRequired
        case .deleteRateLimited: throw AccountError.rateLimited(retryAfter: Self.rateLimitRetryAfter)
        case .deleteInternal where deleteAttempts == 1: throw AccountError.internal
        default: break
        }
        account = nil
        pendingEmail = nil
        pcs = nil
    }

    /// The authorization code is not recorded (steps only).
    public func deleteAppleAccount(identityToken: Data, nonce: String,
                                   authorizationCode: String, totpCode: String?) async throws -> DeleteAccountResult {
        try await common()
        guard account != nil else { throw AccountError.authRequired }
        deleteSteps.append("apple")
        if scenario == .appleCancelled { throw AccountError.appleCancelled }
        if scenario == .appleFailed || authorizationCode.isEmpty { throw AccountError.appleFailed }
        if scenario == .deleteNeedsTotp {
            guard let totpCode else { throw AccountError.totpRequired }
            deleteSteps.append("totp")
            guard AccountForms.normalizeTotp(totpCode) == Self.deleteTotpCode else { throw AccountError.totpInvalid }
        }
        deleteSteps.append("delete")
        deleteAttempts += 1
        switch scenario {
        case .deleteReauthRequired: throw AccountError.reauthRequired
        case .deleteAppleCodeRequired: throw AccountError.appleCodeRequired
        case .deleteAppleCodeInvalid: throw AccountError.appleCodeInvalid
        case .deleteRateLimited: throw AccountError.rateLimited(retryAfter: Self.rateLimitRetryAfter)
        case .deleteInternal where deleteAttempts == 1: throw AccountError.internal
        default: break
        }
        account = nil
        pendingEmail = nil
        pcs = nil
        return DeleteAccountResult(appleRevokeFailed: scenario == .deleteAppleRevokeFailed,
                                   subscriptionActive: scenario == .deleteSubscriptionActive)
    }

    private func currentPcs() -> [AccountPc] {
        if let pcs { return pcs }
        let today = now()
        let day: TimeInterval = 24 * 60 * 60
        let list = [
            AccountPc(pcId: pairedPcId ?? Self.samplePcId, displayName: Self.samplePcName, platform: "windows",
                      addedAt: today.addingTimeInterval(-27 * day), lastSeenAt: today),
            AccountPc(pcId: Self.officePcId, displayName: "OFFICE", platform: "windows",
                      addedAt: today.addingTimeInterval(-10 * day), lastSeenAt: nil),
            AccountPc(pcId: Self.longNamePcId, displayName: Self.longPcName, platform: "windows",
                      addedAt: today.addingTimeInterval(-2 * day), lastSeenAt: today.addingTimeInterval(-day)),
        ]
        pcs = list
        return list
    }

    // MARK: Helpers

    /// Delay for the loading state, then the scenario-wide failures.
    private func common() async throws {
        try await Task.sleep(for: delay)
        switch scenario {
        case .offline: throw AccountError.offline
        case .rateLimited: throw AccountError.rateLimited(retryAfter: Self.rateLimitRetryAfter)
        case .internal: throw AccountError.internal
        default: break
        }
    }

    private func signInNow(email: String, method: SignInMethod, totp: Bool = false) {
        account = AccountSnapshot(email: email, signInMethod: method, plan: .free, totpEnabled: totp, fetchedAt: now())
        pendingEmail = nil
    }

    private static func copy(_ account: AccountSnapshot, totp: Bool, at date: Date) -> AccountSnapshot {
        AccountSnapshot(email: account.email, signInMethod: account.signInMethod, plan: account.plan,
                        totpEnabled: totp, fetchedAt: date)
    }
}

// A10 in Debug with `NexusPC.storekit`: verify grants Pro to the signed-in fake account (no server).
extension FakeAccountService: AppStoreVerifying {
    public func accountUserId() async -> UUID? {
        account == nil ? nil : UUID(uuidString: Self.sampleAccountId)
    }

    public func verifyAppStoreTransaction(id: UInt64) async throws -> AppStoreEntitlement {
        try await common()
        guard let current = account else { throw AccountError.authRequired }
        if scenario == .appStoreMismatch { throw AccountError.appStoreAccountMismatch }
        account = AccountSnapshot(email: current.email, signInMethod: current.signInMethod, plan: .pro,
                                  totpEnabled: current.totpEnabled, fetchedAt: now())
        return AppStoreEntitlement(plan: .pro, state: "active", expires: nil)
    }
}
#endif
