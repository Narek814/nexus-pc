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
    }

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

    public init(scenario: Scenario = .success, signedIn: AccountSnapshot? = nil,
                delay: Duration = .milliseconds(700), now: @escaping @Sendable () -> Date = { Date() }) {
        self.scenario = scenario
        self.account = signedIn
        self.delay = delay
        self.now = now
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
#endif
