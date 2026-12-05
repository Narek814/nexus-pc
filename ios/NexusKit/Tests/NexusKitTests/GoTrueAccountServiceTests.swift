import CryptoKit
import XCTest
@testable import NexusKit

/// GoTrueAccountService against StubURLProtocol (no network). Placeholder project and key, not real ones.
final class GoTrueAccountServiceTests: XCTestCase {
    private let config = AccountConfig(url: "https://project.example.test", anonKey: "anon-test-key")!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let email = "a@b.com"
    private let password = "password-1"
    private let paired = ["pc.paired": Data("pc".utf8), "device.identity": Data("key".utf8)]

    private func service(_ store: MemoryAccountSessionStore) -> GoTrueAccountService {
        let fixed = now
        return GoTrueAccountService(config: config, store: store, urlSession: StubURLProtocol.makeSession(), now: { fixed })
    }

    private static func jwt(aal: String) -> String {
        let payload = Base64URL.encode(try! JSONSerialization.data(withJSONObject: ["aal": aal, "sub": "u"], options: [.sortedKeys]))
        return "eyJhbGciOiJIUzI1NiJ9.\(payload).sig"
    }

    private func token(aal: String = "aal1", expiresIn: TimeInterval = 3600) -> [String: Any] {
        ["access_token": Self.jwt(aal: aal), "refresh_token": "refresh-\(aal)", "token_type": "bearer",
         "expires_in": 3600, "expires_at": now.timeIntervalSince1970 + expiresIn]
    }

    private func user(totp: String? = nil, provider: String = "email") -> [String: Any] {
        var factors: [[String: Any]] = []
        if let totp { factors.append(["id": "factor-1", "factor_type": "totp", "status": totp]) }
        return ["id": "u", "email": email, "app_metadata": ["provider": provider], "factors": factors]
    }

    private func signedInStore(expiresIn: TimeInterval = 3600, aal: String = "aal1") -> MemoryAccountSessionStore {
        let store = MemoryAccountSessionStore(items: paired)
        try! store.saveSession(AccountSession(accessToken: Self.jwt(aal: aal), refreshToken: "r0",
                                              expiresAt: now.addingTimeInterval(expiresIn)))
        return store
    }

    private func error(_ status: Int, _ code: String? = nil, headers: [String: String] = [:]) -> StubURLProtocol.Reply {
        var body: [String: Any] = ["code": status, "msg": "server text that must not be shown"]
        if let code { body["error_code"] = code }
        return .json(status, body, headers: headers)
    }

    private func assertThrows(_ expected: AccountError, file: StaticString = #filePath, line: UInt = #line,
                              _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch let error as AccountError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("unexpected \(error)", file: file, line: line)
        }
    }

    private func assertCommonHeaders(_ request: StubURLProtocol.Recorded, bearer: String?,
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(request.headers["apikey"], "anon-test-key", file: file, line: line)
        XCTAssertEqual(request.headers["Authorization"], bearer.map { "Bearer \($0)" }, file: file, line: line)
    }

    // MARK: Config

    func testConfigAcceptsOnlyHttpsHostWithKey() {
        XCTAssertNotNil(AccountConfig(url: "https://x.example.test", anonKey: "k"))
        XCTAssertNotNil(AccountConfig(url: "https://x.example.test/", anonKey: "k"))
        XCTAssertNil(AccountConfig(url: "http://x.example.test", anonKey: "k"))
        XCTAssertNil(AccountConfig(url: "https://x.example.test/auth", anonKey: "k"))
        XCTAssertNil(AccountConfig(url: "https://x.example.test?a=1", anonKey: "k"))
        XCTAssertNil(AccountConfig(url: "https://x.example.test#f", anonKey: "k"))
        XCTAssertNil(AccountConfig(url: "https://x.example.test", anonKey: ""))
        XCTAssertNil(AccountConfig(url: "", anonKey: "k"))
        XCTAssertNil(AccountConfig(url: "$(NEXUS_ACCOUNT_URL)", anonKey: "$(NEXUS_ACCOUNT_ANON_KEY)"))
        XCTAssertNil(AccountConfig(infoDictionary: nil))
        XCTAssertNil(AccountConfig(infoDictionary: ["NexusAccountURL": "", "NexusAccountAnonKey": ""]))
    }

    // MARK: PKCE

    func testPkceVerifierAndChallenge() {
        let verifier = PKCE.makeVerifier()
        XCTAssertTrue((43...128).contains(verifier.count))
        XCTAssertTrue(verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        XCTAssertNotEqual(verifier, PKCE.makeVerifier())
        let challenge = PKCE.challenge(for: verifier)
        let expected = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(challenge, expected)
        XCTAssertFalse(challenge.contains("="))
        // RFC 7636 appendix B.
        XCTAssertEqual(PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    // MARK: Sign-up

    func testSignUpSendsPkceAndRedirectAndSucceedsWithoutSession() async throws {
        let store = MemoryAccountSessionStore()
        StubURLProtocol.install { _ in .json(200, ["id": "u", "email": "a@b.com"]) }
        try await service(store).signUp(email: email, password: password)
        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/auth/v1/signup")
        XCTAssertEqual(request.query["redirect_to"], "nexuspc://auth/confirm")
        assertCommonHeaders(request, bearer: nil)
        let body = try XCTUnwrap(request.json)
        XCTAssertEqual(body["email"] as? String, email)
        XCTAssertEqual(body["password"] as? String, password)
        XCTAssertEqual(body["code_challenge_method"] as? String, "s256")
        let verifier = try XCTUnwrap(store.loadPKCE()?.confirm?.verifier)
        XCTAssertEqual(body["code_challenge"] as? String, PKCE.challenge(for: verifier))
        XCTAssertNil(store.loadSession())
    }

    func testSignUpErrors() async {
        for (reply, expected) in [(error(422, "user_already_exists"), AccountError.signUpFailed),
                                  (error(400, "email_address_invalid"), .signUpFailed),
                                  (error(500), .signUpFailed),
                                  (error(422, "weak_password"), .weakPassword),
                                  (error(429, "over_email_send_rate_limit", headers: ["Retry-After": "42"]),
                                   .rateLimited(retryAfter: 42))] {
            StubURLProtocol.install { _ in reply }
            await assertThrows(expected) { try await self.service(MemoryAccountSessionStore()).signUp(email: self.email, password: self.password) }
        }
    }

    // MARK: Sign-in

    func testSignInPasswordGrantStoresSession() async throws {
        let store = MemoryAccountSessionStore()
        let token = self.token(aal: "aal1")
        let user = self.user()
        StubURLProtocol.install { request in request.path == "/auth/v1/token" ? .json(200, token) : .json(200, user) }
        let result = try await service(store).signIn(email: email, password: password)
        XCTAssertEqual(result, .signedIn)
        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests[0].method, "POST")
        XCTAssertEqual(requests[0].query["grant_type"], "password")
        assertCommonHeaders(requests[0], bearer: nil)
        XCTAssertEqual(requests[0].json?["email"] as? String, email)
        XCTAssertEqual(requests[1].method, "GET")
        XCTAssertEqual(requests[1].path, "/auth/v1/user")
        assertCommonHeaders(requests[1], bearer: token["access_token"] as? String)
        XCTAssertEqual(store.loadSession()?.accessToken, token["access_token"] as? String)
    }

    func testSignInNeedsTotpKeepsAal1OutOfStoreThenVerifySavesAal2() async throws {
        let store = MemoryAccountSessionStore()
        let aal1 = token(aal: "aal1")
        let aal2 = token(aal: "aal2")
        let user = self.user(totp: "verified")
        StubURLProtocol.install { request in
            switch request.path {
            case "/auth/v1/token": return .json(200, aal1)
            case "/auth/v1/user": return .json(200, user)
            case "/auth/v1/factors/factor-1/challenge": return .json(200, ["id": "challenge-1", "type": "totp"])
            case "/auth/v1/factors/factor-1/verify": return .json(200, aal2)
            default: return .json(404, [String: Any]())
            }
        }
        let service = service(store)
        let result = try await service.signIn(email: email, password: password)
        XCTAssertEqual(result, .needsTotp)
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.sessionWrites, 0)

        try await service.verifyTotp(code: "123456")
        let verify = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(verify.method, "POST")
        XCTAssertEqual(verify.json?["challenge_id"] as? String, "challenge-1")
        XCTAssertEqual(verify.json?["code"] as? String, "123456")
        assertCommonHeaders(verify, bearer: aal1["access_token"] as? String)
        XCTAssertEqual(store.loadSession()?.assuranceLevel, "aal2")
    }

    func testVerifyTotpWrongCode() async throws {
        let store = MemoryAccountSessionStore()
        let aal1 = token(aal: "aal1")
        let user = self.user(totp: "verified")
        StubURLProtocol.install { request in
            switch request.path {
            case "/auth/v1/token": return .json(200, aal1)
            case "/auth/v1/user": return .json(200, user)
            case "/auth/v1/factors/factor-1/challenge": return .json(200, ["id": "challenge-1"])
            default: return self.error(422, "mfa_verification_failed")
            }
        }
        let service = service(store)
        _ = try await service.signIn(email: email, password: password)
        await assertThrows(.totpInvalid) { try await service.verifyTotp(code: "000000") }
        XCTAssertNil(store.loadSession())
    }

    func testUnverifiedFactorDoesNotAskForTotp() async throws {
        let store = MemoryAccountSessionStore()
        let token = self.token()
        let user = self.user(totp: "unverified")
        StubURLProtocol.install { request in request.path == "/auth/v1/token" ? .json(200, token) : .json(200, user) }
        let result = try await service(store).signIn(email: email, password: password)
        XCTAssertEqual(result, .signedIn)
    }

    func testSignInErrorsAreNeutral() async {
        for reply in [error(400, "invalid_credentials"), .json(400, ["error": "invalid_grant"]), .json(400, [String: Any]())] {
            StubURLProtocol.install { _ in reply }
            await assertThrows(.credentials) {
                _ = try await self.service(MemoryAccountSessionStore()).signIn(email: self.email, password: self.password)
            }
        }
        StubURLProtocol.install { _ in self.error(500) }
        await assertThrows(.internal) { _ = try await self.service(MemoryAccountSessionStore()).signIn(email: self.email, password: self.password) }
        StubURLProtocol.install { _ in .failure(.notConnectedToInternet) }
        await assertThrows(.offline) { _ = try await self.service(MemoryAccountSessionStore()).signIn(email: self.email, password: self.password) }
        StubURLProtocol.install { _ in self.error(429, nil, headers: ["Retry-After": "7"]) }
        await assertThrows(.rateLimited(retryAfter: 7)) {
            _ = try await self.service(MemoryAccountSessionStore()).signIn(email: self.email, password: self.password)
        }
    }

    func testEmailNotConfirmedThenCheckUsesRememberedCredentials() async throws {
        let store = MemoryAccountSessionStore()
        let token = self.token()
        let user = self.user()
        let confirmed = LockedFlag()
        StubURLProtocol.install { request in
            if request.path == "/auth/v1/token" {
                return confirmed.value ? .json(200, token) : self.error(400, "email_not_confirmed")
            }
            return .json(200, user)
        }
        let service = service(store)
        let result = try await service.signIn(email: email, password: password)
        XCTAssertEqual(result, .needsEmailConfirmation)
        let notYet = try await service.checkEmailConfirmed()
        XCTAssertFalse(notYet)
        confirmed.value = true
        let done = try await service.checkEmailConfirmed()
        XCTAssertTrue(done)
        XCTAssertEqual(StubURLProtocol.requests.last(where: { $0.path == "/auth/v1/token" })?.json?["password"] as? String,
                       password)
        XCTAssertNotNil(store.loadSession())
    }

    func testCheckEmailConfirmedWithoutCredentialsIsFalse() async throws {
        StubURLProtocol.install { _ in .json(500, [String: Any]()) }
        let result = try await service(MemoryAccountSessionStore()).checkEmailConfirmed()
        XCTAssertFalse(result)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testCredentialsExpireAfter15Minutes() async throws {
        let clock = LockedDate(now)
        let store = MemoryAccountSessionStore()
        StubURLProtocol.install { _ in self.error(400, "email_not_confirmed") }
        let service = GoTrueAccountService(config: config, store: store, urlSession: StubURLProtocol.makeSession(),
                                           now: { clock.value })
        _ = try await service.signIn(email: email, password: password)
        clock.value = now.addingTimeInterval(15 * 60)
        let count = StubURLProtocol.requests.count
        let result = try await service.checkEmailConfirmed()
        XCTAssertFalse(result)
        XCTAssertEqual(StubURLProtocol.requests.count, count)
    }

    // MARK: Resend and recover: same answer whether or not the account exists

    func testResendAndRecoverAnswerTheSame() async throws {
        for reply in [StubURLProtocol.Reply.json(200, [String: Any]()), error(400, "user_not_found"), error(422, "validation_failed"), error(500)] {
            StubURLProtocol.install { _ in reply }
            let store = MemoryAccountSessionStore()
            try await service(store).requestPasswordReset(email: email)
            try await service(store).resendConfirmation(email: email)
        }
        let requests = StubURLProtocol.requests
        let recover = try XCTUnwrap(requests.first { $0.path == "/auth/v1/recover" })
        XCTAssertEqual(recover.method, "POST")
        XCTAssertEqual(recover.query["redirect_to"], "nexuspc://auth/reset")
        XCTAssertEqual(recover.json?["code_challenge_method"] as? String, "s256")
        XCTAssertNotNil(recover.json?["code_challenge"] as? String)
        assertCommonHeaders(recover, bearer: nil)
        let resend = try XCTUnwrap(requests.first { $0.path == "/auth/v1/resend" })
        XCTAssertEqual(resend.json?["type"] as? String, "signup")
        XCTAssertEqual(resend.json?["email"] as? String, email)

        StubURLProtocol.install { _ in .failure(.timedOut) }
        await assertThrows(.offline) { try await self.service(MemoryAccountSessionStore()).requestPasswordReset(email: self.email) }
        StubURLProtocol.install { _ in self.error(429, "over_email_send_rate_limit") }
        await assertThrows(.rateLimited(retryAfter: nil)) { try await self.service(MemoryAccountSessionStore()).resendConfirmation(email: self.email) }
    }

    // MARK: Email links (PKCE)

    func testConfirmLinkExchangesCodeWithVerifier() async throws {
        let store = MemoryAccountSessionStore()
        let token = self.token()
        let user = self.user()
        StubURLProtocol.install { request in
            switch request.path {
            case "/auth/v1/signup": return .json(200, ["id": "u"])
            case "/auth/v1/token": return .json(200, token)
            default: return .json(200, user)
            }
        }
        let service = service(store)
        try await service.signUp(email: email, password: password)
        let verifier = try XCTUnwrap(store.loadPKCE()?.confirm?.verifier)
        let ready = await service.hasPendingVerifier(for: .confirm)
        XCTAssertTrue(ready)
        let result = try await service.confirmEmail(code: "8f2c1e9a-0000-4000-8000-000000000001")
        XCTAssertEqual(result, .signedIn)
        let exchange = try XCTUnwrap(StubURLProtocol.requests.first { $0.path == "/auth/v1/token" })
        XCTAssertEqual(exchange.query["grant_type"], "pkce")
        XCTAssertEqual(exchange.json?["auth_code"] as? String, "8f2c1e9a-0000-4000-8000-000000000001")
        XCTAssertEqual(exchange.json?["code_verifier"] as? String, verifier)
        XCTAssertNil(store.loadPKCE()?.confirm)
        XCTAssertNotNil(store.loadSession())
    }

    func testLinkWithoutVerifierNeverSignsIn() async {
        let store = MemoryAccountSessionStore()
        StubURLProtocol.install { _ in .json(200, self.token()) }
        let service = service(store)
        await assertThrows(.authRequired) { _ = try await service.confirmEmail(code: "abc") }
        await assertThrows(.authRequired) { try await service.setNewPassword(token: "abc", password: "new-password-1") }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
        XCTAssertNil(store.loadSession())
    }

    func testVerifierExpiresAfterOneHour() async throws {
        let store = MemoryAccountSessionStore()
        try store.savePKCE(PendingPKCE(confirm: .init(verifier: PKCE.makeVerifier(), createdAt: now.addingTimeInterval(-3600))))
        let ready = await service(store).hasPendingVerifier(for: .confirm)
        XCTAssertFalse(ready)
        XCTAssertNil(store.loadPKCE())
    }

    func testResetLinkExchangesSetsPasswordAndEndsOtherSessions() async throws {
        let store = MemoryAccountSessionStore(items: paired)
        let token = self.token()
        let user = self.user()
        StubURLProtocol.install { request in
            switch (request.method, request.path) {
            case ("POST", "/auth/v1/recover"): return .json(200, [String: Any]())
            case ("POST", "/auth/v1/token"): return .json(200, token)
            case ("PUT", "/auth/v1/user"): return .json(200, user)
            case ("POST", "/auth/v1/logout"): return .json(204, [String: Any]())
            default: return .json(200, user)
            }
        }
        let service = service(store)
        try await service.requestPasswordReset(email: email)
        try await service.setNewPassword(token: "code-1", password: "new-password-1")
        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests.first { $0.path == "/auth/v1/token" }?.query["grant_type"], "pkce")
        let put = try XCTUnwrap(requests.first { $0.method == "PUT" })
        XCTAssertEqual(put.json?["password"] as? String, "new-password-1")
        assertCommonHeaders(put, bearer: token["access_token"] as? String)
        XCTAssertEqual(requests.first { $0.path == "/auth/v1/logout" }?.query["scope"], "others")
        XCTAssertNotNil(store.loadSession())
    }

    func testResetLinkRefusedIsExpired() async throws {
        let store = MemoryAccountSessionStore()
        StubURLProtocol.install { request in
            request.path == "/auth/v1/recover" ? .json(200, [String: Any]()) : self.error(400, "flow_state_not_found")
        }
        let service = service(store)
        try await service.requestPasswordReset(email: email)
        await assertThrows(.authRequired) { try await service.setNewPassword(token: "code-1", password: "new-password-1") }
        XCTAssertNil(store.loadSession())
    }

    // MARK: Reset with two-step verification (M2)

    private func resetStub(user: [String: Any], aal1: [String: Any], aal2: [String: Any],
                           put: StubURLProtocol.Reply? = nil) {
        StubURLProtocol.install { request in
            switch (request.method, request.path) {
            case ("POST", "/auth/v1/recover"): return .json(200, [String: Any]())
            case ("POST", "/auth/v1/token"): return .json(200, aal1)
            case ("GET", "/auth/v1/user"): return .json(200, user)
            case ("POST", "/auth/v1/factors/factor-1/challenge"): return .json(200, ["id": "c1"])
            case ("POST", "/auth/v1/factors/factor-1/verify"):
                return request.json?["code"] as? String == "123456" ? .json(200, aal2) : self.error(422, "mfa_verification_failed")
            case ("PUT", "/auth/v1/user"): return put ?? .json(200, user)
            case ("POST", "/auth/v1/logout"): return .json(204, [String: Any]())
            default: return .json(404, [String: Any]())
            }
        }
    }

    private var pkceExchanges: Int {
        StubURLProtocol.requests.filter { $0.path == "/auth/v1/token" && $0.query["grant_type"] == "pkce" }.count
    }

    func testResetWithTotpRequiresCodeThenSavesAal2() async throws {
        let store = MemoryAccountSessionStore(items: paired)
        let aal1 = token(aal: "aal1")
        let aal2 = token(aal: "aal2")
        resetStub(user: user(totp: "verified"), aal1: aal1, aal2: aal2)
        let service = service(store)
        try await service.requestPasswordReset(email: email)
        await assertThrows(.totpRequired) { try await service.setNewPassword(token: "code-1", password: "new-password-1") }
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.method == "PUT" })
        XCTAssertNil(store.loadSession())

        try await service.setNewPassword(token: "code-1", password: "new-password-1", totpCode: "123456")
        let requests = StubURLProtocol.requests
        XCTAssertEqual(pkceExchanges, 1)
        let verify = try XCTUnwrap(requests.firstIndex { $0.path == "/auth/v1/factors/factor-1/verify" })
        let put = try XCTUnwrap(requests.firstIndex { $0.method == "PUT" })
        let logout = try XCTUnwrap(requests.firstIndex { $0.path == "/auth/v1/logout" })
        XCTAssertTrue(verify < put && put < logout)
        assertCommonHeaders(requests[verify], bearer: aal1["access_token"] as? String)
        assertCommonHeaders(requests[put], bearer: aal2["access_token"] as? String)
        XCTAssertEqual(requests[put].json?["password"] as? String, "new-password-1")
        XCTAssertEqual(requests[logout].query["scope"], "others")
        assertCommonHeaders(requests[logout], bearer: aal2["access_token"] as? String)
        XCTAssertEqual(store.loadSession()?.assuranceLevel, "aal2")
        XCTAssertEqual(store.loadSession()?.accessToken, aal2["access_token"] as? String)
    }

    func testResetWrongTotpKeepsRecovery() async throws {
        let store = MemoryAccountSessionStore()
        resetStub(user: user(totp: "verified"), aal1: token(aal: "aal1"), aal2: token(aal: "aal2"))
        let service = service(store)
        try await service.requestPasswordReset(email: email)
        await assertThrows(.totpInvalid) {
            try await service.setNewPassword(token: "code-1", password: "new-password-1", totpCode: "000000")
        }
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.method == "PUT" })
        try await service.setNewPassword(token: "code-1", password: "new-password-1", totpCode: "123456")
        XCTAssertEqual(pkceExchanges, 1)
        XCTAssertEqual(StubURLProtocol.requests.filter { $0.method == "PUT" }.count, 1)
        XCTAssertEqual(store.loadSession()?.assuranceLevel, "aal2")
    }

    func testResetChallenge401KeepsStoredSession() async throws {
        let store = signedInStore() // account A
        let sessionA = try XCTUnwrap(store.loadSession())
        let accessB = Self.jwt(aal: "aal1") + "B" // reset link of account B
        var tokenB = token(aal: "aal1")
        tokenB["access_token"] = accessB
        let userA = user()
        var userB = user(totp: "verified")
        userB["email"] = "b@b.com"
        StubURLProtocol.install { [tokenB, userB] request in
            switch (request.method, request.path) {
            case ("POST", "/auth/v1/recover"): return .json(200, [String: Any]())
            case ("POST", "/auth/v1/token"): return .json(200, tokenB)
            case ("GET", "/auth/v1/user"):
                return request.headers["Authorization"] == "Bearer \(accessB)" ? .json(200, userB) : .json(200, userA)
            case ("POST", "/auth/v1/factors/factor-1/challenge"): return self.error(401, "bad_jwt")
            case ("GET", "/rest/v1/subscriptions"): return .json(200, [] as [Any])
            default: return .json(404, [String: Any]())
            }
        }
        let service = service(store)
        try await service.requestPasswordReset(email: "b@b.com")
        await assertThrows(.authRequired) {
            try await service.setNewPassword(token: "code-1", password: "new-password-1", totpCode: "123456")
        }
        XCTAssertEqual(store.loadSession(), sessionA)
        let current = try await service.currentAccount()
        XCTAssertEqual(current?.email, email)
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.method == "PUT" })
        // recovery was dropped: the next try exchanges a code again.
        try await service.requestPasswordReset(email: "b@b.com")
        await assertThrows(.totpRequired) { try await service.setNewPassword(token: "code-1", password: "new-password-1") }
        XCTAssertEqual(pkceExchanges, 2)
        XCTAssertEqual(store.loadSession(), sessionA)
    }

    func testResetInsufficientAalMapsToTotpRequired() async throws {
        let store = MemoryAccountSessionStore()
        resetStub(user: user(), aal1: token(aal: "aal1"), aal2: token(aal: "aal2"), put: error(403, "insufficient_aal"))
        let service = service(store)
        try await service.requestPasswordReset(email: email)
        await assertThrows(.totpRequired) { try await service.setNewPassword(token: "code-1", password: "new-password-1") }
        XCTAssertNil(store.loadSession())
    }

    func testPendingAndRecoveryExpireAfter15Minutes() async throws {
        let clock = LockedDate(now)
        let store = MemoryAccountSessionStore()
        resetStub(user: user(totp: "verified"), aal1: token(aal: "aal1"), aal2: token(aal: "aal2"))
        let service = GoTrueAccountService(config: config, store: store, urlSession: StubURLProtocol.makeSession(),
                                           now: { clock.value })
        let result = try await service.signIn(email: email, password: password)
        XCTAssertEqual(result, .needsTotp)
        clock.value = now.addingTimeInterval(15 * 60)
        var count = StubURLProtocol.requests.count
        await assertThrows(.authRequired) { try await service.verifyTotp(code: "123456") }
        XCTAssertEqual(StubURLProtocol.requests.count, count)

        try await service.requestPasswordReset(email: email)
        await assertThrows(.totpRequired) { try await service.setNewPassword(token: "code-1", password: "new-password-1") }
        clock.value = now.addingTimeInterval(30 * 60)
        count = StubURLProtocol.requests.count
        // The recovery session is gone; the code was used already, so the link counts as expired.
        await assertThrows(.authRequired) {
            try await service.setNewPassword(token: "code-1", password: "new-password-1", totpCode: "123456")
        }
        XCTAssertEqual(StubURLProtocol.requests.count, count)
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.method == "PUT" })
        XCTAssertNil(store.loadSession())
    }

    // MARK: Sign-out during refresh (M1)

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out", file: file, line: line)
    }

    func testSignOutDuringRefreshDoesNotRestoreSession() async throws {
        let store = signedInStore(expiresIn: 10)
        let fresh = token(aal: "aal1")
        let user = self.user()
        // The refresh answer is held until the sign-out has reached the server (at most 3 s).
        let release = DispatchSemaphore(value: 0)
        StubURLProtocol.install { request in
            switch request.path {
            case "/auth/v1/token":
                _ = release.wait(timeout: .now() + 3)
                return .json(200, fresh)
            case "/auth/v1/logout":
                release.signal()
                return .json(204, [String: Any]())
            case "/rest/v1/subscriptions": return .json(200, [] as [Any])
            default: return .json(200, user)
            }
        }
        let service = service(store)
        let first = Task { try await service.currentAccount() }
        try await waitUntil { StubURLProtocol.requests.contains { $0.path == "/auth/v1/token" } }
        let joined = Task { try await service.validSession() }
        try await Task.sleep(for: .milliseconds(50))
        try await service.signOut()

        await assertThrows(.authRequired) { _ = try await first.value }
        await assertThrows(.authRequired) { _ = try await joined.value }
        XCTAssertNil(store.loadSession())
        XCTAssertNil(store.loadSnapshot())
        XCTAssertEqual(store.sessionWrites, 1) // only the session the test started with
        let after = try await service.currentAccount()
        XCTAssertNil(after)
        XCTAssertEqual(store.snapshotItems(), paired)
    }

    // MARK: Apple with two-step verification (L2)

    func testAppleWithTotpLogsOutAal1() async throws {
        let store = MemoryAccountSessionStore()
        let aal1 = token(aal: "aal1")
        let user = self.user(totp: "verified", provider: "apple")
        StubURLProtocol.install { request in
            switch (request.method, request.path) {
            case ("POST", "/auth/v1/token"): return .json(200, aal1)
            case ("GET", "/auth/v1/user"): return .json(200, user)
            case ("POST", "/auth/v1/logout"): return .json(204, [String: Any]())
            default: return .json(404, [String: Any]())
            }
        }
        let service = service(store)
        await assertThrows(.appleFailed) {
            try await service.signInWithApple(identityToken: Data("apple-id-token".utf8), nonce: "nonce-1")
        }
        let logout = try XCTUnwrap(StubURLProtocol.requests.first { $0.path == "/auth/v1/logout" })
        XCTAssertEqual(logout.query["scope"], "local")
        assertCommonHeaders(logout, bearer: aal1["access_token"] as? String)
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.sessionWrites, 0)
        await assertThrows(.authRequired) { try await service.verifyTotp(code: "123456") }
    }

    // MARK: I3

    func testTotpEnrollmentDescriptionRedacted() {
        let enrollment = TotpEnrollment(otpauthURI: "otpauth://totp/NexusPC:a?secret=SECRETKEY42&issuer=NexusPC",
                                        secret: "SECRETKEY42")
        for text in [String(describing: enrollment), enrollment.debugDescription, String(reflecting: enrollment),
                     "\(enrollment)", enrollment.description] {
            XCTAssertFalse(text.contains("SECRETKEY42"), text)
            XCTAssertFalse(text.contains("otpauth"), text)
            XCTAssertEqual(text, "TotpEnrollment(<redacted>)")
        }
        XCTAssertEqual(enrollment, TotpEnrollment(otpauthURI: enrollment.otpauthURI, secret: enrollment.secret))
    }

    // MARK: Security (A6)

    func testChangePasswordChecksCurrentFirst() async throws {
        let store = signedInStore()
        let user = self.user()
        StubURLProtocol.install { request in
            request.path == "/auth/v1/token" ? self.error(400, "invalid_credentials") : .json(200, user)
        }
        await assertThrows(.credentials) { try await self.service(store).changePassword(current: "wrong", new: "new-password-1") }
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.method == "PUT" })

        let token = self.token()
        StubURLProtocol.install { request in
            switch (request.method, request.path) {
            case ("POST", "/auth/v1/token"): return .json(200, token)
            case ("PUT", _): return self.error(422, "weak_password")
            default: return .json(200, user)
            }
        }
        await assertThrows(.weakPassword) { try await self.service(store).changePassword(current: self.password, new: "123") }
    }

    func testTotpEnrollmentDeletesUnfinishedFactorAndConfirms() async throws {
        let store = signedInStore()
        let user = self.user(totp: "unverified")
        let aal2 = token(aal: "aal2")
        StubURLProtocol.install { request in
            switch (request.method, request.path) {
            case ("GET", "/auth/v1/user"): return .json(200, user)
            case ("DELETE", _): return .json(200, [String: Any]())
            case ("POST", "/auth/v1/factors"):
                return .json(200, ["id": "factor-2", "type": "totp",
                                   "totp": ["uri": "otpauth://totp/x", "secret": "SECRET", "qr_code": "svg"]] as [String: Any])
            case ("POST", "/auth/v1/factors/factor-2/challenge"): return .json(200, ["id": "c2"])
            case ("POST", "/auth/v1/factors/factor-2/verify"): return .json(200, aal2)
            default: return .json(404, [String: Any]())
            }
        }
        let service = service(store)
        let enrollment = try await service.beginTotpEnrollment()
        XCTAssertEqual(enrollment, TotpEnrollment(otpauthURI: "otpauth://totp/x", secret: "SECRET"))
        let requests = StubURLProtocol.requests
        XCTAssertTrue(requests.contains { $0.method == "DELETE" && $0.path == "/auth/v1/factors/factor-1" })
        let create = try XCTUnwrap(requests.first { $0.method == "POST" && $0.path == "/auth/v1/factors" })
        XCTAssertEqual(create.json?["factor_type"] as? String, "totp")
        assertCommonHeaders(create, bearer: store.loadSession()?.accessToken)
        try await service.confirmTotpEnrollment(code: "123456")
        XCTAssertEqual(store.loadSession()?.assuranceLevel, "aal2")
    }

    func testDisableTotpVerifiesThenDeletes() async throws {
        let store = signedInStore(aal: "aal2")
        let user = self.user(totp: "verified")
        let aal2 = token(aal: "aal2")
        StubURLProtocol.install { request in
            switch (request.method, request.path) {
            case ("GET", "/auth/v1/user"): return .json(200, user)
            case ("POST", "/auth/v1/factors/factor-1/challenge"): return .json(200, ["id": "c1"])
            case ("POST", "/auth/v1/factors/factor-1/verify"): return .json(200, aal2)
            case ("DELETE", "/auth/v1/factors/factor-1"): return .json(200, ["id": "factor-1"])
            default: return .json(404, [String: Any]())
            }
        }
        try await service(store).disableTotp(code: "123456")
        let methods = StubURLProtocol.requests.map { "\($0.method) \($0.path)" }
        XCTAssertEqual(methods.suffix(3), ["POST /auth/v1/factors/factor-1/challenge", "POST /auth/v1/factors/factor-1/verify",
                                           "DELETE /auth/v1/factors/factor-1"])
    }

    // MARK: Sign-out: only account.* is cleared

    func testSignOutOfflineStillClearsOnlyAccountItems() async throws {
        let store = signedInStore()
        try store.saveSnapshot(CachedAccountSnapshot(AccountSnapshot(email: email, signInMethod: .password, plan: .free,
                                                                     totpEnabled: false, fetchedAt: now)))
        StubURLProtocol.install { _ in .failure(.notConnectedToInternet) }
        try await service(store).signOut()
        XCTAssertNil(store.loadSession())
        XCTAssertNil(store.loadSnapshot())
        XCTAssertEqual(store.snapshotItems(), paired)
        XCTAssertEqual(StubURLProtocol.requests.first?.query["scope"], "local")
    }

    func testSignOutEverywhereUsesGlobalScope() async throws {
        let store = signedInStore()
        let access = store.loadSession()?.accessToken
        StubURLProtocol.install { _ in .json(204, [String: Any]()) }
        try await service(store).signOutEverywhere()
        let request = try XCTUnwrap(StubURLProtocol.requests.first)
        XCTAssertEqual(request.path, "/auth/v1/logout")
        XCTAssertEqual(request.query["scope"], "global")
        assertCommonHeaders(request, bearer: access)
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.snapshotItems(), paired)
    }

    // MARK: Current account

    func testCurrentAccountReadsUserAndSubscriptions() async throws {
        let store = signedInStore()
        let access = store.loadSession()?.accessToken
        let user = self.user(totp: "verified", provider: "apple")
        StubURLProtocol.install { request in
            if request.path == "/rest/v1/subscriptions" {
                return .json(200, [["id": "s1", "status": "active", "current_period_end": "2030-01-01T00:00:00.123456+00:00",
                                    "updated_at": "2026-11-01T00:00:00+00:00"]])
            }
            return .json(200, user)
        }
        let snapshot = try await service(store).currentAccount()
        XCTAssertEqual(snapshot, AccountSnapshot(email: email, signInMethod: .apple, plan: .pro, totpEnabled: true, fetchedAt: now))
        let rest = try XCTUnwrap(StubURLProtocol.requests.first { $0.path == "/rest/v1/subscriptions" })
        XCTAssertEqual(rest.method, "GET")
        XCTAssertEqual(rest.query["select"], "status,current_period_end,updated_at,id")
        assertCommonHeaders(rest, bearer: access)
        XCTAssertEqual(store.loadSnapshot()?.snapshot, snapshot)
    }

    func testCurrentAccountSignedOutIsNil() async throws {
        StubURLProtocol.install { _ in .json(500, [String: Any]()) }
        let snapshot = try await service(MemoryAccountSessionStore()).currentAccount()
        XCTAssertNil(snapshot)
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testCurrentAccountOfflineReturnsCache() async throws {
        let store = signedInStore()
        let old = AccountSnapshot(email: email, signInMethod: .password, plan: .pro, totpEnabled: false,
                                  fetchedAt: now.addingTimeInterval(-86400))
        try store.saveSnapshot(CachedAccountSnapshot(old))
        StubURLProtocol.install { _ in .failure(.networkConnectionLost) }
        let snapshot = try await service(store).currentAccount()
        XCTAssertEqual(snapshot, old)
    }

    func testCurrentAccount401ClearsSession() async {
        let store = signedInStore()
        StubURLProtocol.install { _ in self.error(401, "bad_jwt") }
        await assertThrows(.authRequired) { _ = try await self.service(store).currentAccount() }
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.snapshotItems(), paired)
    }

    // MARK: Refresh

    func testRefreshRunsOnceForParallelCalls() async throws {
        let store = signedInStore(expiresIn: 59)
        let fresh = token(aal: "aal1")
        let user = self.user()
        StubURLProtocol.install { request in
            switch request.path {
            case "/auth/v1/token": return .json(200, fresh)
            case "/rest/v1/subscriptions": return .json(200, [] as [Any])
            default: return .json(200, user)
            }
        }
        let service = service(store)
        async let first = service.currentAccount()
        async let second = service.currentAccount()
        async let third = service.currentAccount()
        _ = try await (first, second, third)
        let refreshes = StubURLProtocol.requests.filter { $0.path == "/auth/v1/token" }
        XCTAssertEqual(refreshes.count, 1)
        XCTAssertEqual(refreshes.first?.query["grant_type"], "refresh_token")
        XCTAssertEqual(refreshes.first?.json?["refresh_token"] as? String, "r0")
        assertCommonHeaders(refreshes[0], bearer: nil)
        XCTAssertEqual(store.loadSession()?.refreshToken, "refresh-aal1")
    }

    func testNoRefreshWithMoreThan60SecondsLeft() async throws {
        let store = signedInStore(expiresIn: 61)
        let user = self.user()
        StubURLProtocol.install { request in
            request.path == "/rest/v1/subscriptions" ? .json(200, [] as [Any]) : .json(200, user)
        }
        _ = try await service(store).currentAccount()
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.path == "/auth/v1/token" })
    }

    func testRefreshRefusedClearsStore() async {
        let store = signedInStore(expiresIn: 10)
        StubURLProtocol.install { _ in self.error(400, "refresh_token_not_found") }
        await assertThrows(.authRequired) { _ = try await self.service(store).currentAccount() }
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.snapshotItems(), paired)
    }

    // MARK: Error mapping

    func testErrorMapping() {
        typealias F = GoTrueAccountService.HTTPFailure
        let map = GoTrueAccountService.accountError
        for code: URLError.Code in [.notConnectedToInternet, .timedOut, .cannotFindHost, .networkConnectionLost] {
            XCTAssertEqual(map(URLError(code), true), .offline)
        }
        XCTAssertEqual(map(URLError(.badServerResponse), true), .internal)
        XCTAssertEqual(map(F(status: 429, code: nil, retryAfter: 30), false), .rateLimited(retryAfter: 30))
        XCTAssertEqual(map(F(status: 400, code: "over_request_rate_limit", retryAfter: nil), false), .rateLimited(retryAfter: nil))
        XCTAssertEqual(map(F(status: 401, code: nil, retryAfter: nil), true), .authRequired)
        XCTAssertEqual(map(F(status: 403, code: nil, retryAfter: nil), true), .authRequired)
        XCTAssertEqual(map(F(status: 401, code: nil, retryAfter: nil), false), .internal)
        XCTAssertEqual(map(F(status: 422, code: "weak_password", retryAfter: nil), false), .weakPassword)
        XCTAssertEqual(map(F(status: 500, code: nil, retryAfter: nil), true), .internal)
        XCTAssertEqual(map(F(status: 418, code: "something_new", retryAfter: nil), true), .internal)
        XCTAssertEqual(GoTrueAccountService.signInError(F(status: 400, code: "invalid_credentials", retryAfter: nil)), .credentials)
        XCTAssertEqual(GoTrueAccountService.signInError(F(status: 400, code: nil, retryAfter: nil)), .credentials)
        XCTAssertEqual(GoTrueAccountService.retryAfterSeconds("12"), 12)
        XCTAssertNil(GoTrueAccountService.retryAfterSeconds("Wed, 21 Oct 2015 07:28:00 GMT"))
        XCTAssertEqual(GoTrueAccountService.errorCode(Data(#"{"code":400,"error_code":"weak_password","msg":"x"}"#.utf8)), "weak_password")
        XCTAssertEqual(GoTrueAccountService.errorCode(Data(#"{"error":"invalid_grant"}"#.utf8)), "invalid_grant")
    }

    // MARK: A7 PC sign-in (pc-login-describe / pc-login-approve)

    private func describeBody(_ extra: [String: Any] = [:]) -> [String: Any] {
        var body: [String: Any] = ["displayName": "GAMING-PC", "requestedAt": "2026-11-30T10:02:03.123Z"]
        for (key, value) in extra { body[key] = value }
        return body
    }

    private func describe(_ reply: StubURLProtocol.Reply, code: String = "abcd-efgh") async throws -> PcLoginRequest {
        StubURLProtocol.install { _ in reply }
        return try await service(signedInStore()).describePcLogin(userCode: code)
    }

    func testDescribeRequestShape() async throws {
        let store = signedInStore()
        StubURLProtocol.install { _ in .json(200, self.describeBody(["rebind": false])) }
        let result = try await service(store).describePcLogin(userCode: " abcd-efgh ")
        XCTAssertEqual(result.displayName, "GAMING-PC")
        XCTAssertEqual(result.requestedAt.timeIntervalSince1970, 1_796_032_923.123, accuracy: 0.001)
        XCTAssertEqual(result.rebind, false)
        let request = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/functions/v1/pc-login-describe")
        XCTAssertEqual(request.json as? [String: String], ["userCode": "ABCDEFGH"])
        assertCommonHeaders(request, bearer: Self.jwt(aal: "aal1"))
    }

    func testApproveRequestShapeAndEmptySuccess() async throws {
        for reply in [StubURLProtocol.Reply.json(200, [String: Any]()), .json(204, NSNull()), .json(200, NSNull())] {
            StubURLProtocol.install { _ in reply }
            try await service(signedInStore()).approvePcLogin(userCode: "ABCD EFGH")
            let request = try XCTUnwrap(StubURLProtocol.requests.last)
            XCTAssertEqual(StubURLProtocol.requests.count, 1, "no automatic retry")
            XCTAssertEqual(request.method, "POST")
            XCTAssertEqual(request.path, "/functions/v1/pc-login-approve")
            XCTAssertEqual(request.json as? [String: String], ["userCode": "ABCDEFGH"])
            assertCommonHeaders(request, bearer: Self.jwt(aal: "aal1"))
        }
    }

    func testDescribeRebindVariants() async throws {
        let isTrue = try await describe(.json(200, describeBody(["rebind": true])))
        XCTAssertEqual(isTrue.rebind, true)
        XCTAssertTrue(isTrue.showsRebindWarning)
        let isFalse = try await describe(.json(200, describeBody(["rebind": false])))
        XCTAssertEqual(isFalse.rebind, false)
        XCTAssertFalse(isFalse.showsRebindWarning)
        let missing = try await describe(.json(200, describeBody()))
        XCTAssertNil(missing.rebind)
        XCTAssertTrue(missing.showsRebindWarning)
        let string = try await describe(.json(200, describeBody(["rebind": "true"])))
        XCTAssertNil(string.rebind)
        let number = try await describe(.json(200, describeBody(["rebind": 1])))
        XCTAssertNil(number.rebind)
        let extra = try await describe(.json(200, describeBody(["rebind": false, "pcId": "x", "future": ["a": 1]])))
        XCTAssertEqual(extra.displayName, "GAMING-PC")
        XCTAssertEqual(extra.rebind, false)
        let noFraction = try await describe(.json(200, ["displayName": "PC", "requestedAt": "2026-11-30T10:02:03Z"]))
        XCTAssertEqual(noFraction.requestedAt, Date(timeIntervalSince1970: 1_796_032_923))
        let micro = try await describe(.json(200, ["displayName": "PC", "requestedAt": "2026-11-30T10:02:03.500000+00:00"]))
        XCTAssertEqual(micro.requestedAt.timeIntervalSince1970, 1_796_032_923.5, accuracy: 0.001)
    }

    func testDescribeBadAnswers() async {
        await assertThrows(.badRequest) { _ = try await self.describe(.json(200, ["displayName": "PC", "requestedAt": "soon"])) }
        await assertThrows(.badRequest) { _ = try await self.describe(.json(200, ["displayName": "", "requestedAt": "2026-11-30T10:02:03Z"])) }
        await assertThrows(.badRequest) { _ = try await self.describe(.json(200, ["requestedAt": "2026-11-30T10:02:03Z"])) }
        await assertThrows(.badRequest) { _ = try await self.describe(.json(200, NSNull())) }
    }

    func testPcLoginErrorCodes() async {
        let cases: [(StubURLProtocol.Reply, AccountError)] = [
            (.json(400, ["error": "code.invalid"]), .codeInvalid),
            (.json(409, ["error": "pcs.limit"]), .pcsLimit),
            (.json(429, ["error": "rate.limited", "retryAfter": 42]), .rateLimited(retryAfter: 42)),
            (.json(429, ["error": "rate.limited"], headers: ["Retry-After": "17"]), .rateLimited(retryAfter: 17)),
            (.json(429, ["error": "rate.limited", "retryAfter": 5], headers: ["Retry-After": "17"]), .rateLimited(retryAfter: 5)),
            (.json(429, ["error": "rate.limited"]), .rateLimited(retryAfter: nil)),
            (.json(401, ["error": "auth.required"]), .authRequired),
            (.json(400, ["error": "bad.request"]), .badRequest),
            (.json(500, ["error": "internal"]), .internal),
            (.json(418, ["error": "something.new"]), .internal),
            (.json(500, NSNull()), .internal),
            (.json(503, ["message": "gateway"]), .internal),
            (.failure(.notConnectedToInternet), .offline),
        ]
        for (reply, expected) in cases {
            await assertThrows(expected) { _ = try await self.describe(reply) }
            StubURLProtocol.install { _ in reply }
            await assertThrows(expected) { try await self.service(self.signedInStore()).approvePcLogin(userCode: "ABCDEFGH") }
            XCTAssertEqual(StubURLProtocol.requests.count, 1, "no automatic retry for \(expected)")
        }
    }

    func testPcLoginAuthRequiredEndsSession() async {
        let store = signedInStore()
        StubURLProtocol.install { _ in .json(401, ["error": "auth.required"]) }
        await assertThrows(.authRequired) { _ = try await self.service(store).describePcLogin(userCode: "ABCDEFGH") }
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.snapshotItems()["pc.paired"], Data("pc".utf8), "paired PCs are not touched")
    }

    func testPcLoginWithoutSessionSendsNothing() async {
        StubURLProtocol.install { _ in .json(200, self.describeBody()) }
        let signedOut = service(MemoryAccountSessionStore(items: paired))
        await assertThrows(.authRequired) { _ = try await signedOut.describePcLogin(userCode: "ABCDEFGH") }
        await assertThrows(.authRequired) { try await signedOut.approvePcLogin(userCode: "ABCDEFGH") }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testMalformedCodeIsNotSent() async {
        StubURLProtocol.install { _ in .json(200, self.describeBody()) }
        await assertThrows(.codeInvalid) { _ = try await self.service(self.signedInStore()).describePcLogin(userCode: "ABCD0EFG") }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    // MARK: A8 My Devices (my_pcs, pc-unlink)

    private let pcId = UUID(uuidString: "6F1C2A4E-0000-4000-8000-0000000000AB")!
    private var pcIdLower: String { "6f1c2a4e-0000-4000-8000-0000000000ab" }

    private func pcRow(name: String = "GAMING-PC", lastSeen: Any = NSNull()) -> [String: Any] {
        ["pc_id": pcIdLower, "display_name": name, "platform": "windows",
         "added_at": "2026-11-03T10:02:03.123456+00:00", "last_seen_at": lastSeen]
    }

    func testListPcsRequestShape() async throws {
        StubURLProtocol.install { _ in .json(200, [self.pcRow(lastSeen: "2026-11-30T10:02:03Z"), self.pcRow(name: "OFFICE")]) }
        let list = try await service(signedInStore()).listPcs()
        XCTAssertEqual(list.map(\.displayName), ["GAMING-PC", "OFFICE"])
        XCTAssertNotNil(list[0].lastSeenAt)
        XCTAssertNil(list[1].lastSeenAt)
        let request = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.path, "/rest/v1/my_pcs")
        XCTAssertEqual(request.query, ["select": "pc_id,display_name,platform,added_at,last_seen_at", "order": "added_at.asc"],
                       "no user_id filter: RLS returns only the user's rows")
        assertCommonHeaders(request, bearer: Self.jwt(aal: "aal1"))
    }

    func testListPcsErrors() async {
        await assertThrows(.badRequest) {
            StubURLProtocol.install { _ in .json(200, ["pc_id": "x"]) }
            _ = try await self.service(self.signedInStore()).listPcs()
        }
        StubURLProtocol.install { _ in .failure(.notConnectedToInternet) }
        await assertThrows(.offline) { _ = try await self.service(self.signedInStore()).listPcs() }
        let store = signedInStore()
        StubURLProtocol.install { _ in .json(401, ["code": "PGRST301", "message": "JWT expired"]) }
        await assertThrows(.authRequired) { _ = try await self.service(store).listPcs() }
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.snapshotItems()["pc.paired"], Data("pc".utf8), "paired PCs are not touched")
    }

    func testRenamePcRequestShape() async throws {
        StubURLProtocol.install { _ in .json(200, [self.pcRow(name: "Новое имя")]) }
        let renamed = try await service(signedInStore()).renamePc(pcId: pcId, displayName: "  Новое имя  ")
        XCTAssertEqual(renamed.displayName, "Новое имя")
        XCTAssertEqual(renamed.pcId, pcId)
        let request = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        XCTAssertEqual(request.method, "PATCH")
        XCTAssertEqual(request.path, "/rest/v1/my_pcs")
        XCTAssertEqual(request.query, ["pc_id": "eq.\(pcIdLower)"])
        XCTAssertEqual(request.json as? [String: String], ["display_name": "Новое имя"], "only display_name is sent")
        XCTAssertEqual(request.headers["Prefer"], "return=representation")
        assertCommonHeaders(request, bearer: Self.jwt(aal: "aal1"))
    }

    func testRenamePcAnswers() async {
        StubURLProtocol.install { _ in .json(200, [Any]()) }
        await assertThrows(.pcNotFound) { _ = try await self.service(self.signedInStore()).renamePc(pcId: self.pcId, displayName: "PC") }
        StubURLProtocol.install { _ in .json(400, ["code": "23514", "message": "violates check constraint"]) }
        await assertThrows(.badRequest) { _ = try await self.service(self.signedInStore()).renamePc(pcId: self.pcId, displayName: "PC") }
        StubURLProtocol.install { _ in .json(429, ["message": "slow down"], headers: ["Retry-After": "9"]) }
        await assertThrows(.rateLimited(retryAfter: 9)) {
            _ = try await self.service(self.signedInStore()).renamePc(pcId: self.pcId, displayName: "PC")
        }
        let store = signedInStore()
        StubURLProtocol.install { _ in .json(401, ["code": "PGRST301"]) }
        await assertThrows(.authRequired) { _ = try await self.service(store).renamePc(pcId: self.pcId, displayName: "PC") }
        XCTAssertNil(store.loadSession())
    }

    func testRenamePcInvalidNameIsNotSent() async {
        StubURLProtocol.install { _ in .json(200, [self.pcRow()]) }
        for name in ["", "   ", String(repeating: "Ж", count: 65), "PC\u{202E}", "PC\u{200B}", "PC\u{0007}", "PC\u{2028}"] {
            XCTAssertNil(AccountPcName.validate(name), "accepted \(name.debugDescription)")
            await assertThrows(.badRequest) { _ = try await self.service(self.signedInStore()).renamePc(pcId: self.pcId, displayName: name) }
        }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testUnlinkPcRequestShape() async throws {
        StubURLProtocol.install { _ in .json(200, [String: Any]()) }
        try await service(signedInStore()).unlinkPc(pcId: pcId)
        let request = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/functions/v1/pc-unlink")
        XCTAssertEqual(request.json as? [String: String], ["pcId": pcIdLower])
        assertCommonHeaders(request, bearer: Self.jwt(aal: "aal1"))
    }

    func testUnlinkPcErrors() async {
        let cases: [(StubURLProtocol.Reply, AccountError)] = [
            (.json(404, ["error": "pc.not_found"]), .pcNotFound),
            (.json(429, ["error": "rate.limited", "retryAfter": 12]), .rateLimited(retryAfter: 12)),
            (.json(400, ["error": "bad.request"]), .badRequest),
            (.json(500, ["error": "internal"]), .internal),
            (.failure(.notConnectedToInternet), .offline),
        ]
        for (reply, expected) in cases {
            StubURLProtocol.install { _ in reply }
            await assertThrows(expected) { try await self.service(self.signedInStore()).unlinkPc(pcId: self.pcId) }
            XCTAssertEqual(StubURLProtocol.requests.count, 1, "no automatic retry for \(expected)")
        }
        let store = signedInStore()
        StubURLProtocol.install { _ in .json(401, ["error": "auth.required"]) }
        await assertThrows(.authRequired) { try await self.service(store).unlinkPc(pcId: self.pcId) }
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.snapshotItems()["pc.paired"], Data("pc".utf8), "paired PCs are not touched")
    }

    func testMyDevicesWithoutSessionSendsNothing() async {
        StubURLProtocol.install { _ in .json(200, [String: Any]()) }
        let signedOut = service(MemoryAccountSessionStore(items: paired))
        await assertThrows(.authRequired) { _ = try await signedOut.listPcs() }
        await assertThrows(.authRequired) { _ = try await signedOut.renamePc(pcId: self.pcId, displayName: "PC") }
        await assertThrows(.authRequired) { try await signedOut.unlinkPc(pcId: self.pcId) }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testFunctionErrorPcNotFound() {
        XCTAssertEqual(GoTrueAccountService.functionError(status: 404, body: Data(#"{"error":"pc.not_found"}"#.utf8),
                                                          retryAfterHeader: nil), .pcNotFound)
    }

    // MARK: PCL-1: redirects are never followed

    private static let otherHost = "elsewhere.example.test"

    /// Every request to the project host answers 302 to another host; the other host would answer 200.
    private func installRedirect() {
        let token = self.token()
        StubURLProtocol.install { request in
            request.url.host == Self.otherHost
                ? .json(200, token)
                : .redirect(302, location: "https://\(Self.otherHost)/steal")
        }
    }

    private func assertNotFollowed(file: StaticString = #filePath, line: UInt = #line,
                                   _ body: () async throws -> Void) async {
        do {
            try await body()
            XCTFail("a redirect must fail", file: file, line: line)
        } catch {
            XCTAssertTrue(error is AccountError, "\(error)", file: file, line: line)
        }
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.url.host == Self.otherHost },
                       "no request goes to the redirect target", file: file, line: line)
        XCTAssertFalse(StubURLProtocol.requests.isEmpty, file: file, line: line)
    }

    func testAuthRedirectIsNotFollowed() async {
        installRedirect()
        let store = MemoryAccountSessionStore()
        await assertNotFollowed { _ = try await self.service(store).signIn(email: self.email, password: self.password) }
        XCTAssertNil(store.loadSession())
    }

    func testRestRedirectIsNotFollowed() async {
        installRedirect()
        await assertNotFollowed { _ = try await self.service(self.signedInStore()).listPcs() }
    }

    func testFunctionRedirectIsNotFollowed() async {
        installRedirect()
        await assertNotFollowed { _ = try await self.service(self.signedInStore()).describePcLogin(userCode: "ABCDEFGH") }
        installRedirect()
        await assertNotFollowed { try await self.service(self.signedInStore()).unlinkPc(pcId: self.pcId) }
    }

    // MARK: A8a Notifications (account_events)

    func testListEventsRequestShapeAndFilter() async throws {
        StubURLProtocol.install { _ in
            .json(200, [
                ["id": 2, "kind": "pc.renamed", "pc_display_name": "X", "created_at": "2026-11-29T10:00:00Z"],
                ["id": 1, "kind": "pc.rebound", "pc_display_name": "GAMING-PC", "created_at": "2026-11-28T14:02:03.123456+00:00"],
            ])
        }
        let list = try await service(signedInStore()).listEvents()
        XCTAssertEqual(list.accountId, "u", "the JWT sub")
        XCTAssertEqual(list.events.map(\.id), ["1"], "unknown kind dropped")
        let request = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(StubURLProtocol.requests.count, 1)
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.path, "/rest/v1/account_events")
        XCTAssertEqual(request.query, ["select": "id,kind,pc_display_name,created_at", "order": "created_at.desc",
                                       "limit": "50"])
        assertCommonHeaders(request, bearer: Self.jwt(aal: "aal1"))
    }

    func testListEventsErrors() async {
        await assertThrows(.badRequest) {
            StubURLProtocol.install { _ in .json(200, ["id": 1]) }
            _ = try await self.service(self.signedInStore()).listEvents()
        }
        StubURLProtocol.install { _ in .failure(.notConnectedToInternet) }
        await assertThrows(.offline) { _ = try await self.service(self.signedInStore()).listEvents() }
        let store = signedInStore()
        StubURLProtocol.install { _ in .json(401, ["code": "PGRST301", "message": "JWT expired"]) }
        await assertThrows(.authRequired) { _ = try await self.service(store).listEvents() }
        XCTAssertNil(store.loadSession(), "401 wipes the local session")
        XCTAssertEqual(store.snapshotItems()["pc.paired"], Data("pc".utf8), "paired PCs are not touched")
        let signedOut = service(MemoryAccountSessionStore())
        StubURLProtocol.install { _ in .json(200, [[String: Any]]()) }
        await assertThrows(.authRequired) { _ = try await signedOut.listEvents() }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty, "no session: nothing is sent")
    }

    func testListEventsRedirectIsNotFollowed() async {
        installRedirect()
        await assertNotFollowed { _ = try await self.service(self.signedInStore()).listEvents() }
    }

    // MARK: A9 delete-account (fresh re-sign-in, then deletion)

    /// Fresh-session JWT: deterministic (sorted keys) and different from the stored one (`sid`).
    private static func freshJwt(aal: String) -> String {
        let claims = ["aal": aal, "sid": "fresh", "sub": "u"]
        let payload = Base64URL.encode(try! JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys]))
        return "eyJhbGciOiJIUzI1NiJ9.\(payload).sig"
    }

    private func freshToken(aal: String = "aal1") -> [String: Any] {
        ["access_token": Self.freshJwt(aal: aal), "refresh_token": "fresh-refresh-\(aal)", "token_type": "bearer",
         "expires_in": 3600, "expires_at": now.timeIntervalSince1970 + 3600]
    }

    private func deleteStub(user: [String: Any]? = nil, grant: StubURLProtocol.Reply? = nil,
                            delete: StubURLProtocol.Reply = .json(200, [String: Any]())) {
        let user = user ?? self.user()
        let grant = grant ?? .json(200, freshToken())
        let aal2 = freshToken(aal: "aal2")
        StubURLProtocol.install { request in
            switch (request.method, request.path) {
            case ("GET", "/auth/v1/user"): return .json(200, user)
            case ("POST", "/auth/v1/token"): return grant
            case ("POST", "/auth/v1/factors/factor-1/challenge"): return .json(200, ["id": "challenge-1"])
            case ("POST", "/auth/v1/factors/factor-1/verify"):
                return request.json?["code"] as? String == "123456" ? .json(200, aal2) : self.error(422, "mfa_verification_failed")
            case ("POST", "/auth/v1/logout"): return .json(204, [String: Any]())
            case ("POST", "/functions/v1/delete-account"): return delete
            default: return self.error(404)
            }
        }
    }

    private var requestLine: [String] { StubURLProtocol.requests.map { "\($0.method) \($0.path)" } }

    func testDeleteAccountReauthThenDeleteOrder() async throws {
        let store = signedInStore()
        deleteStub()
        try await service(store).deleteAccount(password: password, totpCode: nil)
        XCTAssertEqual(requestLine, ["GET /auth/v1/user", "POST /auth/v1/token", "POST /functions/v1/delete-account"])
        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests[1].query["grant_type"], "password")
        XCTAssertEqual(requests[1].json?["email"] as? String, email)
        XCTAssertEqual(requests[1].json?["password"] as? String, password)
        XCTAssertEqual(requests[2].json?.isEmpty, true, "body is {}")
        assertCommonHeaders(requests[2], bearer: Self.freshJwt(aal: "aal1"))
    }

    func testDeleteAccountUsesFreshTokenNotStored() async throws {
        let store = signedInStore()
        let stored = try XCTUnwrap(store.loadSession()?.accessToken)
        deleteStub()
        try await service(store).deleteAccount(password: password, totpCode: nil)
        let delete = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(delete.path, "/functions/v1/delete-account")
        XCTAssertNotEqual(delete.headers["Authorization"], "Bearer \(stored)")
        XCTAssertEqual(delete.headers["Authorization"], "Bearer \(Self.freshJwt(aal: "aal1"))")
        assertCommonHeaders(StubURLProtocol.requests[0], bearer: stored)
    }

    func testDeleteAccountReauthRequiredMapsAndKeepsSession() async throws {
        let store = signedInStore()
        let before = store.loadSession()
        deleteStub(delete: .json(401, ["error": "reauth.required"]))
        await assertThrows(.reauthRequired) { try await self.service(store).deleteAccount(password: self.password, totpCode: nil) }
        XCTAssertEqual(store.loadSession(), before, "the stored session stays")
        let logout = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(logout.path, "/auth/v1/logout")
        XCTAssertEqual(logout.query["scope"], "local")
        assertCommonHeaders(logout, bearer: Self.freshJwt(aal: "aal1"))
        XCTAssertEqual(StubURLProtocol.requests.filter { $0.path == "/functions/v1/delete-account" }.count, 1, "no retry")
    }

    // MARK: A9 Apple (E7-5)

    private let appleIdToken = Data("apple-id-token".utf8)
    private let appleCode = "apple-auth-code"

    func testDeleteAppleAccountIdTokenThenDeleteWithCode() async throws {
        let store = signedInStore()
        let stored = try XCTUnwrap(store.loadSession()?.accessToken)
        deleteStub(delete: .json(200, ["apple_revoke": "failed", "subscription_active": true]))
        let result = try await service(store).deleteAppleAccount(identityToken: appleIdToken, nonce: "raw-nonce",
                                                                 authorizationCode: appleCode, totpCode: nil)
        XCTAssertEqual(result, DeleteAccountResult(appleRevokeFailed: true, subscriptionActive: true))
        XCTAssertEqual(requestLine, ["POST /auth/v1/token", "GET /auth/v1/user", "POST /functions/v1/delete-account"])
        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests[0].query["grant_type"], "id_token")
        XCTAssertEqual(requests[0].json?["provider"] as? String, "apple")
        XCTAssertEqual(requests[0].json?["id_token"] as? String, "apple-id-token")
        XCTAssertEqual(requests[0].json?["nonce"] as? String, "raw-nonce")
        assertCommonHeaders(requests[1], bearer: Self.freshJwt(aal: "aal1"))
        XCTAssertEqual(requests[2].json?["apple_authorization_code"] as? String, appleCode)
        XCTAssertEqual(requests[2].json?.count, 1)
        assertCommonHeaders(requests[2], bearer: Self.freshJwt(aal: "aal1"))
        XCTAssertNotEqual(requests[2].headers["Authorization"], "Bearer \(stored)")
        XCTAssertNil(store.loadSession(), "account data cleared after deletion")
    }

    func testDeleteAppleAccountCodeErrorsKeepSession() async throws {
        let cases: [(String, Int, AccountError)] = [("apple.code_invalid", 400, .appleCodeInvalid),
                                                    ("apple.code_required", 400, .appleCodeRequired),
                                                    ("reauth.required", 401, .reauthRequired)]
        for (code, status, expected) in cases {
            let store = signedInStore()
            let before = store.loadSession()
            deleteStub(delete: .json(status, ["error": code]))
            await assertThrows(expected) {
                _ = try await self.service(store).deleteAppleAccount(identityToken: self.appleIdToken, nonce: "n",
                                                                     authorizationCode: self.appleCode, totpCode: nil)
            }
            XCTAssertEqual(store.loadSession(), before, "\(code): the stored session stays, nothing deleted")
            XCTAssertEqual(StubURLProtocol.requests.last?.path, "/auth/v1/logout", "the fresh session is ended")
            XCTAssertEqual(StubURLProtocol.requests.filter { $0.path == "/functions/v1/delete-account" }.count, 1)
        }
    }

    func testDeleteAppleAccountFailedAppleGrantSendsNoDelete() async throws {
        let store = signedInStore()
        deleteStub(grant: error(400, "invalid_grant"))
        await assertThrows(.appleFailed) {
            _ = try await self.service(store).deleteAppleAccount(identityToken: self.appleIdToken, nonce: "n",
                                                                 authorizationCode: self.appleCode, totpCode: nil)
        }
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.path == "/functions/v1/delete-account" })
        XCTAssertNotNil(store.loadSession())
    }

    func testDeleteAppleAccountOtherAppleIdIsRejected() async throws {
        let store = signedInStore()
        let before = store.loadSession()
        let claims = ["aal": "aal1", "sid": "fresh", "sub": "other-user"]
        let payload = Base64URL.encode(try JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys]))
        let otherJwt = "eyJhbGciOiJIUzI1NiJ9.\(payload).sig"
        var grant = freshToken()
        grant["access_token"] = otherJwt
        deleteStub(grant: .json(200, grant))
        await assertThrows(.appleAccountMismatch) {
            _ = try await self.service(store).deleteAppleAccount(identityToken: self.appleIdToken, nonce: "n",
                                                                 authorizationCode: self.appleCode, totpCode: nil)
        }
        XCTAssertEqual(requestLine, ["POST /auth/v1/token", "POST /auth/v1/logout"])
        assertCommonHeaders(StubURLProtocol.requests[1], bearer: otherJwt)
        XCTAssertEqual(store.loadSession(), before, "nothing deleted, nothing local cleared")
        XCTAssertEqual(store.items["pc.paired"], paired["pc.paired"])
    }

    func testDeleteAppleAccountWithTotpVerifiesToAal2ThenDeletes() async throws {
        let store = signedInStore()
        deleteStub(user: user(totp: "verified", provider: "apple"))
        _ = try await service(store).deleteAppleAccount(identityToken: appleIdToken, nonce: "n",
                                                        authorizationCode: appleCode, totpCode: "123456")
        XCTAssertEqual(requestLine, ["POST /auth/v1/token", "GET /auth/v1/user",
                                     "POST /auth/v1/factors/factor-1/challenge", "POST /auth/v1/factors/factor-1/verify",
                                     "POST /functions/v1/delete-account"])
        let delete = try XCTUnwrap(StubURLProtocol.requests.last)
        assertCommonHeaders(delete, bearer: Self.freshJwt(aal: "aal2"))
        XCTAssertEqual(delete.json?["apple_authorization_code"] as? String, appleCode)
        XCTAssertNil(store.loadSession())
    }

    func testDeleteAppleAccountTotpMissingOrWrongSendsNoDelete() async throws {
        for (code, expected) in [(nil, AccountError.totpRequired), ("000000", .totpInvalid)] as [(String?, AccountError)] {
            let store = signedInStore()
            let before = store.loadSession()
            deleteStub(user: user(totp: "verified", provider: "apple"))
            await assertThrows(expected) {
                _ = try await self.service(store).deleteAppleAccount(identityToken: self.appleIdToken, nonce: "n",
                                                                     authorizationCode: self.appleCode, totpCode: code)
            }
            XCTAssertFalse(StubURLProtocol.requests.contains { $0.path == "/functions/v1/delete-account" },
                           "the Apple code is never sent without aal2")
            XCTAssertEqual(StubURLProtocol.requests.last?.path, "/auth/v1/logout", "the aal1 session is ended")
            XCTAssertEqual(store.loadSession(), before)
        }
    }

    func testDeleteAppleAccountTotpThenStaleAppleCode() async throws {
        let store = signedInStore()
        let before = store.loadSession()
        deleteStub(user: user(totp: "verified", provider: "apple"), delete: .json(400, ["error": "apple.code_invalid"]))
        await assertThrows(.appleCodeInvalid) {
            _ = try await self.service(store).deleteAppleAccount(identityToken: self.appleIdToken, nonce: "n",
                                                                 authorizationCode: self.appleCode, totpCode: "123456")
        }
        XCTAssertEqual(store.loadSession(), before, "nothing deleted: sign in with Apple again")
    }

    func testDeleteAccountTotpRequiredWithoutCode() async throws {
        let store = signedInStore(aal: "aal2")
        let before = store.loadSession()
        deleteStub(user: user(totp: "verified"))
        await assertThrows(.totpRequired) { try await self.service(store).deleteAccount(password: self.password, totpCode: nil) }
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.path.hasPrefix("/functions/") }, "delete is not called")
        let logout = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(logout.path, "/auth/v1/logout")
        XCTAssertEqual(logout.query["scope"], "local")
        assertCommonHeaders(logout, bearer: Self.freshJwt(aal: "aal1"))
        XCTAssertEqual(store.loadSession(), before)
    }

    func testDeleteAccountWithTotpUsesAal2Token() async throws {
        let store = signedInStore(aal: "aal2")
        deleteStub(user: user(totp: "verified"))
        try await service(store).deleteAccount(password: password, totpCode: "123456")
        XCTAssertEqual(requestLine, ["GET /auth/v1/user", "POST /auth/v1/token",
                                     "POST /auth/v1/factors/factor-1/challenge", "POST /auth/v1/factors/factor-1/verify",
                                     "POST /functions/v1/delete-account"])
        let requests = StubURLProtocol.requests
        assertCommonHeaders(requests[2], bearer: Self.freshJwt(aal: "aal1"))
        assertCommonHeaders(requests[3], bearer: Self.freshJwt(aal: "aal1"))
        assertCommonHeaders(requests[4], bearer: Self.freshJwt(aal: "aal2"))
        XCTAssertNil(store.loadSession())

        // Wrong code: .totpInvalid, nothing deleted, the stored session stays.
        let other = signedInStore(aal: "aal2")
        deleteStub(user: user(totp: "verified"))
        await assertThrows(.totpInvalid) { try await self.service(other).deleteAccount(password: self.password, totpCode: "000000") }
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.path.hasPrefix("/functions/") })
        XCTAssertNotNil(other.loadSession())
    }

    func testDeleteAccountWrongPasswordNoDelete() async {
        let store = signedInStore()
        deleteStub(grant: error(400, "invalid_credentials"))
        await assertThrows(.credentials) { try await self.service(store).deleteAccount(password: "wrong", totpCode: nil) }
        XCTAssertEqual(requestLine, ["GET /auth/v1/user", "POST /auth/v1/token"])
        XCTAssertNotNil(store.loadSession())
    }

    func testDeleteAccountWipesLocalOnSuccess() async throws {
        let store = signedInStore()
        try store.saveSnapshot(CachedAccountSnapshot(AccountSnapshot(email: email, signInMethod: .password, plan: .free,
                                                                     totpEnabled: false, fetchedAt: now)))
        deleteStub()
        let service = service(store)
        try await service.deleteAccount(password: password, totpCode: nil)
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.snapshotItems()["pc.paired"], Data("pc".utf8), "paired PCs are not touched")
        XCTAssertEqual(store.snapshotItems()["device.identity"], Data("key".utf8), "device key is not touched")
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.path == "/auth/v1/logout" })
        let current = try await service.currentAccount()
        XCTAssertNil(current)
    }

    func testDeleteAccountRateLimitedRetryAfter() async throws {
        let store = signedInStore()
        let before = store.loadSession()
        deleteStub(delete: .json(429, ["error": "rate.limited", "retryAfter": 1200]))
        await assertThrows(.rateLimited(retryAfter: 1200)) {
            try await self.service(store).deleteAccount(password: self.password, totpCode: nil)
        }
        XCTAssertEqual(store.loadSession(), before)
        XCTAssertEqual(StubURLProtocol.requests.last?.path, "/auth/v1/logout")
    }

    func testDeleteAccountInternalThenRetrySucceeds() async throws {
        let store = signedInStore()
        let service = service(store)
        deleteStub(delete: .json(500, ["error": "internal"]))
        await assertThrows(.internal) { try await service.deleteAccount(password: self.password, totpCode: nil) }
        XCTAssertNotNil(store.loadSession())
        XCTAssertEqual(StubURLProtocol.requests.filter { $0.path == "/functions/v1/delete-account" }.count, 1, "no automatic retry")
        XCTAssertEqual(StubURLProtocol.requests.last?.path, "/auth/v1/logout")

        deleteStub()
        try await service.deleteAccount(password: password, totpCode: nil)
        XCTAssertEqual(requestLine, ["GET /auth/v1/user", "POST /auth/v1/token", "POST /functions/v1/delete-account"])
        XCTAssertNil(store.loadSession())
    }

    func testDeleteAccountTotpInvalidEndsFreshAal1SessionAndKeepsStored() async throws {
        let store = signedInStore(aal: "aal2")
        let before = store.loadSession()
        deleteStub(user: user(totp: "verified"))
        await assertThrows(.totpInvalid) { try await self.service(store).deleteAccount(password: self.password, totpCode: "000000") }
        let logout = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(logout.method, "POST")
        XCTAssertEqual(logout.path, "/auth/v1/logout")
        XCTAssertEqual(logout.query["scope"], "local")
        assertCommonHeaders(logout, bearer: Self.freshJwt(aal: "aal1"))
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.path.hasPrefix("/functions/") })
        XCTAssertEqual(store.loadSession(), before, "the stored session is not changed")
    }

    func testDeleteAccountInternalEndsFreshSessionAndKeepsStored() async throws {
        let store = signedInStore()
        let before = store.loadSession()
        deleteStub(delete: .json(500, ["error": "internal"]))
        await assertThrows(.internal) { try await self.service(store).deleteAccount(password: self.password, totpCode: nil) }
        let logout = try XCTUnwrap(StubURLProtocol.requests.last)
        XCTAssertEqual(logout.method, "POST")
        XCTAssertEqual(logout.path, "/auth/v1/logout")
        XCTAssertEqual(logout.query["scope"], "local")
        assertCommonHeaders(logout, bearer: Self.freshJwt(aal: "aal1"))
        XCTAssertEqual(store.loadSession(), before, "the stored session is not changed")
    }

    func testDeleteAccountOtherErrors() async {
        for (reply, expected) in [(StubURLProtocol.Reply.json(400, ["error": "bad.request"]), AccountError.badRequest),
                                  (.failure(.notConnectedToInternet), .offline)] {
            let store = signedInStore()
            deleteStub(delete: reply)
            await assertThrows(expected) { try await self.service(store).deleteAccount(password: self.password, totpCode: nil) }
            XCTAssertNotNil(store.loadSession())
        }
        let store = signedInStore()
        deleteStub(delete: .json(401, ["error": "auth.required"]))
        await assertThrows(.authRequired) { try await self.service(store).deleteAccount(password: self.password, totpCode: nil) }
        XCTAssertNil(store.loadSession())
        XCTAssertEqual(store.snapshotItems()["pc.paired"], Data("pc".utf8))
    }

    func testDeleteAccountWithoutSessionSendsNothing() async {
        deleteStub()
        await assertThrows(.authRequired) {
            try await self.service(MemoryAccountSessionStore(items: self.paired)).deleteAccount(password: self.password, totpCode: nil)
        }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    }

    func testFunctionErrorMapsReauthRequired() {
        XCTAssertEqual(GoTrueAccountService.functionError(status: 401, body: Data(#"{"error":"reauth.required"}"#.utf8),
                                                          retryAfterHeader: nil), .reauthRequired)
        XCTAssertEqual(GoTrueAccountService.functionError(status: 403, body: Data(#"{"error":"reauth.required"}"#.utf8),
                                                          retryAfterHeader: nil), .reauthRequired)
    }

    // MARK: Google (G-2)

    private let googleCallback = URL(string: "nexuspc://auth-callback?code=google-code-1")!
    private let googleVerifier = "verifier-0123456789-abcdefghijklmnopqrstuvwxyz-ABCDEFG"

    func testGoogleAuthorizeURLFromConfigOnly() throws {
        let url = try XCTUnwrap(service(MemoryAccountSessionStore()).googleAuthorizeURL(verifier: googleVerifier))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.scheme, "https")
        XCTAssertEqual(components.host, "project.example.test")
        XCTAssertEqual(components.path, "/auth/v1/authorize")
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query, ["provider": "google", "redirect_to": "nexuspc://auth-callback",
                               "code_challenge": PKCE.challenge(for: googleVerifier), "code_challenge_method": "s256"])
        XCTAssertFalse(url.absoluteString.contains(googleVerifier), "only the challenge leaves the iPhone")
        // S256: base64url(SHA256(verifier)), no padding.
        let digest = Base64URL.encode(Data(SHA256.hash(data: Data(googleVerifier.utf8))))
        XCTAssertEqual(query["code_challenge"], digest)
    }

    func testGoogleCallbackParsing() {
        XCTAssertEqual(GoogleSignIn.parseCallback(googleCallback), .code("google-code-1"))
        XCTAssertEqual(GoogleSignIn.parseCallback(URL(string: "NEXUSPC://AUTH-CALLBACK?code=abc")!), .code("abc"))
        let error = GoogleSignIn.parseCallback(
            URL(string: "nexuspc://auth-callback?error=server_error&error_description=Unable%20to%20exchange")!)
        XCTAssertEqual(error, .error(code: "server_error", description: "Unable to exchange"))
        let fragment = GoogleSignIn.parseCallback(
            URL(string: "nexuspc://auth-callback#error=access_denied&error_description=denied")!)
        XCTAssertEqual(fragment, .error(code: "access_denied", description: "denied"))
        XCTAssertTrue(fragment.isAccessDenied)
        XCTAssertEqual(GoogleSignIn.parseCallback(URL(string: "evil://auth-callback?code=abc")!), .invalid)
        XCTAssertEqual(GoogleSignIn.parseCallback(URL(string: "https://auth-callback?code=abc")!), .invalid)
        XCTAssertEqual(GoogleSignIn.parseCallback(URL(string: "nexuspc://auth/confirm?code=abc")!), .invalid)
        XCTAssertEqual(GoogleSignIn.parseCallback(URL(string: "nexuspc://auth-callback")!), .invalid)
        XCTAssertEqual(GoogleSignIn.parseCallback(URL(string: "nexuspc://auth-callback?code=")!), .invalid)
        XCTAssertEqual(GoogleSignIn.parseCallback(URL(string: "nexuspc://auth-callback?code=a&code=b")!), .invalid)
        XCTAssertEqual(GoogleSignIn.parseCallback(URL(string: "nexuspc://auth-callback?code=a%20b")!), .invalid)
    }

    func testGoogleSignInExchangesCodeAndDropsProviderTokens() async throws {
        let store = MemoryAccountSessionStore()
        var grant = token()
        grant["provider_token"] = "google-access-token-secret"
        grant["provider_refresh_token"] = "google-refresh-token-secret"
        let user = self.user(provider: "google")
        StubURLProtocol.install { request in
            switch (request.method, request.path) {
            case ("POST", "/auth/v1/token"): return .json(200, grant)
            case ("GET", "/auth/v1/user"): return .json(200, user)
            default: return .json(404, [String: Any]())
            }
        }
        try await service(store).signInWithGoogle(callbackURL: googleCallback, verifier: googleVerifier)
        XCTAssertEqual(requestLine, ["POST /auth/v1/token", "GET /auth/v1/user"])
        let exchange = StubURLProtocol.requests[0]
        XCTAssertEqual(exchange.query["grant_type"], "pkce")
        XCTAssertEqual(exchange.json?["auth_code"] as? String, "google-code-1")
        XCTAssertEqual(exchange.json?["code_verifier"] as? String, googleVerifier)
        assertCommonHeaders(exchange, bearer: nil)
        XCTAssertEqual(store.loadSession()?.refreshToken, "refresh-aal1")
        for (_, data) in store.items {
            let text = String(decoding: data, as: UTF8.self)
            XCTAssertFalse(text.contains("google-access-token-secret"), "provider_token is never stored")
            XCTAssertFalse(text.contains("google-refresh-token-secret"), "provider_refresh_token is never stored")
        }
        XCTAssertNil(store.loadPKCE(), "the Google verifier is never written to the Keychain")
    }

    func testGoogleSignInBadCallbackSendsNothing() async throws {
        StubURLProtocol.install { _ in .json(500, [String: Any]()) }
        let store = MemoryAccountSessionStore()
        let service = service(store)
        await assertThrows(.googleFailed) {
            try await service.signInWithGoogle(callbackURL: URL(string: "evil://auth-callback?code=abc")!,
                                               verifier: self.googleVerifier)
        }
        await assertThrows(.googleFailed) {
            try await service.signInWithGoogle(callbackURL: URL(string: "nexuspc://auth-callback")!,
                                               verifier: self.googleVerifier)
        }
        await assertThrows(.googleFailed) {
            try await service.signInWithGoogle(
                callbackURL: URL(string: "nexuspc://auth-callback?error=server_error&error_description=x")!,
                verifier: self.googleVerifier)
        }
        await assertThrows(.googleCancelled) {
            try await service.signInWithGoogle(callbackURL: URL(string: "nexuspc://auth-callback?error=access_denied")!,
                                               verifier: self.googleVerifier)
        }
        await assertThrows(.googleFailed) {
            try await service.signInWithGoogle(callbackURL: self.googleCallback, verifier: "")
        }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty)
        XCTAssertNil(store.loadSession())
    }

    func testGoogleSignInRefusedCodeAndOffline() async throws {
        StubURLProtocol.install { _ in self.error(400, "flow_state_not_found") }
        let store = MemoryAccountSessionStore()
        await assertThrows(.googleFailed) {
            try await self.service(store).signInWithGoogle(callbackURL: self.googleCallback, verifier: self.googleVerifier)
        }
        StubURLProtocol.install { _ in self.error(429, "over_request_rate_limit", headers: ["Retry-After": "7"]) }
        await assertThrows(.rateLimited(retryAfter: 7)) {
            try await self.service(store).signInWithGoogle(callbackURL: self.googleCallback, verifier: self.googleVerifier)
        }
        XCTAssertNil(store.loadSession())
    }

    func testGoogleWithTotpLogsOutAal1() async throws {
        let store = MemoryAccountSessionStore()
        let aal1 = token(aal: "aal1")
        let user = self.user(totp: "verified", provider: "google")
        StubURLProtocol.install { request in
            switch (request.method, request.path) {
            case ("POST", "/auth/v1/token"): return .json(200, aal1)
            case ("GET", "/auth/v1/user"): return .json(200, user)
            case ("POST", "/auth/v1/logout"): return .json(204, [String: Any]())
            default: return .json(404, [String: Any]())
            }
        }
        await assertThrows(.googleFailed) {
            try await self.service(store).signInWithGoogle(callbackURL: self.googleCallback, verifier: self.googleVerifier)
        }
        XCTAssertEqual(StubURLProtocol.requests.last?.path, "/auth/v1/logout")
        XCTAssertNil(store.loadSession())
    }

    func testSignInMethodFromProvider() {
        XCTAssertEqual(GoTrueAccountService.signInMethod(provider: "google"), .google)
        XCTAssertEqual(GoTrueAccountService.signInMethod(provider: "apple"), .apple)
        XCTAssertEqual(GoTrueAccountService.signInMethod(provider: "email"), .password)
        XCTAssertEqual(GoTrueAccountService.signInMethod(provider: nil), .password)
    }

    func testDeleteGoogleAccountPkceThenDeleteWithEmptyBody() async throws {
        let store = signedInStore()
        deleteStub(user: user(provider: "google"), delete: .json(200, ["subscription_active": true]))
        let result = try await service(store).deleteGoogleAccount(callbackURL: googleCallback, verifier: googleVerifier,
                                                                   totpCode: nil)
        XCTAssertEqual(result, DeleteAccountResult(subscriptionActive: true))
        XCTAssertEqual(requestLine, ["POST /auth/v1/token", "GET /auth/v1/user", "POST /functions/v1/delete-account"])
        let requests = StubURLProtocol.requests
        XCTAssertEqual(requests[0].query["grant_type"], "pkce")
        XCTAssertEqual(requests[0].json?["code_verifier"] as? String, googleVerifier)
        XCTAssertEqual(requests[2].json?.count, 0, "the body is {}")
        assertCommonHeaders(requests[2], bearer: Self.freshJwt(aal: "aal1"))
        XCTAssertNil(store.loadSession(), "account data cleared after deletion")
        XCTAssertEqual(store.items["pc.paired"], paired["pc.paired"])
    }

    func testDeleteGoogleAccountOtherGoogleAccountIsRejected() async throws {
        let store = signedInStore()
        let before = store.loadSession()
        let claims = ["aal": "aal1", "sid": "fresh", "sub": "other-user"]
        let payload = Base64URL.encode(try JSONSerialization.data(withJSONObject: claims, options: [.sortedKeys]))
        let otherJwt = "eyJhbGciOiJIUzI1NiJ9.\(payload).sig"
        var grant = freshToken()
        grant["access_token"] = otherJwt
        deleteStub(grant: .json(200, grant))
        await assertThrows(.googleAccountMismatch) {
            _ = try await self.service(store).deleteGoogleAccount(callbackURL: self.googleCallback,
                                                                  verifier: self.googleVerifier, totpCode: nil)
        }
        XCTAssertEqual(requestLine, ["POST /auth/v1/token", "POST /auth/v1/logout"])
        assertCommonHeaders(StubURLProtocol.requests[1], bearer: otherJwt)
        XCTAssertEqual(store.loadSession(), before, "nothing deleted, nothing local cleared")
    }

    func testDeleteGoogleAccountBadCallbackOrRefusedCodeSendsNoDelete() async throws {
        let store = signedInStore()
        deleteStub(grant: error(400, "flow_state_not_found"))
        await assertThrows(.googleFailed) {
            _ = try await self.service(store).deleteGoogleAccount(callbackURL: self.googleCallback,
                                                                  verifier: self.googleVerifier, totpCode: nil)
        }
        await assertThrows(.googleFailed) {
            _ = try await self.service(store).deleteGoogleAccount(callbackURL: URL(string: "evil://auth-callback?code=a")!,
                                                                  verifier: self.googleVerifier, totpCode: nil)
        }
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.path == "/functions/v1/delete-account" })
        XCTAssertNotNil(store.loadSession())
    }

    func testDeleteGoogleAccountReauthRequiredKeepsSession() async throws {
        let store = signedInStore()
        let before = store.loadSession()
        deleteStub(user: user(provider: "google"), delete: .json(401, ["error": "reauth.required"]))
        await assertThrows(.reauthRequired) {
            _ = try await self.service(store).deleteGoogleAccount(callbackURL: self.googleCallback,
                                                                  verifier: self.googleVerifier, totpCode: nil)
        }
        XCTAssertEqual(store.loadSession(), before)
        XCTAssertEqual(StubURLProtocol.requests.last?.path, "/auth/v1/logout", "the fresh session is ended")
    }

    func testDeleteGoogleAccountTotpMissingSendsNoDelete() async throws {
        let store = signedInStore()
        deleteStub(user: user(totp: "verified", provider: "google"))
        await assertThrows(.totpRequired) {
            _ = try await self.service(store).deleteGoogleAccount(callbackURL: self.googleCallback,
                                                                  verifier: self.googleVerifier, totpCode: nil)
        }
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.path == "/functions/v1/delete-account" })
        _ = try await service(store).deleteGoogleAccount(callbackURL: googleCallback, verifier: googleVerifier,
                                                         totpCode: "123456")
        XCTAssertTrue(StubURLProtocol.requests.contains { $0.path == "/functions/v1/delete-account" })
    }
}

/// Mutable values shared with @Sendable stub handlers.
final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

final class LockedDate: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Date
    init(_ date: Date) { stored = date }
    var value: Date {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
