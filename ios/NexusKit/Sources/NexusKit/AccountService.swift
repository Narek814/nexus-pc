import Foundation

// Account server interface for the iPhone (docs/design/ios-account.md, A1–A6). No networking here:
// the real client comes with E6-ACC-1b. Tokens and sessions never cross this interface.

/// Result of an email + password sign-in.
public enum SignInResult: Equatable, Sendable {
    case signedIn
    /// Two-step verification is on: call `verifyTotp`.
    case needsTotp
    /// The email is not confirmed yet: show A2.
    case needsEmailConfirmation
}

public enum SignInMethod: String, Equatable, Sendable {
    case password
    case apple
    case google
}

/// Plan shown on Account (ios-screens.md, section 3): active/grace → Pro; expired/revoked/none → Free.
public enum AccountPlan: String, Equatable, Sendable {
    case free
    case pro

    /// Maps the server's `entitlementState`; unknown values are treated as Free.
    public init(entitlementState: String) {
        switch entitlementState {
        case "active", "grace": self = .pro
        default: self = .free
        }
    }
}

/// What the app knows about the signed-in account. Email is shown only on the Account screen.
public struct AccountSnapshot: Equatable, Sendable {
    public let email: String
    public let signInMethod: SignInMethod
    public let plan: AccountPlan
    public let totpEnabled: Bool
    /// When this snapshot came from the server (shown as `account.cachedAt` while offline).
    public let fetchedAt: Date

    public init(email: String, signInMethod: SignInMethod, plan: AccountPlan, totpEnabled: Bool, fetchedAt: Date) {
        self.email = email
        self.signInMethod = signInMethod
        self.plan = plan
        self.totpEnabled = totpEnabled
        self.fetchedAt = fetchedAt
    }

    public init(email: String, signInMethod: SignInMethod, entitlementState: String, totpEnabled: Bool, fetchedAt: Date) {
        self.init(email: email, signInMethod: signInMethod, plan: AccountPlan(entitlementState: entitlementState),
                  totpEnabled: totpEnabled, fetchedAt: fetchedAt)
    }
}

/// Data to add the account to an authenticator app.
/// `description` and `debugDescription` never contain the key or the URI (I3): safe in logs and `print`.
public struct TotpEnrollment: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let otpauthURI: String
    public let secret: String

    public init(otpauthURI: String, secret: String) {
        self.otpauthURI = otpauthURI
        self.secret = secret
    }

    public var description: String { "TotpEnrollment(<redacted>)" }
    public var debugDescription: String { description }
}

/// Errors the screens show. Deliberately neutral: none of them tells whether an account exists.
public enum AccountError: Error, Equatable, Sendable {
    /// Wrong email or password (one text for both).
    case credentials
    /// Sign-up failed, including "email already taken" (not revealed).
    case signUpFailed
    case weakPassword
    case totpInvalid
    /// Сброс по ссылке: нужен код TOTP (aal2) до смены пароля.
    case totpRequired
    case emailNotConfirmed
    case offline
    /// `rate.limited`; `retryAfter` in seconds when the server sends it.
    case rateLimited(retryAfter: Int?)
    case appleFailed
    /// The user closed the Apple sheet: nothing is shown.
    case appleCancelled
    /// `auth.required`: the account session ended; for `setNewPassword` — the link is no longer valid.
    case authRequired
    case `internal`
    /// `code.invalid`: the PC sign-in code is wrong, expired or used (one text for all).
    case codeInvalid
    /// `pcs.limit`: the account already has the maximum number of PCs (approve).
    case pcsLimit
    /// `bad.request`: the server did not accept the request or its answer could not be read.
    case badRequest
    /// `pc.not_found`: the PC is not (or no longer) in this account (A8 rename / remove).
    case pcNotFound
    /// `reauth.required`: the server wants a fresh sign-in (A9 delete); the password must be entered again.
    case reauthRequired
    /// `appstore.account_mismatch` (appstore-verify): the App Store purchase belongs to another Nexus account.
    case appStoreAccountMismatch
    /// `appstore.unavailable` (appstore-verify): the App Store could not confirm the purchase right now.
    case appStoreUnavailable
    /// `apple.code_required` (delete-account): an Apple account must send a fresh Apple authorization code.
    case appleCodeRequired
    /// `apple.code_invalid` (delete-account): the Apple code is expired, used or from another Apple ID.
    /// Nothing is deleted; the user signs in with Apple again.
    case appleCodeInvalid
    /// A9 Apple re-sign-in returned a different user than the signed-in account (another Apple ID).
    /// Nothing is deleted and nothing local is cleared.
    case appleAccountMismatch
    /// Sign in with Google failed (bad callback, refused code, server error). Server texts are never shown.
    case googleFailed
    /// The user closed the Google web sheet or declined on the Google page: nothing is shown.
    case googleCancelled
    /// A9 Google re-sign-in returned a different user than the signed-in account (another Google account).
    /// Nothing is deleted and nothing local is cleared.
    case googleAccountMismatch
}

/// Account operations. Every call may throw `AccountError`.
public protocol AccountService: Sendable {
    func signUp(email: String, password: String) async throws
    func signIn(email: String, password: String) async throws -> SignInResult
    func verifyTotp(code: String) async throws
    func signInWithApple(identityToken: Data, nonce: String) async throws
    func resendConfirmation(email: String) async throws
    /// `true` once the email is confirmed (then the user is signed in).
    func checkEmailConfirmed() async throws -> Bool
    /// Always succeeds the same way whether or not the account exists.
    func requestPasswordReset(email: String) async throws
    /// With two-step verification on: `.totpRequired` until `totpCode` is given, `.totpInvalid` for a wrong one.
    func setNewPassword(token: String, password: String, totpCode: String?) async throws
    func changePassword(current: String, new: String) async throws
    func beginTotpEnrollment() async throws -> TotpEnrollment
    func confirmTotpEnrollment(code: String) async throws
    func disableTotp(code: String) async throws
    /// Local sign-out of this iPhone. Does not touch paired PCs.
    func signOut() async throws
    /// Ends every session of the account (other iPhones, website). PCs stay linked.
    func signOutEverywhere() async throws
    /// `nil` when signed out.
    func currentAccount() async throws -> AccountSnapshot?
    /// A7 step 1 (`pc-login-describe`): what the PC with this code reported. The code is normalized first.
    func describePcLogin(userCode: String) async throws -> PcLoginRequest
    /// A7 step 2 (`pc-login-approve`): links the PC to the account. Call only after describing the same code.
    func approvePcLogin(userCode: String) async throws
    /// A8: the account's PCs (`my_pcs`), oldest link first.
    func listPcs() async throws -> [AccountPc]
    /// A8: renames a PC of this account; only `display_name` changes. Invalid name → `.badRequest`, nothing sent.
    func renamePc(pcId: UUID, displayName: String) async throws -> AccountPc
    /// A8 (`pc-unlink`): removes the PC from the account. Pairing with this iPhone is not touched.
    func unlinkPc(pcId: UUID) async throws
    /// A8a (`account_events`): the account's notifications, newest first, at most 50; unknown kinds dropped.
    func listEvents() async throws -> AccountEventList
    /// A9 (`delete-account`, docs/API.md): a fresh sign-in with `password` (and `totpCode` when two-step
    /// verification is on), then deletion right away. Without a needed code → `.totpRequired`, nothing deleted.
    /// On success the account data on this iPhone is cleared; pairings with PCs and the device key are not touched.
    func deleteAccount(password: String, totpCode: String?) async throws
    /// A9 for Sign in with Apple accounts (E7-3): a fresh Apple sign-in (`identityToken` + raw `nonce`), then
    /// `delete-account` with `authorizationCode` right away. The code is one-time: never stored or logged.
    /// The fresh session is never stored. On success the account data on this iPhone is cleared.
    /// With a verified TOTP factor the fresh session is raised to aal2 with `totpCode` first (delete-account needs
    /// aal2): no code → `.totpRequired`, wrong code → `.totpInvalid`; nothing deleted, and the Apple code is not
    /// sent, so the next try needs a new Apple sign-in.
    func deleteAppleAccount(identityToken: Data, nonce: String, authorizationCode: String,
                            totpCode: String?) async throws -> DeleteAccountResult
    /// G-2: the Supabase authorize URL for the web sign-in with Google (PKCE S256 of `verifier`).
    /// `nil` → Google sign-in is not available (the debug fake service).
    func googleAuthorizeURL(verifier: String) -> URL?
    /// G-2: the `nexuspc://auth-callback` URL from the web sheet plus the same attempt's `verifier` →
    /// `grant_type=pkce`. Handled like `signInWithApple`: with two-step verification on, the aal1 session is
    /// ended and `.googleFailed` is thrown. Google's `provider_token` / `provider_refresh_token` are never stored.
    func signInWithGoogle(callbackURL: URL, verifier: String) async throws
    /// A9 for Google accounts: a fresh Google sign-in (callback + verifier), the same user check as Apple
    /// (another Google account → `.googleAccountMismatch`, nothing deleted), then `delete-account` with `{}`.
    func deleteGoogleAccount(callbackURL: URL, verifier: String, totpCode: String?) async throws -> DeleteAccountResult
}

public extension AccountService {
    /// Reset without a TOTP code (first try).
    func setNewPassword(token: String, password: String) async throws {
        try await setNewPassword(token: token, password: password, totpCode: nil)
    }
}
