import Accessibility
import AuthenticationServices
import Foundation
import NexusKit
import Observation

/// Whether More shows the Account row (E5-3). The account server comes from Info.plist
/// (`NexusAccountURL`, `NexusAccountAnonKey`; empty in the repository).
/// - Release: shown only with a configuration (real server).
/// - Debug without a configuration: `FakeAccountService`; with one: the real server, no scenario switch.
enum AccountFeature {
    static let config = AccountConfig(infoDictionary: Bundle.main.infoDictionary)

    /// The real account server is configured (for the first-launch barrier, E6-NAV-2).
    static var isLive: Bool { config != nil }

    #if DEBUG
    static var isAvailable: Bool { true }
    #else
    static var isAvailable: Bool { isLive }
    #endif
}

/// Links from Info.plist (`NexusTermsURL`, `NexusPrivacyURL`, `NexusSupportURL`). No value → no link.
enum AccountLinks {
    static var terms: URL? { url(forKey: "NexusTermsURL") }
    static var privacy: URL? { url(forKey: "NexusPrivacyURL") }
    static var support: URL? { url(forKey: "NexusSupportURL") }

    private static func url(forKey key: String) -> URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
              !value.isEmpty,
              let url = URL(string: value),
              url.scheme == "https" else { return nil }
        return url
    }
}

/// State of the account screens A1–A6 (docs/design/ios-account.md). Holds no tokens: those stay
/// behind `AccountService`. Never touches paired PCs, `KeychainStore` or `DeviceIdentity`.
@MainActor
@Observable
final class AccountModel {
    enum Mode: Equatable { case signUp, signIn }
    enum Route: Hashable { case verifyEmail, totp, reset }

    let service: any AccountService
    #if DEBUG
    /// The same instance as `service` when it is the fake (scenario switch in Debug).
    let fake: FakeAccountService?
    #endif

    // MARK: A5 Account
    private(set) var snapshot: AccountSnapshot?
    /// How many times the account server confirmed a purchase or a restore in this run (`RootTabView` then asks
    /// the PC to renew its plan).
    private(set) var serverConfirmations = 0
    private(set) var hasLoaded = false
    private(set) var isLoadingAccount = false
    /// Last refresh failed for lack of internet: `snapshot` (if any) is the last known one.
    private(set) var isOffline = false
    private(set) var accountError: LocalizedStringResource?
    private(set) var isSigningOut = false
    var isSignInPresented = false
    /// A1 sheet opened by an email link from outside the Account screen (shown by `RootTabView`).
    var isLinkSheetPresented = false
    var toast: LocalizedStringResource?

    // MARK: A1 Sign in / sign up
    var mode: Mode = .signUp
    var email = ""
    var password = ""
    var path: [Route] = []
    private(set) var isSubmitting = false
    private(set) var signInError: LocalizedStringResource?
    private(set) var passwordError: LocalizedStringResource?
    /// "Couldn't create an account…": offer "Sign In" next to the neutral text.
    private(set) var offerSignIn = false
    private(set) var isFormOffline = false
    /// `rate.limited`: submit buttons stay disabled until `retryAfter` passes.
    private(set) var isRateLimited = false
    private var appleNonce: AppleSignInNonce?
    /// PKCE verifier of the current Google sign-in attempt (G-2): memory only, dropped when the attempt ends.
    private var googleVerifier: String?

    // MARK: A2 Confirm email
    private(set) var pendingEmail = ""
    private(set) var resendAvailableAt: Date?
    private(set) var isCheckingEmail = false
    private(set) var isResending = false
    private(set) var verifyError: LocalizedStringResource?

    // MARK: A3 Reset password
    var resetEmail = ""
    private(set) var resetSent = false
    /// Code from the reset link (`nexuspc://auth/reset`); nil → step 1.
    var resetToken: String?
    var newPassword = ""
    var repeatPassword = ""
    private(set) var resetError: LocalizedStringResource?
    private(set) var newPasswordError: LocalizedStringResource?
    private(set) var repeatPasswordError: LocalizedStringResource?
    private(set) var resetExpired = false
    private(set) var isResetting = false
    /// The account has two-step verification on: the reset needs a TOTP code too (M2).
    private(set) var resetNeedsTotp = false
    var resetTotpCode = ""
    private(set) var resetTotpError: LocalizedStringResource?

    // MARK: A4 TOTP
    var totpCode = ""
    private(set) var totpError: LocalizedStringResource?
    private(set) var isVerifyingTotp = false

    // MARK: A6 Security
    var currentPassword = ""
    var changedPassword = ""
    var changedPasswordRepeat = ""
    private(set) var changePasswordError: LocalizedStringResource?
    private(set) var currentPasswordError: LocalizedStringResource?
    private(set) var changedPasswordError: LocalizedStringResource?
    private(set) var changedRepeatError: LocalizedStringResource?
    private(set) var isChangingPassword = false
    private(set) var passwordChanged = false
    private(set) var enrollment: TotpEnrollment?
    private(set) var isSecurityBusy = false
    private(set) var securityError: LocalizedStringResource?
    var securityCode = ""
    private(set) var securityCodeError: LocalizedStringResource?
    private(set) var totpEnabledJustNow = false

    // MARK: A9 Delete account
    /// `.done`: deleted, with notices to read (Apple access not revoked, subscription still active).
    enum DeleteStep: Equatable { case overview, reauth, done }
    /// 200 answer of the last successful deletion (notices only; no secrets).
    private(set) var deleteResult: DeleteAccountResult?
    /// Nonce for the Apple re-sign-in of A9 (memory only).
    private var appleDeleteNonce: AppleSignInNonce?
    /// PKCE verifier of the Google re-sign-in of A9 (memory only, one attempt).
    private var googleDeleteVerifier: String?
    private(set) var deleteStep: DeleteStep = .overview
    var deletePassword = ""
    var deleteTotpCode = ""
    /// The server asked for a TOTP code during the re-sign-in.
    private(set) var deleteNeedsTotp = false
    private(set) var deleteError: LocalizedStringResource?
    /// Error next to the code field (`.totpInvalid`).
    private(set) var deleteTotpError: LocalizedStringResource?
    /// `.internal`: "Try Again" sends the same password again (deletion is safe to repeat).
    private(set) var deleteCanRetry = false
    private(set) var isDeleteOffline = false
    private(set) var isDeleting = false
    /// Deletion finished; the view closes itself.
    private(set) var accountDeleted = false

    /// A8a notifications and the A5 badge (memory cache for the app run).
    let events: AccountEventsModel

    // MARK: A10 Pro purchase (StoreKit 2, E7-4)
    enum ProductsState: Equatable { case idle, loading, loaded([StoreProduct]), failed }
    private(set) var productsState: ProductsState = .idle
    private(set) var isPurchasing = false
    private(set) var isRestoring = false
    /// Last purchase / restore message shown under the buttons; `nil` → nothing.
    private(set) var purchaseMessage: LocalizedStringResource?
    /// Ask to Buy / extra confirmation: waiting, Pro is not granted.
    private(set) var purchasePending = false
    /// StoreKit has a local Pro subscription. A hint only ("updating" text, the Manage link); Pro itself comes
    /// from the server.
    private(set) var hasLocalProHint = false
    var isManageSubscriptionsPresented = false
    /// `nil` when there is no StoreKit or the account service cannot verify purchases: buying is off.
    private let purchases: PurchaseCoordinator?
    private let store: (any StoreService)?
    private var updatesTask: Task<Void, Never>?

    init(service: any AccountService, store: (any StoreService)? = nil) {
        self.service = service
        #if DEBUG
        self.fake = service as? FakeAccountService
        #endif
        self.events = AccountEventsModel(service: service)
        self.store = store
        if let store, let verifier = service as? AppStoreVerifying {
            self.purchases = PurchaseCoordinator(store: store, verifier: verifier)
        } else {
            self.purchases = nil
        }
        events.account = self
    }

    /// The one app-wide model: More → Account and email links (`RootTabView`) use the same instance.
    /// The StoreKit listener starts here, at app launch.
    static let shared: AccountModel? = {
        if let config = AccountFeature.config {
            let model = AccountModel(service: GoTrueAccountService(config: config, store: KeychainAccountSessionStore()),
                                     store: StoreKitStoreService())
            model.startStoreListener()
            return model
        }
        #if DEBUG
        // Debug without a server: the fake grants Pro on verify (StoreKit Configuration `NexusPC.storekit`).
        let model = AccountModel(service: FakeAccountService(), store: StoreKitStoreService())
        model.startStoreListener()
        return model
        #else
        return nil // Release without an account server: no Account row
        #endif
    }()

    /// The app's account model, or `nil` when there is no account server (Release without configuration).
    static func makeDefault() -> AccountModel? {
        shared
    }

    #if DEBUG
    /// Debug builds and previews: fake server with a chosen scenario.
    static func debug(_ scenario: FakeAccountService.Scenario = .success, signedIn: AccountSnapshot? = nil) -> AccountModel {
        AccountModel(service: FakeAccountService(scenario: scenario, signedIn: signedIn))
    }

    func setScenario(_ scenario: FakeAccountService.Scenario) async {
        await fake?.setScenario(scenario)
    }
    #endif

    // MARK: - Derived

    var canSubmit: Bool {
        AccountForms.isFilled(email, password) && !isSubmitting && !isRateLimited && !isFormOffline
    }

    var isAppleUser: Bool { snapshot?.signInMethod == .apple }
    var isGoogleUser: Bool { snapshot?.signInMethod == .google }
    /// No password of its own (Apple or Google): A6 has no password settings, A9 re-signs in with the provider.
    var isProviderUser: Bool { isAppleUser || isGoogleUser }

    /// Account state for the first-launch barrier (`OnboardingGate`, E6-NAV-2).
    var presence: AccountPresence {
        if snapshot != nil { return .signedIn }
        if !hasLoaded || isLoadingAccount { return .loading }
        if isOffline { return .unknownOffline }
        if accountError != nil { return .unknownError }
        return .signedOut
    }

    // MARK: - A5

    func refresh() async {
        isLoadingAccount = true
        defer {
            isLoadingAccount = false
            hasLoaded = true
        }
        do {
            snapshot = try await service.currentAccount()
            isOffline = false
            accountError = nil
        } catch let error as AccountError {
            switch error {
            case .offline:
                isOffline = true
            case .authRequired:
                snapshot = nil
                isOffline = false
            default:
                accountError = Self.message(for: error)
            }
        } catch {
            accountError = "account.error.internal"
        }
    }

    /// A5 open / pull-to-refresh: the account, then the notifications for the badge and the card (signed in only).
    func refreshWithEvents() async {
        await refresh()
        guard snapshot != nil else { return }
        await events.loadForBadge()
    }

    func presentSignIn() {
        resetForm(keepEmail: false)
        mode = .signIn
        isSignInPresented = true
    }

    /// Local sign-out. Paired PCs, the Keychain and the device key are not touched.
    func signOut() async {
        isSigningOut = true
        defer { isSigningOut = false }
        try? await service.signOut()
        clearAccountState()
        events.forget() // the "seen" mark goes with the sign-out (ios-account.md 2.9a)
    }

    // MARK: - A1

    func toggleMode() {
        mode = (mode == .signUp) ? .signIn : .signUp
        clearSignInErrors()
    }

    func switchToSignIn() {
        mode = .signIn
        clearSignInErrors()
    }

    func submit() async {
        guard canSubmit else { return }
        clearSignInErrors()
        let normalized = AccountForms.normalizeEmail(email)
        email = normalized
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            switch mode {
            case .signUp:
                try await service.signUp(email: normalized, password: password)
                pendingEmail = normalized
                path.append(.verifyEmail)
            case .signIn:
                switch try await service.signIn(email: normalized, password: password) {
                case .signedIn:
                    await finishSignIn()
                case .needsTotp:
                    totpCode = ""
                    totpError = nil
                    path.append(.totp)
                case .needsEmailConfirmation:
                    pendingEmail = normalized
                    path.append(.verifyEmail)
                }
            }
        } catch {
            handleSignInError(error)
        }
    }

    /// "Try Again" on the offline card: send the same form again.
    func retryAfterOffline() async {
        isFormOffline = false
        await submit()
    }

    // Sign in with Apple: the hashed nonce goes to Apple, the raw one to the account server.
    func prepareAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        clearSignInErrors()
        let nonce = AppleSignInNonce.random()
        appleNonce = nonce
        request.requestedScopes = [.email]
        request.nonce = nonce.hashed
    }

    func completeApple(_ result: Result<ASAuthorization, Error>) async {
        switch result {
        case let .failure(error):
            if let authError = error as? ASAuthorizationError, authError.code == .canceled { return }
            signInError = "account.error.apple"
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken,
                  let nonce = appleNonce else {
                signInError = "account.error.apple"
                return
            }
            isSubmitting = true
            defer { isSubmitting = false }
            do {
                try await service.signInWithApple(identityToken: token, nonce: nonce.raw)
                appleNonce = nil
                await finishSignIn()
            } catch {
                handleSignInError(error)
            }
        }
    }

    // Sign in with Google (G-2): web sheet + PKCE. A new verifier for every attempt, kept only until it ends.

    /// The URL for the web sheet, or `nil` (error shown) when Google sign-in is not available.
    func beginGoogleSignIn() -> URL? {
        clearSignInErrors()
        let verifier = PKCE.makeVerifier()
        guard let url = service.googleAuthorizeURL(verifier: verifier) else {
            googleVerifier = nil
            signInError = "account.error.google"
            return nil
        }
        googleVerifier = verifier
        return url
    }

    /// `result`: the callback URL from `ASWebAuthenticationSession`, or its error (cancel shows nothing).
    func completeGoogle(_ result: Result<URL, Error>) async {
        let verifier = googleVerifier
        googleVerifier = nil
        switch result {
        case let .failure(error):
            if Self.isWebSheetCancel(error) { return }
            signInError = "account.error.google"
        case let .success(url):
            guard let verifier else {
                signInError = "account.error.google"
                return
            }
            isSubmitting = true
            defer { isSubmitting = false }
            do {
                try await service.signInWithGoogle(callbackURL: url, verifier: verifier)
                await finishSignIn()
            } catch {
                handleSignInError(error)
            }
        }
    }

    static func isWebSheetCancel(_ error: Error) -> Bool {
        (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
    }

    // MARK: - A2

    func checkEmailConfirmed() async {
        verifyError = nil
        isCheckingEmail = true
        defer { isCheckingEmail = false }
        do {
            if try await service.checkEmailConfirmed() {
                await finishSignIn()
            } else {
                toast = "account.verify.notYet"
            }
        } catch {
            verifyError = Self.message(for: error, offline: "onboarding.account.offline")
            applyRateLimit(error)
        }
    }

    func resendConfirmation() async {
        verifyError = nil
        isResending = true
        defer { isResending = false }
        do {
            try await service.resendConfirmation(email: pendingEmail)
            resendAvailableAt = Date().addingTimeInterval(TimeInterval(AccountForms.resendCooldownSeconds))
        } catch {
            verifyError = Self.message(for: error, offline: "onboarding.account.offline")
            applyRateLimit(error)
        }
    }

    /// Back to A1 with the email filled in.
    func changeEmail() {
        email = pendingEmail
        password = ""
        mode = .signUp
        path.removeAll()
    }

    // MARK: - A3

    func openReset() {
        resetEmail = email
        resetSent = false
        resetError = nil
        path.append(.reset)
    }

    func requestReset() async {
        resetError = nil
        isResetting = true
        defer { isResetting = false }
        do {
            try await service.requestPasswordReset(email: AccountForms.normalizeEmail(resetEmail))
            resetSent = true
        } catch let error as AccountError {
            switch error {
            case .offline, .rateLimited, .internal:
                resetError = Self.message(for: error, offline: "onboarding.account.offline")
                applyRateLimit(error)
            default:
                // Anything else must not tell whether the account exists: same answer.
                resetSent = true
            }
        } catch {
            resetSent = true
        }
    }

    func saveNewPassword() async {
        guard let token = resetToken else { return }
        newPasswordError = nil
        repeatPasswordError = nil
        resetError = nil
        if AccountForms.passwordProblem(newPassword) != nil {
            newPasswordError = "account.error.weakPassword"
            return
        }
        if !AccountForms.passwordsMatch(newPassword, repeatPassword) {
            repeatPasswordError = "account.error.passwordMismatch"
            return
        }
        var totpCode: String?
        if resetNeedsTotp {
            guard let code = AccountForms.normalizeTotp(resetTotpCode) else { return }
            totpCode = code
        }
        resetTotpError = nil
        isResetting = true
        defer { isResetting = false }
        do {
            try await service.setNewPassword(token: token, password: newPassword, totpCode: totpCode)
            newPassword = ""
            repeatPassword = ""
            resetToken = nil
            clearResetTotp()
            await finishSignIn()
            toast = "account.reset.done"
        } catch AccountError.totpRequired {
            // Not "the link has expired": ask for the code; the password fields stay filled.
            resetNeedsTotp = true
            resetTotpCode = ""
        } catch AccountError.totpInvalid {
            resetNeedsTotp = true
            resetTotpCode = ""
            resetTotpError = "account.error.totpInvalid"
        } catch AccountError.authRequired {
            resetExpired = true
            clearResetTotp()
        } catch AccountError.weakPassword {
            newPasswordError = "account.error.weakPassword"
        } catch {
            resetError = Self.message(for: error, offline: "onboarding.account.offline")
            applyRateLimit(error)
        }
    }

    /// "This link has expired" → back to step 1.
    func restartReset() {
        resetToken = nil
        resetExpired = false
        resetSent = false
        newPassword = ""
        repeatPassword = ""
        clearResetTotp()
    }

    /// Code field on A3 step 2: keeps digits only (same filter as A4).
    func resetTotpChanged() {
        let digits = AccountForms.totpDigits(resetTotpCode)
        if digits != resetTotpCode { resetTotpCode = digits }
    }

    private func clearResetTotp() {
        resetNeedsTotp = false
        resetTotpCode = ""
        resetTotpError = nil
    }

    // MARK: - Email links (nexuspc://auth/...)

    /// A link from an account email. Confirm → PKCE exchange → signed in (A2 closes).
    /// Reset → A3 step 2 with the code. A link that cannot be used here (no verifier on this iPhone,
    /// server error in the link) never signs in: confirm shows `account.verify.notYet`, reset `account.reset.expired`.
    func open(_ link: AuthLink) async {
        let handler = service as? AccountLinkHandling
        switch link.kind {
        case .confirm:
            guard let code = link.code, let handler, await handler.hasPendingVerifier(for: .confirm) else {
                presentForLink()
                toast = "account.verify.notYet"
                return
            }
            do {
                switch try await handler.confirmEmail(code: code) {
                case .signedIn:
                    await finishSignIn()
                case .needsTotp:
                    presentForLink()
                    totpCode = ""
                    totpError = nil
                    path = [.totp]
                case .needsEmailConfirmation:
                    presentForLink()
                    toast = "account.verify.notYet"
                }
            } catch AccountError.authRequired {
                presentForLink()
                toast = "account.verify.notYet"
            } catch {
                presentForLink()
                toast = Self.message(for: error, offline: "onboarding.account.offline")
            }
        case .reset:
            let usable: Bool
            if link.code != nil, let handler {
                usable = await handler.hasPendingVerifier(for: .reset)
            } else {
                usable = false
            }
            presentForLink()
            resetError = nil
            newPasswordError = nil
            repeatPasswordError = nil
            newPassword = ""
            repeatPassword = ""
            clearResetTotp()
            resetSent = false
            resetToken = link.code ?? ""
            resetExpired = !usable
            path = [.reset]
        }
    }

    /// Shows A1 if no account sheet is open; an open one (e.g. waiting on A2) is reused.
    private func presentForLink() {
        guard !isSignInPresented, !isLinkSheetPresented else { return }
        resetForm(keepEmail: true)
        mode = .signIn
        isLinkSheetPresented = true
    }

    // MARK: - A4

    /// Called on every change of the code field: submits by itself at 6 digits.
    func totpChanged() async {
        let digits = AccountForms.totpDigits(totpCode)
        if digits != totpCode { totpCode = digits }
        if AccountForms.normalizeTotp(digits) != nil, !isVerifyingTotp {
            await verifyTotp()
        }
    }

    func verifyTotp() async {
        guard let code = AccountForms.normalizeTotp(totpCode), !isVerifyingTotp else { return }
        totpError = nil
        isVerifyingTotp = true
        defer { isVerifyingTotp = false }
        do {
            try await service.verifyTotp(code: code)
            await finishSignIn()
        } catch {
            totpCode = ""
            totpError = Self.message(for: error, offline: "onboarding.account.offline")
            applyRateLimit(error)
        }
    }

    // MARK: - A6

    var canChangePassword: Bool {
        AccountForms.isFilled(currentPassword, changedPassword, changedPasswordRepeat) && !isChangingPassword
    }

    func beginChangePassword() {
        currentPassword = ""
        changedPassword = ""
        changedPasswordRepeat = ""
        changePasswordError = nil
        currentPasswordError = nil
        changedPasswordError = nil
        changedRepeatError = nil
        passwordChanged = false
    }

    func changePassword() async {
        currentPasswordError = nil
        changedPasswordError = nil
        changedRepeatError = nil
        changePasswordError = nil
        if AccountForms.passwordProblem(changedPassword) != nil {
            changedPasswordError = "account.error.weakPassword"
            return
        }
        if !AccountForms.passwordsMatch(changedPassword, changedPasswordRepeat) {
            changedRepeatError = "account.error.passwordMismatch"
            return
        }
        isChangingPassword = true
        defer { isChangingPassword = false }
        do {
            try await service.changePassword(current: currentPassword, new: changedPassword)
            currentPassword = ""
            changedPassword = ""
            changedPasswordRepeat = ""
            passwordChanged = true
            toast = "account.security.password.done"
        } catch AccountError.credentials {
            currentPasswordError = "account.error.credentials"
        } catch AccountError.weakPassword {
            changedPasswordError = "account.error.weakPassword"
        } catch {
            changePasswordError = Self.message(for: error)
            applyRateLimit(error)
            await signedOutIfNeeded(error)
        }
    }

    func startTotpEnrollment() async {
        securityError = nil
        securityCode = ""
        securityCodeError = nil
        totpEnabledJustNow = false
        isSecurityBusy = true
        defer { isSecurityBusy = false }
        do {
            enrollment = try await service.beginTotpEnrollment()
        } catch {
            securityError = Self.message(for: error)
            await signedOutIfNeeded(error)
        }
    }

    func confirmTotpEnrollment() async {
        guard let code = AccountForms.normalizeTotp(securityCode) else { return }
        securityCodeError = nil
        isSecurityBusy = true
        defer { isSecurityBusy = false }
        do {
            try await service.confirmTotpEnrollment(code: code)
            enrollment = nil
            securityCode = ""
            totpEnabledJustNow = true
            toast = "account.totp.setup.done"
            await refresh()
        } catch AccountError.totpInvalid {
            securityCode = ""
            securityCodeError = "account.error.totpInvalid"
        } catch {
            securityError = Self.message(for: error)
            await signedOutIfNeeded(error)
        }
    }

    /// Forget the key shown on screen (leaving setup).
    func cancelTotpEnrollment() {
        enrollment = nil
        securityCode = ""
        securityCodeError = nil
    }

    func prepareDisableTotp() {
        securityError = nil
        securityCode = ""
        securityCodeError = nil
    }

    func disableTotp() async -> Bool {
        guard let code = AccountForms.normalizeTotp(securityCode) else { return false }
        securityCodeError = nil
        isSecurityBusy = true
        defer { isSecurityBusy = false }
        do {
            try await service.disableTotp(code: code)
            securityCode = ""
            await refresh()
            return true
        } catch AccountError.totpInvalid {
            securityCode = ""
            securityCodeError = "account.error.totpInvalid"
        } catch {
            securityError = Self.message(for: error)
            await signedOutIfNeeded(error)
        }
        return false
    }

    /// Ends every session of the account. PCs stay linked; paired PCs on this iPhone are not touched.
    func signOutEverywhere() async {
        securityError = nil
        isSecurityBusy = true
        defer { isSecurityBusy = false }
        do {
            try await service.signOutEverywhere()
            clearAccountState()
            events.forget()
        } catch {
            securityError = Self.message(for: error)
            await signedOutIfNeeded(error)
        }
    }

    // MARK: - A9 Delete account

    /// The A9 code field is shown when the server asked for it or the account is known to have 2FA on.
    var deleteShowsTotp: Bool { deleteNeedsTotp || (snapshot?.totpEnabled ?? false) }

    var canDelete: Bool {
        guard !isDeleting, !isRateLimited, !isDeleteOffline, !isOffline, !isProviderUser, !deletePassword.isEmpty else {
            return false
        }
        return !deleteShowsTotp || AccountForms.normalizeTotp(deleteTotpCode) != nil
    }

    /// Opening A9: step 1, empty fields.
    func beginDelete() {
        deleteStep = .overview
        deletePassword = ""
        deleteTotpCode = ""
        deleteNeedsTotp = false
        accountDeleted = false
        deleteResult = nil
        appleDeleteNonce = nil
        googleDeleteVerifier = nil
        clearDeleteErrors()
    }

    func continueDelete() {
        clearDeleteErrors()
        deleteStep = .reauth
    }

    /// Leaving A9: nothing typed is kept.
    func cancelDelete() {
        beginDelete()
    }

    /// The app went to the background while A9 is open: the password and the 2FA code are dropped (L3).
    func deleteWentToBackground() {
        deletePassword = ""
        deleteTotpCode = ""
    }

    func deleteTotpChanged() {
        let digits = AccountForms.totpDigits(deleteTotpCode)
        if digits != deleteTotpCode { deleteTotpCode = digits }
    }

    /// Re-sign-in and deletion in one call (the service deletes right after the re-sign-in).
    func deleteAccount() async {
        guard canDelete else { return }
        var code: String?
        if deleteShowsTotp {
            guard let normalized = AccountForms.normalizeTotp(deleteTotpCode) else { return }
            code = normalized
        }
        clearDeleteErrors()
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await service.deleteAccount(password: deletePassword, totpCode: code)
        } catch let error as AccountError {
            handleDeleteError(error)
            return
        } catch {
            handleDeleteError(.internal)
            return
        }
        // Same path as sign-out; pairings with PCs are not touched.
        deletePassword = ""
        deleteTotpCode = ""
        deleteNeedsTotp = false
        clearAccountState()
        events.forget()
        snapshot = nil
        hasLoaded = true
        accountDeleted = true
        deleteStep = .reauth
        AccessibilityNotification.Announcement(String(localized: "account.delete.done")).post()
    }

    /// "Try Again" after `.internal` or offline: the same password, a new code.
    func retryDelete() async {
        isDeleteOffline = false
        await deleteAccount()
    }

    private func handleDeleteError(_ error: AccountError) {
        switch error {
        case .totpRequired:
            deleteNeedsTotp = true // the password stays
            deleteTotpCode = ""
        case .totpInvalid:
            deleteNeedsTotp = true
            deleteTotpCode = ""
            deleteTotpError = "account.error.totpInvalid"
        case .reauthRequired:
            deletePassword = ""
            deleteTotpCode = ""
            deleteError = "account.error.reauthRequired"
        case .credentials:
            deletePassword = "" // wrong password: not kept in memory (L3)
            deleteTotpCode = ""
            deleteError = "account.error.credentials"
        case .rateLimited:
            deleteError = "error.rateLimited"
            applyRateLimit(error)
        case .internal:
            deleteTotpCode = ""
            deleteError = "account.delete.failed"
            deleteCanRetry = true
        case .authRequired:
            deletePassword = ""
            deleteTotpCode = ""
            deleteError = "account.error.authRequired"
            clearAccountState()
        case .offline:
            isDeleteOffline = true
            deleteError = "account.offline"
        default:
            deleteError = Self.message(for: error)
        }
    }

    // MARK: A9 for Sign in with Apple accounts (E7-5)

    /// Before deletion, by the entitlement: Pro from the server or a local App Store subscription. Deleting the
    /// account does not cancel an App Store subscription.
    var deleteShowsSubscriptionWarning: Bool { snapshot?.plan == .pro || hasLocalProHint }

    var canStartAppleDelete: Bool {
        guard isAppleUser, !isDeleting, !isRateLimited, !isOffline else { return false }
        return !deleteShowsTotp || AccountForms.normalizeTotp(deleteTotpCode) != nil
    }

    /// After deletion the screen stays open only to show notices (`.done`).
    var deleteHasNotices: Bool {
        guard let result = deleteResult else { return false }
        return result.appleRevokeFailed || result.subscriptionActive
    }

    /// Re-sign-in with Apple for deletion: a new nonce every time; only the hash goes to Apple.
    func prepareAppleDeleteRequest(_ request: ASAuthorizationAppleIDRequest) {
        clearDeleteErrors()
        let nonce = AppleSignInNonce.random()
        appleDeleteNonce = nonce
        request.requestedScopes = []
        request.nonce = nonce.hashed
    }

    /// The Apple authorization code lives only inside this call: it is sent once and never stored or logged.
    func completeAppleDelete(_ result: Result<ASAuthorization, Error>) async {
        let nonce = appleDeleteNonce
        appleDeleteNonce = nil
        switch result {
        case let .failure(error):
            if let authError = error as? ASAuthorizationError, authError.code == .canceled { return }
            applyAppleDelete(.from(.failure(.appleFailed)))
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken,
                  let codeData = credential.authorizationCode,
                  let code = String(data: codeData, encoding: .utf8),
                  let nonce else {
                applyAppleDelete(.from(.failure(.appleFailed)))
                return
            }
            // The TOTP code is entered before the Apple sheet, so the one-time Apple code is used at once.
            let totp = deleteShowsTotp ? AccountForms.normalizeTotp(deleteTotpCode) : nil
            isDeleting = true
            defer { isDeleting = false }
            let outcome: AppleDeleteOutcome
            do {
                let value = try await service.deleteAppleAccount(identityToken: token, nonce: nonce.raw,
                                                                 authorizationCode: code, totpCode: totp)
                outcome = .from(.success(value))
            } catch {
                outcome = .from(.failure(error as? AccountError ?? .internal))
            }
            applyAppleDelete(outcome)
        }
    }

    // MARK: A9 for Google accounts (G-2)

    var canStartGoogleDelete: Bool {
        guard isGoogleUser, !isDeleting, !isRateLimited, !isOffline else { return false }
        return !deleteShowsTotp || AccountForms.normalizeTotp(deleteTotpCode) != nil
    }

    /// Re-sign-in with Google for deletion: a new verifier every time.
    func beginGoogleDelete() -> URL? {
        clearDeleteErrors()
        let verifier = PKCE.makeVerifier()
        guard let url = service.googleAuthorizeURL(verifier: verifier) else {
            googleDeleteVerifier = nil
            deleteError = "account.error.google"
            return nil
        }
        googleDeleteVerifier = verifier
        return url
    }

    /// The TOTP code is entered before the web sheet, so the fresh sign-in is used for deletion at once.
    func completeGoogleDelete(_ result: Result<URL, Error>) async {
        let verifier = googleDeleteVerifier
        googleDeleteVerifier = nil
        switch result {
        case let .failure(error):
            if Self.isWebSheetCancel(error) { return }
            applyGoogleDelete(.from(.failure(.googleFailed)))
        case let .success(url):
            guard let verifier else {
                applyGoogleDelete(.from(.failure(.googleFailed)))
                return
            }
            let totp = deleteShowsTotp ? AccountForms.normalizeTotp(deleteTotpCode) : nil
            isDeleting = true
            defer { isDeleting = false }
            let outcome: AppleDeleteOutcome
            do {
                let value = try await service.deleteGoogleAccount(callbackURL: url, verifier: verifier, totpCode: totp)
                outcome = .from(.success(value))
            } catch {
                outcome = .from(.failure(error as? AccountError ?? .internal))
            }
            applyGoogleDelete(outcome)
        }
    }

    /// Same handling as Apple; only the "sign in again" texts name Google.
    private func applyGoogleDelete(_ outcome: AppleDeleteOutcome) {
        applyAppleDelete(outcome)
        switch outcome {
        case .signInAgain(.notFresh), .signInAgain(.codeRejected):
            deleteError = "account.delete.google.again"
        case .signInAgain(.otherAppleId):
            deleteError = "account.delete.google.otherAccount"
        case .needsTotp:
            deleteError = "account.delete.google.totp"
        default:
            break
        }
    }

    private func applyAppleDelete(_ outcome: AppleDeleteOutcome) {
        clearDeleteErrors()
        switch outcome {
        case let .deleted(result):
            deleteTotpCode = ""
            deleteNeedsTotp = false
            deleteResult = result
            finishDeletion()
        case .signInAgain(.notFresh):
            deleteTotpCode = ""
            deleteError = "account.delete.apple.reauthRequired"
        case .signInAgain(.codeRejected):
            deleteTotpCode = "" // a TOTP code expires too; a new one goes with the new Apple sign-in
            deleteError = "account.delete.apple.codeInvalid"
        case .signInAgain(.otherAppleId):
            deleteTotpCode = ""
            deleteError = "account.delete.apple.otherAppleId"
        case .needsTotp:
            deleteNeedsTotp = true
            deleteTotpCode = ""
            deleteError = "account.delete.apple.totp"
        case .totpInvalid:
            deleteNeedsTotp = true
            deleteTotpCode = ""
            deleteTotpError = "account.error.totpInvalid"
        case .cancelled:
            break
        case .offline:
            deleteError = "account.offline"
        case let .rateLimited(retryAfter):
            deleteError = "error.rateLimited"
            applyRateLimit(AccountError.rateLimited(retryAfter: retryAfter))
        case .failed:
            deleteError = "account.delete.failed"
        case .signedOut:
            deleteError = "account.error.authRequired"
            clearAccountState()
        }
    }

    /// Same path as sign-out; pairings with PCs are not touched. With notices the screen shows `.done` first:
    /// the local account state is cleared on "Done" or when A9 closes (`acknowledgeDeletion`), otherwise the
    /// A9 link would vanish with the snapshot and close the screen before the notices are read. The service has
    /// already wiped the stored session either way.
    private func finishDeletion() {
        accountDeleted = true
        AccessibilityNotification.Announcement(String(localized: "account.delete.done")).post()
        if deleteHasNotices {
            deleteStep = .done
        } else {
            clearDeletedAccount()
            deleteStep = .reauth
        }
    }

    /// Leaving the `.done` step: the deleted account disappears from the app.
    func acknowledgeDeletion() {
        guard deleteStep == .done else { return }
        clearDeletedAccount()
        beginDelete()
    }

    private func clearDeletedAccount() {
        clearAccountState()
        events.forget()
        snapshot = nil
        hasLoaded = true
    }

    private func clearDeleteErrors() {
        deleteError = nil
        deleteTotpError = nil
        deleteCanRetry = false
        isDeleteOffline = false
    }

    // MARK: - A10 Pro purchase (rules in `PurchaseCoordinator`, NexusKit)

    /// Purchases can work in this build (StoreKit and an account server that verifies them).
    var isPurchaseAvailable: Bool { purchases != nil }

    var loadedProducts: [StoreProduct] {
        if case let .loaded(products) = productsState { return products }
        return []
    }

    /// Subscribe is active: signed in, products loaded, nothing in progress, online.
    var canPurchase: Bool {
        snapshot != nil && !loadedProducts.isEmpty && !isPurchasing && !isRestoring && !isOffline
    }

    /// `Transaction.updates` from app launch, after the transactions an earlier run left unfinished.
    func startStoreListener() {
        guard updatesTask == nil, let purchases, let store else { return }
        updatesTask = Task { [weak self] in
            if let entitlement = await purchases.processUnfinished() {
                await self?.applyServer(entitlement)
            }
            for await result in store.updates() {
                guard let outcome = await purchases.handle(result) else { continue }
                await self?.applyUpdate(outcome)
            }
        }
    }

    /// A10 open and "Try Again": products from the App Store, plus the local hint.
    func loadProducts() async {
        guard let store else { return }
        if case .loading = productsState { return }
        productsState = .loading
        do {
            let products = try await store.loadProducts()
            productsState = products.isEmpty ? .failed : .loaded(products)
        } catch {
            productsState = .failed
        }
        await refreshLocalHint()
    }

    func purchase(_ product: ProProduct) async {
        guard let purchases, canPurchase else { return }
        purchaseMessage = nil
        isPurchasing = true
        defer { isPurchasing = false }
        await apply(await purchases.purchase(product))
    }

    func restorePurchases() async {
        guard let purchases, !isPurchasing, !isRestoring else { return }
        purchaseMessage = nil
        isRestoring = true
        defer { isRestoring = false }
        await apply(await purchases.restore())
    }

    private func refreshLocalHint() async {
        guard let purchases else { return }
        hasLocalProHint = await purchases.hasLocalProEntitlement()
    }

    private func apply(_ outcome: PurchaseOutcome) async {
        switch outcome {
        case let .entitlement(entitlement):
            purchasePending = false
            await applyServer(entitlement)
            if entitlement.plan != .pro { purchaseMessage = "pro.restore.inactive" }
        case .pending:
            purchasePending = true
            purchaseMessage = "pro.purchase.pending"
        case .cancelled:
            break
        case .nothingToRestore:
            purchaseMessage = "pro.restore.nothing"
        case let .failed(failure):
            purchaseMessage = Self.message(for: failure)
            if case let .rateLimited(retryAfter) = failure {
                applyRateLimit(AccountError.rateLimited(retryAfter: retryAfter))
            }
            if failure == .signInRequired, snapshot != nil { await refresh() }
        }
        await refreshLocalHint()
    }

    /// From `Transaction.updates`: only the server answer and "another account" are shown; network failures stay
    /// silent (the transaction stays unfinished and is sent again on the next launch).
    private func applyUpdate(_ outcome: PurchaseOutcome) async {
        switch outcome {
        case let .entitlement(entitlement):
            purchasePending = false
            await applyServer(entitlement)
        case .failed(.accountMismatch):
            purchaseMessage = "pro.purchase.mismatch"
        default:
            break
        }
        await refreshLocalHint()
    }

    /// The server answer is the plan; then the full account is read again (A5).
    private func applyServer(_ entitlement: AppStoreEntitlement) async {
        if let current = snapshot {
            snapshot = AccountSnapshot(email: current.email, signInMethod: current.signInMethod, plan: entitlement.plan,
                                       totpEnabled: current.totpEnabled, fetchedAt: Date())
        }
        serverConfirmations += 1
        await refresh()
    }

    static func message(for failure: PurchaseFailure) -> LocalizedStringResource {
        switch failure {
        case .signInRequired: return "pro.purchase.signIn"
        case .unverified: return "pro.purchase.unverified"
        case .accountMismatch: return "pro.purchase.mismatch"
        case .offline: return "account.offline"
        case .rateLimited: return "error.rateLimited"
        case .storeUnavailable: return "pro.purchase.storeUnavailable"
        case .productUnavailable: return "pro.loadFailed"
        case .server: return "account.error.internal"
        }
    }

    // MARK: - Errors

    /// Neutral texts (ios-account.md 2.2, error-texts.md section 4). `nil` → nothing is shown.
    static func message(for error: Error, offline: LocalizedStringResource = "account.offline") -> LocalizedStringResource? {
        guard let error = error as? AccountError else { return "account.error.internal" }
        switch error {
        case .credentials: return "account.error.credentials"
        case .signUpFailed: return "account.error.signUpFailed"
        case .weakPassword: return "account.error.weakPassword"
        case .totpInvalid: return "account.error.totpInvalid"
        case .totpRequired: return "account.reset.totp.body"
        case .emailNotConfirmed: return "account.verify.notYet"
        case .offline: return offline
        case .rateLimited: return "error.rateLimited"
        case .appleFailed: return "account.error.apple"
        case .appleCancelled: return nil
        case .authRequired: return "account.error.authRequired"
        case .internal: return "account.error.internal"
        case .codeInvalid: return "account.error.codeInvalid"
        case .pcsLimit: return "account.error.pcsLimit"
        case .badRequest: return "account.error.badRequest"
        case .pcNotFound: return "account.error.pcNotFound"
        case .reauthRequired: return "account.error.reauthRequired"
        case .appStoreAccountMismatch: return "pro.purchase.mismatch"
        case .appStoreUnavailable: return "pro.purchase.storeUnavailable"
        case .appleCodeRequired, .appleCodeInvalid: return "account.delete.apple.codeInvalid"
        case .appleAccountMismatch: return "account.delete.apple.otherAppleId"
        case .googleFailed: return "account.error.google"
        case .googleCancelled: return nil
        case .googleAccountMismatch: return "account.delete.google.otherAccount"
        }
    }

    private func handleSignInError(_ error: Error) {
        guard let accountError = error as? AccountError else {
            signInError = "account.error.internal"
            return
        }
        switch accountError {
        case .weakPassword:
            passwordError = "account.error.weakPassword"
        case .signUpFailed:
            signInError = "account.error.signUpFailed"
            offerSignIn = true
        case .emailNotConfirmed:
            pendingEmail = AccountForms.normalizeEmail(email)
            path.append(.verifyEmail)
        case .offline:
            isFormOffline = true
        case .appleCancelled:
            break
        default:
            signInError = Self.message(for: accountError)
            applyRateLimit(accountError)
        }
    }

    private func applyRateLimit(_ error: Error) {
        guard case let .rateLimited(retryAfter)? = error as? AccountError else { return }
        isRateLimited = true
        let seconds = max(1, retryAfter ?? 30)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            self?.isRateLimited = false
        }
    }

    private func signedOutIfNeeded(_ error: Error) async {
        if case .authRequired? = error as? AccountError { clearAccountState() }
    }

    private func clearSignInErrors() {
        signInError = nil
        passwordError = nil
        offerSignIn = false
        isFormOffline = false
    }

    private func resetForm(keepEmail: Bool) {
        if !keepEmail { email = "" }
        password = ""
        path.removeAll()
        clearSignInErrors()
        totpCode = ""
        totpError = nil
        verifyError = nil
        resetError = nil
    }

    private func finishSignIn() async {
        resetForm(keepEmail: false)
        pendingEmail = ""
        isSignInPresented = false
        isLinkSheetPresented = false
        await refresh()
    }

    private func clearAccountState() {
        snapshot = nil
        isOffline = false
        accountError = nil
        enrollment = nil
        securityCode = ""
        currentPassword = ""
        changedPassword = ""
        changedPasswordRepeat = ""
        clearResetTotp()
        events.clearCache()
    }
}
