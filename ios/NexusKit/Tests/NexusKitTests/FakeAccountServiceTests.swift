import XCTest
@testable import NexusKit

final class FakeAccountServiceTests: XCTestCase {
    private let email = "a@b.com"
    private let password = "password-1"

    private func fake(_ scenario: FakeAccountService.Scenario, signedIn: AccountSnapshot? = nil) -> FakeAccountService {
        FakeAccountService(scenario: scenario, signedIn: signedIn, delay: .zero)
    }

    private var signedInSnapshot: AccountSnapshot {
        AccountSnapshot(email: email, signInMethod: .password, plan: .free, totpEnabled: false, fetchedAt: Date())
    }

    private func assertThrows<T>(_ expected: AccountError, file: StaticString = #filePath, line: UInt = #line,
                                 _ body: () async throws -> T) async {
        do {
            _ = try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch let error as AccountError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("unexpected \(error)", file: file, line: line)
        }
    }

    func testSuccessSignsInAndSignsOut() async throws {
        let service = fake(.success)
        let result = try await service.signIn(email: email, password: password)
        XCTAssertEqual(result, .signedIn)
        let snapshot = try await service.currentAccount()
        XCTAssertEqual(snapshot?.email, email)
        XCTAssertEqual(snapshot?.signInMethod, .password)
        try await service.signOut()
        let after = try await service.currentAccount()
        XCTAssertNil(after)
    }

    func testCredentials() async {
        await assertThrows(.credentials) { try await self.fake(.credentials).signIn(email: self.email, password: self.password) }
    }

    func testSignUpFailedAndWeakPassword() async {
        await assertThrows(.signUpFailed) { try await self.fake(.signUpFailed).signUp(email: self.email, password: self.password) }
        await assertThrows(.weakPassword) { try await self.fake(.weakPassword).signUp(email: self.email, password: self.password) }
    }

    func testNeedsTotpThenVerify() async throws {
        let service = fake(.needsTotp)
        let result = try await service.signIn(email: email, password: password)
        XCTAssertEqual(result, .needsTotp)
        try await service.verifyTotp(code: "123456")
        let snapshot = try await service.currentAccount()
        XCTAssertEqual(snapshot?.totpEnabled, true)
    }

    func testTotpInvalid() async throws {
        let service = fake(.totpInvalid)
        let result = try await service.signIn(email: email, password: password)
        XCTAssertEqual(result, .needsTotp)
        await assertThrows(.totpInvalid) { try await service.verifyTotp(code: "123456") }
    }

    func testNeedsEmailConfirmation() async throws {
        let service = fake(.needsEmailConfirmation)
        let result = try await service.signIn(email: email, password: password)
        XCTAssertEqual(result, .needsEmailConfirmation)
        let confirmed = try await service.checkEmailConfirmed()
        XCTAssertFalse(confirmed)
        await service.setScenario(.success)
        let confirmedLater = try await service.checkEmailConfirmed()
        XCTAssertTrue(confirmedLater)
        let snapshot = try await service.currentAccount()
        XCTAssertEqual(snapshot?.email, email)
    }

    func testOfflineRateLimitedInternal() async {
        await assertThrows(.offline) { try await self.fake(.offline).signIn(email: self.email, password: self.password) }
        await assertThrows(.rateLimited(retryAfter: FakeAccountService.rateLimitRetryAfter)) {
            try await self.fake(.rateLimited).requestPasswordReset(email: self.email)
        }
        await assertThrows(.internal) { try await self.fake(.internal).currentAccount() }
    }

    func testApple() async throws {
        let token = Data("token".utf8)
        await assertThrows(.appleCancelled) { try await self.fake(.appleCancelled).signInWithApple(identityToken: token, nonce: "n") }
        await assertThrows(.appleFailed) { try await self.fake(.appleFailed).signInWithApple(identityToken: token, nonce: "n") }
        let service = fake(.success)
        try await service.signInWithApple(identityToken: token, nonce: "n")
        let snapshot = try await service.currentAccount()
        XCTAssertEqual(snapshot?.signInMethod, .apple)
    }

    func testPasswordResetIsAlwaysTheSameAnswer() async throws {
        // No scenario except transport ones makes the reset request reveal anything.
        for scenario in [FakeAccountService.Scenario.success, .credentials, .signUpFailed, .needsTotp] {
            try await fake(scenario).requestPasswordReset(email: "nobody@example.com")
        }
        await assertThrows(.authRequired) {
            try await self.fake(.success).setNewPassword(token: FakeAccountService.expiredResetToken, password: self.password)
        }
    }

    func testResetWithTotpNeedsCode() async throws {
        let service = fake(.resetNeedsTotp)
        await assertThrows(.totpRequired) { try await service.setNewPassword(token: "code-1", password: self.password) }
        await assertThrows(.totpInvalid) {
            try await service.setNewPassword(token: "code-1", password: self.password, totpCode: "12")
        }
        let before = try await service.currentAccount()
        XCTAssertNil(before)
        try await service.setNewPassword(token: "code-1", password: password, totpCode: "123456")
        let after = try await service.currentAccount()
        XCTAssertEqual(after?.totpEnabled, true)
        await assertThrows(.authRequired) {
            try await service.setNewPassword(token: FakeAccountService.expiredResetToken, password: self.password,
                                             totpCode: "123456")
        }
    }

    func testTotpEnrollmentAndDisable() async throws {
        let service = fake(.success, signedIn: signedInSnapshot)
        let enrollment = try await service.beginTotpEnrollment()
        XCTAssertTrue(enrollment.otpauthURI.hasPrefix("otpauth://totp/"))
        XCTAssertEqual(enrollment.secret, FakeAccountService.sampleSecret)
        try await service.confirmTotpEnrollment(code: "123456")
        var snapshot = try await service.currentAccount()
        XCTAssertEqual(snapshot?.totpEnabled, true)
        try await service.disableTotp(code: "654321")
        snapshot = try await service.currentAccount()
        XCTAssertEqual(snapshot?.totpEnabled, false)
        await assertThrows(.totpInvalid) {
            try await self.fake(.totpInvalid, signedIn: self.signedInSnapshot).confirmTotpEnrollment(code: "123456")
        }
    }

    func testChangePassword() async throws {
        try await fake(.success, signedIn: signedInSnapshot).changePassword(current: password, new: "new-password")
        await assertThrows(.weakPassword) {
            try await self.fake(.weakPassword, signedIn: self.signedInSnapshot).changePassword(current: self.password, new: "new-password")
        }
        await assertThrows(.authRequired) { try await self.fake(.success).changePassword(current: self.password, new: "new-password") }
    }

    func testSignOutWorksOffline() async throws {
        let service = fake(.offline, signedIn: signedInSnapshot)
        try await service.signOut()
        await service.setScenario(.success)
        let snapshot = try await service.currentAccount()
        XCTAssertNil(snapshot)
    }

    /// Sign-out (normal and everywhere) must not touch paired PCs: the store is never called.
    func testSignOutDoesNotTouchPairingStore() async throws {
        let store = SpyPairingStore()
        let service = fake(.success, signedIn: signedInSnapshot)
        try await service.signOut()
        let other = fake(.success, signedIn: signedInSnapshot)
        try await other.signOutEverywhere()
        XCTAssertEqual(store.calls, 0)
        XCTAssertEqual(store.pcIds, store.initialIds)
    }

    func testEventScenarios() async throws {
        let empty = try await fake(.success, signedIn: signedInSnapshot).listEvents()
        XCTAssertEqual(empty.events, [])
        XCTAssertEqual(empty.accountId, FakeAccountService.sampleAccountId)
        let one = try await fake(.eventRebound, signedIn: signedInSnapshot).listEvents().events
        XCTAssertEqual(one.map(\.shownName), [FakeAccountService.samplePcName])
        let many = try await fake(.eventsMany, signedIn: signedInSnapshot).listEvents().events
        XCTAssertEqual(many.count, 12)
        XCTAssertEqual(AccountEventsSeen.badgeText(AccountEventsSeen.newCount(many, mark: nil)), "9+")
        XCTAssertEqual(many.filter { $0.shownName == nil }.count, 1)
        let mixed = try await fake(.eventsUnknownKind, signedIn: signedInSnapshot).listEvents().events
        XCTAssertEqual(mixed.map(\.kind), [.pcRebound], "unknown kinds dropped")
        await assertThrows(.offline) { _ = try await self.fake(.offline, signedIn: self.signedInSnapshot).listEvents() }
        await assertThrows(.authRequired) { _ = try await self.fake(.success).listEvents() }
    }

    // MARK: A9 delete

    func testDeleteSuccessSignsOut() async throws {
        for scenario in [FakeAccountService.Scenario.success, .deleteSuccess] {
            let service = fake(scenario, signedIn: signedInSnapshot)
            try await service.deleteAccount(password: password, totpCode: nil)
            let steps = await service.deleteSteps
            XCTAssertEqual(steps, ["reauth", "delete"])
            let after = try await service.currentAccount()
            XCTAssertNil(after)
        }
    }

    func testDeleteErrorsKeepAccount() async throws {
        let reauth = fake(.deleteReauthRequired, signedIn: signedInSnapshot)
        await assertThrows(.reauthRequired) { try await reauth.deleteAccount(password: self.password, totpCode: nil) }
        let still = try await reauth.currentAccount()
        XCTAssertNotNil(still)
        let limited = fake(.deleteRateLimited, signedIn: signedInSnapshot)
        await assertThrows(.rateLimited(retryAfter: FakeAccountService.rateLimitRetryAfter)) {
            try await limited.deleteAccount(password: self.password, totpCode: nil)
        }
        await assertThrows(.offline) {
            try await self.fake(.offline, signedIn: self.signedInSnapshot).deleteAccount(password: self.password, totpCode: nil)
        }
        await assertThrows(.credentials) {
            try await self.fake(.credentials, signedIn: self.signedInSnapshot).deleteAccount(password: "wrong", totpCode: nil)
        }
        await assertThrows(.authRequired) { try await self.fake(.success).deleteAccount(password: self.password, totpCode: nil) }
    }

    func testDeleteInternalThenRetrySucceeds() async throws {
        let service = fake(.deleteInternal, signedIn: signedInSnapshot)
        await assertThrows(.internal) { try await service.deleteAccount(password: self.password, totpCode: nil) }
        try await service.deleteAccount(password: password, totpCode: nil)
        let steps = await service.deleteSteps
        XCTAssertEqual(steps, ["reauth", "delete", "reauth", "delete"])
        let after = try await service.currentAccount()
        XCTAssertNil(after)
    }

    func testDeleteNeedsTotp() async throws {
        let service = fake(.deleteNeedsTotp, signedIn: signedInSnapshot)
        await assertThrows(.totpRequired) { try await service.deleteAccount(password: self.password, totpCode: nil) }
        await assertThrows(.totpInvalid) { try await service.deleteAccount(password: self.password, totpCode: "000000") }
        try await service.deleteAccount(password: password, totpCode: FakeAccountService.deleteTotpCode)
        let steps = await service.deleteSteps
        XCTAssertEqual(steps, ["reauth", "reauth", "totp", "reauth", "totp", "delete"], "no delete without a valid code")
    }
}

extension FakeAccountServiceTests {
    func testPcLoginDeterministicCodes() async throws {
        let service = fake(.success, signedIn: signedInSnapshot)
        let first = try await service.describePcLogin(userCode: "2222-2222")
        XCTAssertEqual(first.rebind, false)
        try await service.approvePcLogin(userCode: "22222222")
        let rebind = try await service.describePcLogin(userCode: "33333333")
        XCTAssertEqual(rebind.rebind, true)
        try await service.approvePcLogin(userCode: "33333333")
        let limit = try await service.describePcLogin(userCode: "44444444")
        XCTAssertNil(limit.rebind)
        await assertThrows(.pcsLimit) { try await service.approvePcLogin(userCode: "44444444") }
        await assertThrows(.codeInvalid) { try await service.describePcLogin(userCode: "ABCDEFGH") }
        await assertThrows(.codeInvalid) { try await service.approvePcLogin(userCode: "ABCDEFGH") }
    }

    func testPcLoginNeedsAccount() async {
        let service = fake(.success)
        await assertThrows(.authRequired) { try await service.describePcLogin(userCode: "22222222") }
    }

    // MARK: A8 My Devices

    func testListPcsSample() async throws {
        let paired = UUID()
        let service = FakeAccountService(scenario: .success, signedIn: signedInSnapshot, delay: .zero, pairedPcId: paired)
        let list = try await service.listPcs()
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list[0].displayName, FakeAccountService.samplePcName)
        XCTAssertEqual(list[0].pcId, paired, "GAMING-PC is the locally paired PC")
        XCTAssertNotNil(list[0].lastSeenAt)
        XCTAssertEqual(list[1].displayName, "OFFICE")
        XCTAssertNil(list[1].lastSeenAt)
        XCTAssertEqual(list[2].displayName.unicodeScalars.count, 64)
        XCTAssertNotNil(AccountPcName.validate(list[2].displayName))
        let fixed = try await fake(.success, signedIn: signedInSnapshot).listPcs()
        XCTAssertEqual(fixed[0].pcId, FakeAccountService.samplePcId)
    }

    func testRenamePc() async throws {
        let service = fake(.success, signedIn: signedInSnapshot)
        let id = try await service.listPcs()[1].pcId
        let renamed = try await service.renamePc(pcId: id, displayName: " HOME ")
        XCTAssertEqual(renamed.displayName, "HOME")
        let list = try await service.listPcs()
        XCTAssertEqual(list[1].displayName, "HOME")
        await assertThrows(.pcNotFound) { try await service.renamePc(pcId: id, displayName: FakeAccountService.renameNotFoundName) }
        await assertThrows(.pcNotFound) { try await service.renamePc(pcId: UUID(), displayName: "PC") }
        await assertThrows(.badRequest) { try await service.renamePc(pcId: id, displayName: String(repeating: "a", count: 65)) }
    }

    func testUnlinkPcTwice() async throws {
        let service = fake(.success, signedIn: signedInSnapshot)
        let id = try await service.listPcs()[0].pcId
        try await service.unlinkPc(pcId: id)
        let list = try await service.listPcs()
        XCTAssertEqual(list.count, 2)
        XCTAssertFalse(list.contains { $0.pcId == id })
        await assertThrows(.pcNotFound) { try await service.unlinkPc(pcId: id) }
    }

    func testMyDevicesScenarios() async {
        let empty = fake(.noPcs, signedIn: signedInSnapshot)
        let list = try? await empty.listPcs()
        XCTAssertEqual(list, [])
        await assertThrows(.offline) { try await self.fake(.offline, signedIn: self.signedInSnapshot).listPcs() }
        await assertThrows(.rateLimited(retryAfter: 30)) {
            try await self.fake(.rateLimited, signedIn: self.signedInSnapshot).unlinkPc(pcId: FakeAccountService.samplePcId)
        }
        await assertThrows(.authRequired) { try await self.fake(.success).listPcs() }
    }
}

/// Stand-in for the app's paired-PC storage; counts every call.
private final class SpyPairingStore {
    let initialIds = [UUID(), UUID()]
    private(set) var pcIds: [UUID]
    private(set) var calls = 0

    init() { pcIds = initialIds }

    func load() -> [UUID] { calls += 1; return pcIds }
    func remove(_ id: UUID) { calls += 1; pcIds.removeAll { $0 == id } }
    func removeAll() { calls += 1; pcIds.removeAll() }
}
