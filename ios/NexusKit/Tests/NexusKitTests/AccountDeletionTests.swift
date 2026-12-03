import XCTest
@testable import NexusKit

/// E7-5: delete-account answer parsing and the A9 Apple outcome rules (what `AccountModel` shows for each branch).
final class AccountDeletionTests: XCTestCase {
    private func parse(_ object: Any) -> DeleteAccountResult {
        DeleteAccountResult.parse(try! JSONSerialization.data(withJSONObject: object))
    }

    func testParse() {
        XCTAssertEqual(parse([String: Any]()), .plain)
        XCTAssertEqual(parse(["apple_revoke": "ok"]), .plain)
        XCTAssertEqual(parse(["apple_revoke": "failed"]), DeleteAccountResult(appleRevokeFailed: true))
        XCTAssertEqual(parse(["subscription_active": true]), DeleteAccountResult(subscriptionActive: true))
        XCTAssertEqual(parse(["subscription_active": 1]), .plain, "only a JSON boolean counts")
        XCTAssertEqual(parse(["apple_revoke": "failed", "subscription_active": true]),
                       DeleteAccountResult(appleRevokeFailed: true, subscriptionActive: true))
        XCTAssertEqual(DeleteAccountResult.parse(Data()), .plain)
        XCTAssertEqual(DeleteAccountResult.parse(Data("[]".utf8)), .plain)
    }

    func testOutcomeEveryBranch() {
        let result = DeleteAccountResult(appleRevokeFailed: true, subscriptionActive: true)
        XCTAssertEqual(AppleDeleteOutcome.from(.success(result)), .deleted(result))
        XCTAssertEqual(AppleDeleteOutcome.from(.success(.plain)), .deleted(.plain))
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.reauthRequired)), .signInAgain(.notFresh))
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.appleCodeRequired)), .signInAgain(.codeRejected))
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.appleCodeInvalid)), .signInAgain(.codeRejected))
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.appleFailed)), .signInAgain(.codeRejected))
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.appleAccountMismatch)), .signInAgain(.otherAppleId))
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.appleCancelled)), .cancelled)
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.offline)), .offline)
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.rateLimited(retryAfter: 9))), .rateLimited(retryAfter: 9))
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.authRequired)), .signedOut)
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.internal)), .failed)
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.badRequest)), .failed)
    }

    func testErrorCodesMap() {
        func code(_ value: String) -> AccountError {
            GoTrueAccountService.functionError(status: 400, body: Data("{\"error\":\"\(value)\"}".utf8),
                                               retryAfterHeader: nil)
        }
        XCTAssertEqual(code("apple.code_required"), .appleCodeRequired)
        XCTAssertEqual(code("apple.code_invalid"), .appleCodeInvalid)
        XCTAssertEqual(code("reauth.required"), .reauthRequired)
    }

    // MARK: FakeAccountService (the service mock behind Debug and previews)

    private let apple = AccountSnapshot(email: FakeAccountService.sampleEmail, signInMethod: .apple, plan: .free,
                                        totpEnabled: false, fetchedAt: Date())

    private func run(_ scenario: FakeAccountService.Scenario,
                     totp: String? = nil) async -> (AppleDeleteOutcome, Bool) {
        let fake = FakeAccountService(scenario: scenario, signedIn: apple, delay: .zero)
        let outcome: AppleDeleteOutcome
        do {
            let value = try await fake.deleteAppleAccount(identityToken: Data("t".utf8), nonce: "n",
                                                          authorizationCode: "c", totpCode: totp)
            outcome = .from(.success(value))
        } catch {
            outcome = .from(.failure(error as? AccountError ?? .internal))
        }
        let stillSignedIn = (try? await fake.currentAccount()) != nil
        return (outcome, stillSignedIn)
    }

    func testFakeBranches() async {
        let cases: [(FakeAccountService.Scenario, AppleDeleteOutcome, Bool)] = [
            (.deleteSuccess, .deleted(.plain), false),
            (.deleteAppleRevokeFailed, .deleted(DeleteAccountResult(appleRevokeFailed: true)), false),
            (.deleteSubscriptionActive, .deleted(DeleteAccountResult(subscriptionActive: true)), false),
            (.deleteReauthRequired, .signInAgain(.notFresh), true),
            (.deleteAppleCodeRequired, .signInAgain(.codeRejected), true),
            (.deleteAppleCodeInvalid, .signInAgain(.codeRejected), true),
            (.appleCancelled, .cancelled, true),
            (.deleteRateLimited, .rateLimited(retryAfter: FakeAccountService.rateLimitRetryAfter), true),
            (.deleteInternal, .failed, true),
        ]
        for (scenario, expected, signedIn) in cases {
            let (outcome, still) = await run(scenario)
            XCTAssertEqual(outcome, expected, "\(scenario)")
            XCTAssertEqual(still, signedIn, "\(scenario)")
        }
    }

    func testTotpBranch() async {
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.totpRequired)), .needsTotp)
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.totpInvalid)), .totpInvalid)
        var (outcome, still) = await run(.deleteNeedsTotp)
        XCTAssertEqual(outcome, .needsTotp)
        XCTAssertTrue(still)
        (outcome, still) = await run(.deleteNeedsTotp, totp: "000000")
        XCTAssertEqual(outcome, .totpInvalid)
        XCTAssertTrue(still)
        (outcome, still) = await run(.deleteNeedsTotp, totp: FakeAccountService.deleteTotpCode)
        XCTAssertEqual(outcome, .deleted(.plain))
        XCTAssertFalse(still)
    }

    /// G-2: Google errors use the same outcomes as Apple.
    func testGoogleErrorsMapToOutcomes() {
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.googleFailed)), .signInAgain(.codeRejected))
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.googleAccountMismatch)), .signInAgain(.otherAppleId))
        XCTAssertEqual(AppleDeleteOutcome.from(.failure(.googleCancelled)), .cancelled)
    }
}
