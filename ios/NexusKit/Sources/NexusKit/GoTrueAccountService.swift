import Foundation

/// The real `AccountService` (E5-3): a small client of Supabase Auth (GoTrue) and PostgREST over URLSession.
/// No third-party SDK. The only networking code of the account feature lives in this file.
///
/// - The session is written to `AccountSessionStore` only when it is complete: with two-step verification on,
///   an `aal1` session stays in memory until `verifyTotp` gives `aal2`.
/// - The password is kept in memory only for "I've Confirmed" (A2) and only up to 15 minutes.
/// - Nothing here is logged: not tokens, codes, passwords, emails, response bodies or link URLs.
/// - Server texts never reach the user: errors become neutral `AccountError` values.
public actor GoTrueAccountService: AccountService, AccountLinkHandling, AppStoreVerifying {
    public static let confirmRedirect = "nexuspc://auth/confirm"
    public static let resetRedirect = "nexuspc://auth/reset"
    /// Refresh when the access token has less than this left.
    static let refreshMargin: TimeInterval = 60
    /// Credentials for "I've Confirmed" are forgotten after this.
    static let credentialLifetime: TimeInterval = 15 * 60
    /// An email link verifier is dropped after this.
    static let pkceLifetime: TimeInterval = 60 * 60
    static let requestTimeout: TimeInterval = 15
    /// Error format with `error_code` (Supabase Auth API versioning).
    static let apiVersion = "2024-01-01"

    private let config: AccountConfig
    private let urlSession: URLSession
    private let store: any AccountSessionStore
    private let now: @Sendable () -> Date

    /// `aal1` session waiting for the TOTP code (never stored); memory only, 15 minutes at most.
    private var pendingSession: AccountSession?
    private var pendingFactorId: String?
    private var pendingSavedAt: Date?
    /// For `checkEmailConfirmed` only; memory only, 15 minutes at most.
    private var credentials: (email: String, password: String, savedAt: Date)?
    /// Session from a reset link, kept in memory so a retry after "weak password" or a TOTP code does not need
    /// a new link; 15 minutes at most. The new password is never kept here: it comes with every call.
    private var recovery: (code: String, session: AccountSession, factorId: String?, savedAt: Date)?
    /// TOTP factor created by `beginTotpEnrollment` and not yet verified.
    private var enrollingFactorId: String?
    /// One refresh at a time.
    private var refreshTask: Task<AccountSession, Error>?
    /// Bumped by every local wipe (sign-out, sign-out everywhere, refused refresh). A request that started
    /// before a wipe must not write its session back afterwards (M1).
    private var generation: UInt64 = 0

    public init(config: AccountConfig, store: any AccountSessionStore,
                urlSession: URLSession = URLSession(configuration: GoTrueAccountService.sessionConfiguration()),
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.config = config
        self.store = store
        self.urlSession = urlSession
        self.now = now
    }

    /// Ephemeral: no cache, no cookies, no credential storage; 15 s timeout.
    public static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout
        configuration.waitsForConnectivity = false
        return configuration
    }

    // MARK: - AccountService: sign-up and sign-in

    public func signUp(email: String, password: String) async throws {
        expireMemory()
        let verifier = try newVerifier(for: .confirm)
        let started = generation
        do {
            let (data, _) = try await send(.post, auth: "signup", query: [redirect(Self.confirmRedirect)], body: [
                "email": email, "password": password,
                "code_challenge": PKCE.challenge(for: verifier), "code_challenge_method": "s256",
            ])
            credentials = (email, password, now())
            // Auto-confirm projects answer with a session right away.
            if let token = try? decode(TokenResponse.self, data), let session = token.session(now: now()) {
                _ = try await establish(session, generation: started)
            }
        } catch let failure as HTTPFailure {
            let mapped = Self.accountError(for: failure, userCall: false)
            switch mapped {
            case .weakPassword, .rateLimited: throw mapped
            default: throw AccountError.signUpFailed // taken email and any other refusal look the same
            }
        } catch {
            throw Self.accountError(for: error, userCall: false)
        }
    }

    public func signIn(email: String, password: String) async throws -> SignInResult {
        expireMemory()
        let session: AccountSession
        let started = generation
        do {
            session = try await passwordGrant(email: email, password: password)
        } catch let failure as HTTPFailure where failure.code == "email_not_confirmed" {
            credentials = (email, password, now())
            return .needsEmailConfirmation
        } catch let failure as HTTPFailure {
            throw Self.signInError(failure)
        } catch {
            throw Self.accountError(for: error, userCall: false)
        }
        try ensureGeneration(started)
        credentials = nil
        return try await establish(session, generation: started)
    }

    public func verifyTotp(code: String) async throws {
        expireMemory()
        guard let session = pendingSession, let factorId = pendingFactorId else { throw AccountError.authRequired }
        let started = generation
        let verified = try await challengeAndVerify(factorId: factorId, code: code, token: session.accessToken)
        try save(verified, generation: started)
        clearPending()
    }

    /// Sign in with Apple as it is (the entitlement comes with the Apple Developer Program).
    public func signInWithApple(identityToken: Data, nonce: String) async throws {
        expireMemory()
        guard let idToken = String(data: identityToken, encoding: .utf8) else { throw AccountError.appleFailed }
        let session: AccountSession
        let started = generation
        do {
            let (data, _) = try await send(.post, auth: "token", query: [URLQueryItem(name: "grant_type", value: "id_token")],
                                           body: ["provider": "apple", "id_token": idToken, "nonce": nonce])
            guard let parsed = try decode(TokenResponse.self, data).session(now: now()) else { throw AccountError.internal }
            session = parsed
        } catch {
            switch Self.accountError(for: error, userCall: false) {
            case .offline: throw AccountError.offline
            case let .rateLimited(retryAfter): throw AccountError.rateLimited(retryAfter: retryAfter)
            default: throw AccountError.appleFailed
            }
        }
        try ensureGeneration(started)
        credentials = nil
        // With two-step verification on, the Apple session is aal1 too: A4 is not part of the Apple flow yet,
        // so the user is not signed in rather than signed in without the second step. The aal1 session is
        // also ended on the server (L2); failures are ignored, nothing was stored.
        if try await establish(session, generation: started) == .needsTotp {
            _ = try? await send(.post, auth: "logout", query: [URLQueryItem(name: "scope", value: "local")],
                                token: session.accessToken)
            clearPending()
            throw AccountError.appleFailed
        }
    }

    // MARK: - Sign in with Google (G-2)

    /// Built only from the configured Supabase URL (`GoogleSignIn.authorizeURL`).
    public nonisolated func googleAuthorizeURL(verifier: String) -> URL? {
        GoogleSignIn.authorizeURL(config: config, verifier: verifier)
    }

    /// The verifier comes from the caller for this one attempt and is never stored here.
    public func signInWithGoogle(callbackURL: URL, verifier: String) async throws {
        expireMemory()
        let started = generation
        let session = try await googleSession(callbackURL: callbackURL, verifier: verifier)
        try ensureGeneration(started)
        credentials = nil
        // Same as Apple: with two-step verification on, the aal1 session is ended and nothing is stored.
        if try await establish(session, generation: started) == .needsTotp {
            _ = try? await send(.post, auth: "logout", query: [URLQueryItem(name: "scope", value: "local")],
                                token: session.accessToken)
            clearPending()
            throw AccountError.googleFailed
        }
    }

    /// Callback check + `grant_type=pkce`. Only access/refresh tokens are decoded (`TokenResponse`):
    /// `provider_token` and `provider_refresh_token` in the answer are dropped with the response body.
    private func googleSession(callbackURL: URL, verifier: String) async throws -> AccountSession {
        let code: String
        switch GoogleSignIn.parseCallback(callbackURL) {
        case let .code(value): code = value
        case let callback where callback.isAccessDenied: throw AccountError.googleCancelled
        default: throw AccountError.googleFailed // error_description is server text: never shown
        }
        guard !verifier.isEmpty else { throw AccountError.googleFailed }
        do {
            let (data, _) = try await send(.post, auth: "token", query: [URLQueryItem(name: "grant_type", value: "pkce")],
                                           body: ["auth_code": code, "code_verifier": verifier])
            guard let parsed = try decode(TokenResponse.self, data).session(now: now()) else { throw AccountError.internal }
            return parsed
        } catch {
            switch Self.accountError(for: error, userCall: false) {
            case .offline: throw AccountError.offline
            case let .rateLimited(retryAfter): throw AccountError.rateLimited(retryAfter: retryAfter)
            default: throw AccountError.googleFailed
            }
        }
    }

    // MARK: - Email confirmation (A2)

    public func resendConfirmation(email: String) async throws {
        do {
            _ = try await send(.post, auth: "resend", body: ["type": "signup", "email": email])
        } catch {
            try Self.rethrowOnlyTransport(error)
        }
    }

    public func checkEmailConfirmed() async throws -> Bool {
        expireMemory()
        if store.loadSession() != nil { return true }
        guard let credentials else { return false }
        let started = generation
        let session: AccountSession
        do {
            session = try await passwordGrant(email: credentials.email, password: credentials.password)
        } catch let failure as HTTPFailure {
            switch Self.signInError(failure) {
            case .rateLimited(let retryAfter): throw AccountError.rateLimited(retryAfter: retryAfter)
            case .internal: throw AccountError.internal
            default: return false // not confirmed yet, or the password no longer works
            }
        } catch {
            throw Self.accountError(for: error, userCall: false)
        }
        try ensureGeneration(started)
        self.credentials = nil
        return try await establish(session, generation: started) == .signedIn
    }

    // MARK: - AccountLinkHandling

    public func hasPendingVerifier(for kind: AuthLinkKind) async -> Bool {
        verifier(for: kind) != nil
    }

    public func confirmEmail(code: String) async throws -> SignInResult {
        let started = generation
        let session = try await exchange(code: code, kind: .confirm)
        try ensureGeneration(started)
        credentials = nil
        return try await establish(session, generation: started)
    }

    // MARK: - Password reset (A3)

    public func requestPasswordReset(email: String) async throws {
        do {
            let verifier = try newVerifier(for: .reset)
            _ = try await send(.post, auth: "recover", query: [redirect(Self.resetRedirect)], body: [
                "email": email, "code_challenge": PKCE.challenge(for: verifier), "code_challenge_method": "s256",
            ])
        } catch {
            try Self.rethrowOnlyTransport(error)
        }
    }

    /// `token` is the PKCE code from `nexuspc://auth/reset?code=…`. With two-step verification on, the
    /// recovery session must reach `aal2` first (M2): without `totpCode` → `.totpRequired` and nothing goes to
    /// `PUT /user`; a wrong code → `.totpInvalid`, the recovery session is kept for another try.
    public func setNewPassword(token: String, password: String, totpCode: String?) async throws {
        expireMemory()
        let started = generation
        var session: AccountSession
        if let recovery, recovery.code == token {
            session = recovery.session
        } else {
            session = try await exchange(code: token, kind: .reset)
            try ensureGeneration(started)
            recovery = (token, session, nil, now())
        }
        if session.assuranceLevel != "aal2" {
            let factorId: String?
            do {
                factorId = try await fetchUser(token: session.accessToken).verifiedTotpId
            } catch {
                throw recoveryError(error)
            }
            try ensureGeneration(started)
            if let factorId {
                recovery?.factorId = factorId
                guard let totpCode else { throw AccountError.totpRequired }
                let verified: AccountSession
                do {
                    verified = try await challengeAndVerify(factorId: factorId, code: totpCode, token: session.accessToken,
                                                       isRecovery: true)
                } catch AccountError.totpInvalid {
                    throw AccountError.totpInvalid // the recovery session stays for another try
                } catch {
                    throw recoveryError(error)
                }
                try ensureGeneration(started)
                session = verified
                recovery?.session = verified
            }
        }
        do {
            _ = try await send(.put, auth: "user", body: ["password": password], token: session.accessToken)
        } catch let failure as HTTPFailure where failure.code == "same_password" {
            throw AccountError.weakPassword
        } catch let failure as HTTPFailure where failure.code == "insufficient_aal" {
            throw AccountError.totpRequired // a code is missing, the link itself is fine
        } catch {
            throw recoveryError(error)
        }
        recovery = nil
        // Every other session ends (the A3 text says so). The new password is already saved: ignore failures here.
        _ = try? await send(.post, auth: "logout", query: [URLQueryItem(name: "scope", value: "others")],
                            token: session.accessToken)
        try ensureGeneration(started)
        credentials = nil
        // The aal2 (or no-2FA) session is kept: no second sign-in. `.needsTotp` would mean a factor appeared
        // meanwhile; that aal1 session is not kept.
        if try await establish(session, generation: started) == .needsTotp {
            clearPending()
        }
    }

    /// `setNewPassword` failures: a session the server refuses means the link can no longer be used.
    private func recoveryError(_ error: Error) -> AccountError {
        let mapped = Self.accountError(for: error, userCall: true)
        if mapped == .authRequired { recovery = nil }
        return mapped
    }

    // MARK: - Security (A6)

    public func changePassword(current: String, new: String) async throws {
        let session = try await validSession()
        let user = try await fetchUser(token: session.accessToken)
        guard let email = user.email else { throw AccountError.internal }
        let check: AccountSession
        do {
            check = try await passwordGrant(email: email, password: current)
        } catch let failure as HTTPFailure {
            throw Self.signInError(failure)
        } catch {
            throw Self.accountError(for: error, userCall: false)
        }
        // The check made a session of its own: end it, it is not needed.
        _ = try? await send(.post, auth: "logout", query: [URLQueryItem(name: "scope", value: "local")],
                            token: check.accessToken)
        do {
            _ = try await send(.put, auth: "user", body: ["password": new], token: session.accessToken)
        } catch let failure as HTTPFailure where failure.code == "same_password" {
            throw AccountError.weakPassword
        } catch {
            throw userCallError(error)
        }
    }

    public func beginTotpEnrollment() async throws -> TotpEnrollment {
        let session = try await validSession()
        do {
            // Unfinished factors (this run or an earlier one) would block a new enrollment.
            let user = try await fetchUser(token: session.accessToken)
            var unfinished = Set(user.factors.filter { $0.factorType == "totp" && $0.status != "verified" }.map(\.id))
            if let enrollingFactorId { unfinished.insert(enrollingFactorId) }
            for id in unfinished {
                _ = try? await send(.delete, auth: "factors/\(id)", token: session.accessToken)
            }
            enrollingFactorId = nil
            let (data, _) = try await send(.post, auth: "factors", body: ["factor_type": "totp"], token: session.accessToken)
            let factor = try decode(EnrolledFactor.self, data)
            guard let totp = factor.totp else { throw AccountError.internal }
            enrollingFactorId = factor.id
            return TotpEnrollment(otpauthURI: totp.uri, secret: totp.secret)
        } catch {
            throw userCallError(error)
        }
    }

    public func confirmTotpEnrollment(code: String) async throws {
        guard let factorId = enrollingFactorId else { throw AccountError.internal }
        let session = try await validSession()
        let started = generation
        let verified = try await challengeAndVerify(factorId: factorId, code: code, token: session.accessToken)
        try save(verified, generation: started)
        enrollingFactorId = nil
    }

    public func disableTotp(code: String) async throws {
        let session = try await validSession()
        let started = generation
        let factorId: String
        do {
            guard let id = try await fetchUser(token: session.accessToken).verifiedTotpId else { return }
            factorId = id
        } catch {
            throw userCallError(error)
        }
        let verified = try await challengeAndVerify(factorId: factorId, code: code, token: session.accessToken)
        try save(verified, generation: started)
        do {
            _ = try await send(.delete, auth: "factors/\(factorId)", token: verified.accessToken)
        } catch {
            throw userCallError(error)
        }
    }

    // MARK: - Sign-out

    /// Always ends the session on this iPhone, even offline. Paired PCs and the device key are not touched.
    public func signOut() async throws {
        let session = store.loadSession()
        wipeLocal()
        if let session {
            _ = try? await send(.post, auth: "logout", query: [URLQueryItem(name: "scope", value: "local")],
                                token: session.accessToken)
        }
    }

    public func signOutEverywhere() async throws {
        let session = try await validSession()
        do {
            _ = try await send(.post, auth: "logout", query: [URLQueryItem(name: "scope", value: "global")],
                               token: session.accessToken)
        } catch {
            throw userCallError(error)
        }
        wipeLocal()
    }

    // MARK: - A7 PC sign-in (pc-login-describe / pc-login-approve, docs/API.md)
    // The code, the JWT, the PC name and `rebind` are never logged. No automatic retries.

    public func describePcLogin(userCode: String) async throws -> PcLoginRequest {
        let data = try await callPcLogin("pc-login-describe", userCode: userCode)
        return try PcLoginRequest.parse(data)
    }

    public func approvePcLogin(userCode: String) async throws {
        _ = try await callPcLogin("pc-login-approve", userCode: userCode) // any 2xx, `{}` or empty
    }

    private func callPcLogin(_ function: String, userCode: String) async throws -> Data {
        guard let code = PcLoginCode.normalize(userCode) else { throw AccountError.codeInvalid }
        return try await callFunction(function, body: ["userCode": code])
    }

    // MARK: - A8 My Devices (my_pcs, pc-unlink)
    // PC names, pcId and the JWT are never logged. No automatic retries. RLS returns only the user's own rows.

    public func listPcs() async throws -> [AccountPc] {
        let session = try await validSession() // no session → .authRequired, nothing is sent
        do {
            let (data, _) = try await send(.get, rest: "my_pcs", query: [
                URLQueryItem(name: "select", value: "pc_id,display_name,platform,added_at,last_seen_at"),
                URLQueryItem(name: "order", value: "added_at.asc"),
            ], token: session.accessToken)
            return try AccountPc.parseList(data)
        } catch {
            throw userCallError(error)
        }
    }

    public func renamePc(pcId: UUID, displayName: String) async throws -> AccountPc {
        guard let name = AccountPcName.validate(displayName) else { throw AccountError.badRequest }
        let session = try await validSession()
        do {
            let (data, _) = try await send(.patch, rest: "my_pcs",
                                           query: [URLQueryItem(name: "pc_id", value: "eq.\(pcId.uuidString.lowercased())")],
                                           body: ["display_name": name], token: session.accessToken,
                                           headers: ["Prefer": "return=representation"])
            let parsed = try AccountPc.parseRows(data)
            // No row: not this account's PC (RLS) or already removed.
            guard let row = parsed.rows.first else {
                throw parsed.rawCount == 0 ? AccountError.pcNotFound : AccountError.badRequest
            }
            return row
        } catch let failure as HTTPFailure where failure.status == 400 && failure.code == "23514" {
            throw AccountError.badRequest // check constraint (name length / characters)
        } catch {
            throw userCallError(error)
        }
    }

    public func unlinkPc(pcId: UUID) async throws {
        _ = try await callFunction("pc-unlink", body: ["pcId": pcId.uuidString.lowercased()]) // any 2xx
    }

    // MARK: - A8a Notifications (account_events)
    // PC names, event ids and the JWT are never logged. Read-only; RLS returns only the user's own rows.

    public static let eventsLimit = 50

    public func listEvents() async throws -> AccountEventList {
        let session = try await validSession() // no session → .authRequired, nothing is sent
        guard let accountId = session.subject else { throw AccountError.internal }
        do {
            let (data, _) = try await send(.get, rest: "account_events", query: [
                URLQueryItem(name: "select", value: "id,kind,pc_display_name,created_at"),
                URLQueryItem(name: "order", value: "created_at.desc"),
                URLQueryItem(name: "limit", value: String(Self.eventsLimit)),
            ], token: session.accessToken)
            return AccountEventList(accountId: accountId, events: try AccountEvent.parseList(data))
        } catch {
            throw userCallError(error)
        }
    }

    // MARK: - A9 Delete account (delete-account, docs/API.md)
    // Password, TOTP code, JWT and email are never logged. No automatic retries. The fresh session is never stored.

    public func deleteAccount(password: String, totpCode: String?) async throws {
        let session = try await validSession() // no session → .authRequired, nothing is sent
        let email: String
        let factorId: String?
        do {
            let user = try await fetchUser(token: session.accessToken)
            guard let value = user.email else { throw AccountError.internal }
            email = value
            // Same account as the fresh session: its factors decide whether a TOTP code is needed, so no extra
            // request sits between the re-sign-in and delete-account.
            factorId = user.verifiedTotpId
        } catch {
            throw userCallError(error)
        }
        var fresh: AccountSession
        do {
            fresh = try await passwordGrant(email: email, password: password)
        } catch let failure as HTTPFailure {
            throw Self.signInError(failure) // wrong password → .credentials, nothing deleted
        } catch {
            throw Self.accountError(for: error, userCall: false)
        }
        if let factorId, fresh.assuranceLevel != "aal2" {
            guard let totpCode else {
                await endFreshSession(fresh)
                throw AccountError.totpRequired
            }
            let aal1 = fresh
            do {
                fresh = try await challengeAndVerify(factorId: factorId, code: totpCode, token: aal1.accessToken,
                                                     isFreshSession: true)
            } catch {
                await endFreshSession(aal1)
                throw error
            }
        }
        // Straight to deletion: no other request between the re-sign-in and delete-account (freshness 300 s).
        do {
            _ = try await postFunction("delete-account", body: [:], token: fresh.accessToken)
        } catch {
            await endFreshSession(fresh)
            let mapped = Self.accountError(for: error, userCall: true)
            switch mapped {
            case .authRequired:
                // Wiping the stored session is safe here: the fresh token belongs to the same user (same email,
                // issued seconds ago). A 401 on a just-issued token means the user is already deleted or every
                // session was revoked, so the stored session cannot work either.
                wipeLocal()
                throw mapped
            case .reauthRequired, .rateLimited, .internal, .badRequest, .offline:
                throw mapped // the stored session stays
            default:
                throw AccountError.internal
            }
        }
        wipeLocal() // account data only: pairings, the Secure Enclave key and the PC cache are not touched
    }

    /// The Apple authorization code is one-time: it lives only in this call and is never stored or logged.
    public func deleteAppleAccount(identityToken: Data, nonce: String,
                                   authorizationCode: String, totpCode: String?) async throws -> DeleteAccountResult {
        let stored = try await validSession() // no session → .authRequired, nothing is sent
        guard let idToken = String(data: identityToken, encoding: .utf8), !authorizationCode.isEmpty else {
            throw AccountError.appleFailed
        }
        var fresh: AccountSession
        do {
            let (data, _) = try await send(.post, auth: "token", query: [URLQueryItem(name: "grant_type", value: "id_token")],
                                           body: ["provider": "apple", "id_token": idToken, "nonce": nonce])
            guard let parsed = try decode(TokenResponse.self, data).session(now: now()) else { throw AccountError.internal }
            fresh = parsed
        } catch {
            switch Self.accountError(for: error, userCall: false) {
            case .offline: throw AccountError.offline
            case let .rateLimited(retryAfter): throw AccountError.rateLimited(retryAfter: retryAfter)
            default: throw AccountError.appleFailed // nothing deleted
            }
        }
        // Another Apple ID signs in to another (or a new) user: that user must never be deleted, and nothing local
        // is cleared. A missing `sub` on either side counts as a mismatch.
        guard let freshSubject = fresh.subject, let storedSubject = stored.subject, freshSubject == storedSubject else {
            await endFreshSession(fresh)
            throw AccountError.appleAccountMismatch
        }
        // delete-account needs aal2 when the account has a verified TOTP factor: same steps as the password path.
        if fresh.assuranceLevel != "aal2" {
            let factorId: String?
            do {
                factorId = try await fetchUser(token: fresh.accessToken).verifiedTotpId
            } catch {
                await endFreshSession(fresh)
                throw Self.accountError(for: error, userCall: false) // never wipes the stored session
            }
            if let factorId {
                guard let totpCode else {
                    await endFreshSession(fresh)
                    throw AccountError.totpRequired
                }
                let aal1 = fresh
                do {
                    fresh = try await challengeAndVerify(factorId: factorId, code: totpCode, token: aal1.accessToken,
                                                         isFreshSession: true)
                } catch {
                    await endFreshSession(aal1)
                    throw error
                }
            }
        }
        // Straight to deletion: no other request between the Apple re-sign-in and delete-account (freshness 300 s).
        let data: Data
        do {
            data = try await postFunction("delete-account", body: ["apple_authorization_code": authorizationCode],
                                          token: fresh.accessToken)
        } catch {
            await endFreshSession(fresh)
            let mapped = Self.accountError(for: error, userCall: true)
            switch mapped {
            case .authRequired:
                // Safe to wipe: the fresh session's `sub` equals the stored one (checked above), so a 401 on a
                // token issued seconds ago means this user is deleted or all sessions are revoked.
                wipeLocal()
                throw mapped
            case .reauthRequired, .appleCodeRequired, .appleCodeInvalid, .rateLimited, .internal, .badRequest, .offline:
                throw mapped // nothing deleted; the stored session stays
            default:
                throw AccountError.internal
            }
        }
        wipeLocal() // account data only: pairings, the Secure Enclave key and the PC cache are not touched
        return DeleteAccountResult.parse(data)
    }

    /// A9 for Google accounts (G-2): fresh Google sign-in, `sub` check, aal2 if needed, `delete-account` with `{}`.
    public func deleteGoogleAccount(callbackURL: URL, verifier: String,
                                    totpCode: String?) async throws -> DeleteAccountResult {
        let stored = try await validSession() // no session → .authRequired, nothing is sent
        var fresh = try await googleSession(callbackURL: callbackURL, verifier: verifier) // failure: nothing deleted
        // Another Google account signs in to another (or a new) user: that user must never be deleted, and nothing
        // local is cleared. A missing `sub` on either side counts as a mismatch.
        guard let freshSubject = fresh.subject, let storedSubject = stored.subject, freshSubject == storedSubject else {
            await endFreshSession(fresh)
            throw AccountError.googleAccountMismatch
        }
        if fresh.assuranceLevel != "aal2" {
            let factorId: String?
            do {
                factorId = try await fetchUser(token: fresh.accessToken).verifiedTotpId
            } catch {
                await endFreshSession(fresh)
                throw Self.accountError(for: error, userCall: false) // never wipes the stored session
            }
            if let factorId {
                guard let totpCode else {
                    await endFreshSession(fresh)
                    throw AccountError.totpRequired
                }
                let aal1 = fresh
                do {
                    fresh = try await challengeAndVerify(factorId: factorId, code: totpCode, token: aal1.accessToken,
                                                         isFreshSession: true)
                } catch {
                    await endFreshSession(aal1)
                    throw error
                }
            }
        }
        // Straight to deletion (freshness 300 s). Google needs no code and nothing is revoked: the body is `{}`.
        let data: Data
        do {
            data = try await postFunction("delete-account", body: [:], token: fresh.accessToken)
        } catch {
            await endFreshSession(fresh)
            let mapped = Self.accountError(for: error, userCall: true)
            switch mapped {
            case .authRequired:
                wipeLocal() // same `sub` as the stored session (checked above)
                throw mapped
            case .reauthRequired, .appleCodeRequired, .appleCodeInvalid, .rateLimited, .internal, .badRequest, .offline:
                throw mapped // nothing deleted; the stored session stays
            default:
                throw AccountError.internal
            }
        }
        wipeLocal() // account data only: pairings, the Secure Enclave key and the PC cache are not touched
        return DeleteAccountResult.parse(data)
    }

    /// Ends a session made only for a check (never stored). Failures are ignored.
    private func endFreshSession(_ session: AccountSession) async {
        _ = try? await send(.post, auth: "logout", query: [URLQueryItem(name: "scope", value: "local")],
                            token: session.accessToken)
    }

    /// POST to an account function with the stored session. Redirects are not followed (PCL-1).
    private func callFunction(_ function: String, body: [String: String]) async throws -> Data {
        let session = try await validSession() // no session → .authRequired, nothing is sent
        do {
            return try await postFunction(function, body: body, token: session.accessToken)
        } catch AccountError.authRequired {
            wipeLocal()
            throw AccountError.authRequired
        }
    }

    /// POST to an account function with an explicit token; throws `AccountError` only and never touches the
    /// stored session. No retries; redirects are not followed (PCL-1).
    private func postFunction(_ function: String, body: [String: String], token: String) async throws -> Data {
        let url = config.projectURL.appendingPathComponent("functions").appendingPathComponent("v1")
            .appendingPathComponent(function)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: Self.requestTimeout)
        request.httpMethod = Method.post.rawValue
        request.httpShouldHandleCookies = false
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        } catch {
            throw AccountError.internal
        }
        let result: (Data, URLResponse)
        do {
            result = try await urlSession.data(for: request, delegate: NoRedirectDelegate.shared)
        } catch {
            throw Self.accountError(for: error, userCall: true)
        }
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else { throw AccountError.internal }
        if (200..<300).contains(http.statusCode) { return data }
        throw Self.functionError(status: http.statusCode, body: data,
                                 retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After"))
    }

    /// Account functions answer `{"error":"<code>"}`; the code decides, the HTTP status is secondary.
    static func functionError(status: Int, body: Data, retryAfterHeader: String?) -> AccountError {
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        let code = object?["error"] as? String
        switch code {
        case "code.invalid": return .codeInvalid
        case "pcs.limit": return .pcsLimit
        case "auth.required": return .authRequired
        case "bad.request": return .badRequest
        case "pc.not_found": return .pcNotFound
        case "reauth.required": return .reauthRequired
        case "appstore.account_mismatch": return .appStoreAccountMismatch
        case "appstore.unavailable": return .appStoreUnavailable
        case "apple.code_required": return .appleCodeRequired
        case "apple.code_invalid": return .appleCodeInvalid
        case "rate.limited":
            let fromBody: Int? = (object?["retryAfter"] as? NSNumber).flatMap { number in
                CFGetTypeID(number) == CFBooleanGetTypeID() ? nil : max(0, min(number.intValue, 3600))
            } ?? (object?["retryAfter"] as? String).flatMap(retryAfterSeconds)
            return .rateLimited(retryAfter: fromBody ?? retryAfterHeader.flatMap(retryAfterSeconds))
        default:
            return .internal // "internal", unknown codes, 5xx and bodies without a code
        }
    }

    // MARK: - A10 App Store (appstore-verify, docs/BACKEND.md)
    // The transaction id, the JWT and the user id are never logged. No automatic retries.

    /// Sends a StoreKit transaction id to `appstore-verify`; the answer is the account entitlement from the server.
    public func verifyAppStoreTransaction(id: UInt64) async throws -> AppStoreEntitlement {
        let data = try await callFunction("appstore-verify", body: ["transactionId": String(id)])
        guard let entitlement = AppStoreEntitlement.parse(data) else { throw AccountError.badRequest }
        return entitlement
    }

    /// The signed-in user id (`sub` of the stored session) for `appAccountToken`; `nil` when signed out.
    public func accountUserId() async -> UUID? {
        guard let session = try? await validSession(), let subject = session.subject else { return nil }
        return UUID(uuidString: subject)
    }

    // MARK: - A5

    public func currentAccount() async throws -> AccountSnapshot? {
        expireMemory()
        guard store.loadSession() != nil else { return nil }
        let started = generation
        do {
            let session = try await validSession()
            let user = try await fetchUser(token: session.accessToken)
            let (data, _) = try await send(.get, rest: "subscriptions",
                                           query: [URLQueryItem(name: "select", value: "status,current_period_end,updated_at,id")],
                                           token: session.accessToken)
            let rows = try decode([SubscriptionRow].self, data)
            let fetchedAt = now()
            let snapshot = AccountSnapshot(
                email: user.email ?? "", signInMethod: Self.signInMethod(provider: user.appMetadata?.provider),
                plan: AccountPlanResolver.plan(for: rows, now: fetchedAt),
                totpEnabled: user.verifiedTotpId != nil, fetchedAt: fetchedAt)
            try ensureGeneration(started) // signed out meanwhile: nothing is written back
            try? store.saveSnapshot(CachedAccountSnapshot(snapshot))
            return snapshot
        } catch {
            let mapped = Self.accountError(for: error, userCall: true)
            switch mapped {
            case .offline:
                if let cached = store.loadSnapshot() { return cached.snapshot }
                throw mapped
            case .authRequired:
                if generation == started { wipeLocal() } // already wiped: a newer session is not touched
                throw mapped
            default:
                throw mapped
            }
        }
    }

    /// `app_metadata.provider` (the first identity) → how A5/A9 treat the account.
    static func signInMethod(provider: String?) -> SignInMethod {
        switch provider {
        case "apple": return .apple
        case "google": return .google
        default: return .password
        }
    }

    // MARK: - Error mapping

    /// The single mapping from transport / HTTP failures to neutral `AccountError` (E5-3, step 4).
    /// `userCall`: the request carried the user's access token, so 401/403 means the session ended.
    static func accountError(for error: Error, userCall: Bool) -> AccountError {
        if let error = error as? AccountError { return error }
        if let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .timedOut, .cannotFindHost, .networkConnectionLost,
                 .cannotConnectToHost, .dataNotAllowed, .internationalRoamingOff:
                return .offline
            default:
                return .internal
            }
        }
        guard let failure = error as? HTTPFailure else { return .internal }
        if failure.status == 429 || failure.code.map(isRateLimitCode) == true {
            return .rateLimited(retryAfter: failure.retryAfter)
        }
        if failure.code == "weak_password" { return .weakPassword }
        if userCall, failure.status == 401 || failure.status == 403 { return .authRequired }
        return .internal
    }

    /// Password grant: wrong password and unknown email are the same `.credentials`.
    static func signInError(_ failure: HTTPFailure) -> AccountError {
        let mapped = accountError(for: failure, userCall: false)
        if case .rateLimited = mapped { return mapped }
        if failure.code == "invalid_credentials" || failure.code == "invalid_grant" { return .credentials }
        if failure.code == "email_not_confirmed" { return .emailNotConfirmed }
        if failure.status == 400, failure.code == nil { return .credentials }
        if failure.status == 400 || failure.status == 401 || failure.status == 403 || failure.status == 422 {
            return .credentials
        }
        return mapped
    }

    static func isRateLimitCode(_ code: String) -> Bool {
        code.hasPrefix("over_") && code.hasSuffix("_rate_limit")
    }

    /// Requests whose answer must not reveal whether an account exists: only "offline" and "too many" are shown.
    private static func rethrowOnlyTransport(_ error: Error) throws {
        switch accountError(for: error, userCall: false) {
        case .offline: throw AccountError.offline
        case let .rateLimited(retryAfter): throw AccountError.rateLimited(retryAfter: retryAfter)
        default: return
        }
    }

    /// Calls made with the stored session: a 401/403 ends it.
    private func userCallError(_ error: Error) -> AccountError {
        let mapped = Self.accountError(for: error, userCall: true)
        if mapped == .authRequired { wipeLocal() }
        return mapped
    }

    // MARK: - Sessions

    /// The stored session, refreshed first if it has less than 60 s left. One refresh at a time.
    /// A sign-out during the refresh wins (M1): every waiter gets `.authRequired`, nothing is stored.
    func validSession() async throws -> AccountSession {
        let started = generation
        if let refreshTask {
            let fresh = try await refreshTask.value
            try ensureGeneration(started)
            return fresh
        }
        guard let session = store.loadSession() else { throw AccountError.authRequired }
        if session.expiresAt.timeIntervalSince(now()) >= Self.refreshMargin { return session }
        let task = Task { try await self.refresh(session, generation: started) }
        refreshTask = task
        defer { if refreshTask == task { refreshTask = nil } }
        let fresh = try await task.value
        try ensureGeneration(started)
        return fresh
    }

    private func refresh(_ session: AccountSession, generation started: UInt64) async throws -> AccountSession {
        do {
            let (data, _) = try await send(.post, auth: "token", query: [URLQueryItem(name: "grant_type", value: "refresh_token")],
                                           body: ["refresh_token": session.refreshToken])
            // Signed out while the request was on the way: the fresh session is dropped, not stored.
            try ensureGeneration(started)
            guard let fresh = try decode(TokenResponse.self, data).session(now: now()) else { throw AccountError.internal }
            try save(fresh, generation: started)
            return fresh
        } catch {
            let mapped = Self.accountError(for: error, userCall: false)
            switch mapped {
            case .offline, .rateLimited:
                throw mapped
            default:
                // A wipe that already happened is not repeated (it could clear a newer session).
                if generation == started { wipeLocal() }
                throw AccountError.authRequired
            }
        }
    }

    /// `.authRequired` when a local wipe happened after `started`.
    private func ensureGeneration(_ started: UInt64) throws {
        guard generation == started else { throw AccountError.authRequired }
    }

    /// Stores a complete session, or keeps an aal1 one in memory while TOTP is pending.
    /// `started`: the generation taken before the calling operation's first request.
    private func establish(_ session: AccountSession, generation started: UInt64) async throws -> SignInResult {
        let user: GoTrueUser
        do {
            user = try await fetchUser(token: session.accessToken)
        } catch {
            throw Self.accountError(for: error, userCall: true)
        }
        try ensureGeneration(started)
        if let factorId = user.verifiedTotpId, session.assuranceLevel != "aal2" {
            pendingSession = session
            pendingFactorId = factorId
            pendingSavedAt = now()
            return .needsTotp
        }
        try save(session, generation: started)
        clearPending()
        return .signedIn
    }

    /// Stores `session` only if no local wipe happened since `started`; otherwise `.authRequired`.
    private func save(_ session: AccountSession, generation started: UInt64) throws {
        try ensureGeneration(started)
        do {
            try store.saveSession(session)
        } catch {
            throw AccountError.internal
        }
    }

    private func passwordGrant(email: String, password: String) async throws -> AccountSession {
        let (data, _) = try await send(.post, auth: "token", query: [URLQueryItem(name: "grant_type", value: "password")],
                                       body: ["email": email, "password": password])
        guard let session = try decode(TokenResponse.self, data).session(now: now()) else { throw AccountError.internal }
        return session
    }

    /// `isRecovery`: the token is a reset-link session, not the stored one; a 401/403 then drops only `recovery`
    /// and never wipes the session stored on this iPhone (it may belong to another account).
    /// `isFreshSession`: the token is a delete-account re-sign-in session; a 401/403 never wipes the stored one.
    private func challengeAndVerify(factorId: String, code: String, token: String, isRecovery: Bool = false,
                                    isFreshSession: Bool = false) async throws -> AccountSession {
        func sessionError(_ error: Error) -> AccountError {
            if isFreshSession { return Self.accountError(for: error, userCall: false) }
            return isRecovery ? recoveryError(error) : userCallError(error)
        }
        do {
            let (challengeData, _) = try await send(.post, auth: "factors/\(factorId)/challenge", body: [:], token: token)
            let challenge = try decode(Challenge.self, challengeData)
            let (data, _) = try await send(.post, auth: "factors/\(factorId)/verify",
                                           body: ["challenge_id": challenge.id, "code": code], token: token)
            guard let session = try decode(TokenResponse.self, data).session(now: now()) else { throw AccountError.internal }
            return session
        } catch let failure as HTTPFailure {
            let mapped = Self.accountError(for: failure, userCall: true)
            if case .rateLimited = mapped { throw mapped }
            if failure.status == 400 || failure.status == 422 || failure.code?.hasPrefix("mfa_") == true {
                throw AccountError.totpInvalid // wrong or expired code
            }
            throw sessionError(failure)
        } catch {
            throw sessionError(error)
        }
    }

    private func fetchUser(token: String) async throws -> GoTrueUser {
        let (data, _) = try await send(.get, auth: "user", token: token)
        return try decode(GoTrueUser.self, data)
    }

    // MARK: - PKCE verifiers

    private func newVerifier(for kind: AuthLinkKind) throws -> String {
        let verifier = PKCE.makeVerifier()
        var pkce = livePKCE()
        pkce[kind] = PendingPKCE.Entry(verifier: verifier, createdAt: now())
        do {
            try store.savePKCE(pkce)
        } catch {
            throw AccountError.internal
        }
        return verifier
    }

    private func verifier(for kind: AuthLinkKind) -> String? {
        livePKCE()[kind]?.verifier
    }

    /// Verifiers younger than 1 hour; older ones are removed from the store.
    private func livePKCE() -> PendingPKCE {
        guard let stored = store.loadPKCE() else { return PendingPKCE() }
        var live = stored
        for kind in [AuthLinkKind.confirm, .reset] {
            if let entry = live[kind], now().timeIntervalSince(entry.createdAt) >= Self.pkceLifetime {
                live[kind] = nil
            }
        }
        if live != stored { writePKCE(live) }
        return live
    }

    private func writePKCE(_ pkce: PendingPKCE) {
        if pkce.isEmpty {
            store.clearPKCE()
        } else {
            try? store.savePKCE(pkce)
        }
    }

    private func dropVerifier(_ kind: AuthLinkKind) {
        var pkce = livePKCE()
        pkce[kind] = nil
        writePKCE(pkce)
    }

    /// `grant_type=pkce`. No verifier, or the server refuses the code → `.authRequired` (the link cannot be used).
    private func exchange(code: String, kind: AuthLinkKind) async throws -> AccountSession {
        guard AuthLink.isPlausibleCode(code), let verifier = verifier(for: kind) else { throw AccountError.authRequired }
        do {
            let (data, _) = try await send(.post, auth: "token", query: [URLQueryItem(name: "grant_type", value: "pkce")],
                                           body: ["auth_code": code, "code_verifier": verifier])
            dropVerifier(kind)
            guard let session = try decode(TokenResponse.self, data).session(now: now()) else { throw AccountError.internal }
            return session
        } catch {
            let mapped = Self.accountError(for: error, userCall: false)
            switch mapped {
            case .offline, .rateLimited:
                throw mapped // the same link can be tried again
            default:
                dropVerifier(kind)
                throw AccountError.authRequired
            }
        }
    }

    // MARK: - Memory

    private func expireMemory() {
        if let credentials, now().timeIntervalSince(credentials.savedAt) >= Self.credentialLifetime {
            self.credentials = nil
        }
        if let pendingSavedAt, now().timeIntervalSince(pendingSavedAt) >= Self.credentialLifetime {
            clearPending()
        }
        if let recovery, now().timeIntervalSince(recovery.savedAt) >= Self.credentialLifetime {
            // A new exchange is needed; the code was already used, so that ends as "the link has expired".
            self.recovery = nil
        }
    }

    private func clearPending() {
        pendingSession = nil
        pendingFactorId = nil
        pendingSavedAt = nil
    }

    /// Account data on this iPhone only: session, snapshot, in-memory secrets. Nothing else in the Keychain.
    /// Bumps `generation`, so requests started earlier cannot store their session afterwards.
    private func wipeLocal() {
        generation &+= 1
        refreshTask = nil
        store.clearSession()
        clearPending()
        credentials = nil
        recovery = nil
        enrollingFactorId = nil
    }

    // MARK: - HTTP

    enum Method: String {
        case get = "GET", post = "POST", put = "PUT", patch = "PATCH", delete = "DELETE"
    }

    /// Non-2xx answer. Only the status, the machine code and Retry-After are kept; the server text is dropped.
    struct HTTPFailure: Error, Equatable {
        let status: Int
        let code: String?
        let retryAfter: Int?
    }

    private func redirect(_ value: String) -> URLQueryItem {
        URLQueryItem(name: "redirect_to", value: value)
    }

    private func send(_ method: Method, auth path: String, query: [URLQueryItem] = [], body: [String: String]? = nil,
                      token: String? = nil) async throws -> (Data, HTTPURLResponse) {
        try await send(method, url: config.authBase.appendingPathComponent(path), query: query, body: body, token: token)
    }

    private func send(_ method: Method, rest path: String, query: [URLQueryItem], body: [String: String]? = nil,
                      token: String, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        try await send(method, url: config.restBase.appendingPathComponent(path), query: query, body: body, token: token,
                       headers: headers)
    }

    /// Every auth and PostgREST request. Redirects are never followed (PCL-1): a 3xx is a failure.
    private func send(_ method: Method, url: URL, query: [URLQueryItem], body: [String: String]?,
                      token: String?, headers: [String: String] = [:]) async throws -> (Data, HTTPURLResponse) {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw AccountError.internal }
        if !query.isEmpty { components.queryItems = query }
        guard let requestURL = components.url else { throw AccountError.internal }
        var request = URLRequest(url: requestURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
                                 timeoutInterval: Self.requestTimeout)
        request.httpMethod = method.rawValue
        request.httpShouldHandleCookies = false
        request.setValue(config.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.apiVersion, forHTTPHeaderField: "X-Supabase-Api-Version")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        let (data, response) = try await urlSession.data(for: request, delegate: NoRedirectDelegate.shared)
        guard let http = response as? HTTPURLResponse else { throw AccountError.internal }
        guard (200..<300).contains(http.statusCode) else {
            throw HTTPFailure(status: http.statusCode, code: Self.errorCode(data),
                              retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(Self.retryAfterSeconds))
        }
        return (data, http)
    }

    /// `error_code` (current format), else a string `code`, else `error` (OAuth style, e.g. `invalid_grant`).
    static func errorCode(_ data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["error_code", "code", "error"] {
            if let value = object[key] as? String, !value.isEmpty, value.count <= 64 { return value }
        }
        return nil
    }

    static func retryAfterSeconds(_ value: String) -> Int? {
        guard let seconds = Int(value.trimmingCharacters(in: .whitespaces)), seconds >= 0 else { return nil }
        return min(seconds, 3600)
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw AccountError.internal
        }
    }
}

// MARK: - Wire models (only the fields used)

struct TokenResponse: Decodable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Double?
    let expiresAt: Double?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case expiresAt = "expires_at"
    }

    func session(now: Date) -> AccountSession? {
        guard let accessToken, !accessToken.isEmpty, let refreshToken, !refreshToken.isEmpty else { return nil }
        let expiry: Date
        if let expiresAt {
            expiry = Date(timeIntervalSince1970: expiresAt)
        } else if let expiresIn {
            expiry = now.addingTimeInterval(expiresIn)
        } else {
            return nil
        }
        return AccountSession(accessToken: accessToken, refreshToken: refreshToken, expiresAt: expiry)
    }
}

struct GoTrueUser: Decodable {
    struct AppMetadata: Decodable {
        let provider: String?
    }

    struct Factor: Decodable {
        let id: String
        let factorType: String?
        let status: String?

        enum CodingKeys: String, CodingKey {
            case id, status
            case factorType = "factor_type"
        }
    }

    let email: String?
    let appMetadata: AppMetadata?
    let factors: [Factor]

    enum CodingKeys: String, CodingKey {
        case email, factors
        case appMetadata = "app_metadata"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        email = try container.decodeIfPresent(String.self, forKey: .email)
        appMetadata = try container.decodeIfPresent(AppMetadata.self, forKey: .appMetadata)
        factors = try container.decodeIfPresent([Factor].self, forKey: .factors) ?? []
    }

    var verifiedTotpId: String? {
        factors.first { $0.factorType == "totp" && $0.status == "verified" }?.id
    }
}

struct EnrolledFactor: Decodable {
    struct Totp: Decodable {
        let uri: String
        let secret: String
    }

    let id: String
    let totp: Totp?
}

struct Challenge: Decodable {
    let id: String
}

// MARK: - Redirects (PCL-1)

/// Refuses every HTTP redirect of the account requests: the 3xx answer itself comes back and is treated
/// as a failure; `Location` is never opened. Passed per task, so it also applies to a session injected in tests.
final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = NoRedirectDelegate()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
