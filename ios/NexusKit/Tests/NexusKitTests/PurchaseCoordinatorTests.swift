import XCTest
@testable import NexusKit

/// E7-4 purchase rules with a mock StoreKit and a mock appstore-verify (no App Store, no network).
final class PurchaseCoordinatorTests: XCTestCase {
    private let userId = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
    private let pro = AppStoreEntitlement(plan: .pro, state: "active", expires: nil)

    /// Ordered record of what happened (verify, finish), shared by the mocks.
    actor Log {
        private(set) var events: [String] = []
        func add(_ event: String) { events.append(event) }
    }

    final class MockStore: StoreService, @unchecked Sendable {
        let log: Log
        var purchaseResult: StorePurchaseResult = .userCancelled
        var purchaseError: Error?
        var entitlements: [StoreTransactionResult] = []
        var unfinishedList: [StoreTransactionResult] = []
        var syncError: Error?
        private(set) var purchasedToken: UUID?
        private(set) var purchaseCalls = 0

        init(log: Log) { self.log = log }

        func loadProducts() async throws -> [StoreProduct] { [] }
        func purchase(_ product: ProProduct, appAccountToken: UUID) async throws -> StorePurchaseResult {
            purchaseCalls += 1
            purchasedToken = appAccountToken
            if let purchaseError { throw purchaseError }
            return purchaseResult
        }
        func sync() async throws {
            await log.add("sync")
            if let syncError { throw syncError }
        }
        func currentEntitlements() async -> [StoreTransactionResult] { entitlements }
        func unfinished() async -> [StoreTransactionResult] { unfinishedList }
        func updates() -> AsyncStream<StoreTransactionResult> { AsyncStream { $0.finish() } }

        func transaction(_ id: UInt64, product: ProProduct? = .monthly, revoked: Bool = false) -> StoreTransaction {
            let log = log
            return StoreTransaction(id: id, productID: product?.productID ?? "other.product", appAccountToken: nil,
                                    isRevoked: revoked) { await log.add("finish:\(id)") }
        }
    }

    actor MockVerifier: AppStoreVerifying {
        let log: Log
        var userId: UUID?
        var results: [UInt64: Result<AppStoreEntitlement, AccountError>] = [:]

        init(log: Log, userId: UUID?) {
            self.log = log
            self.userId = userId
        }

        func set(_ id: UInt64, _ result: Result<AppStoreEntitlement, AccountError>) { results[id] = result }
        func accountUserId() async -> UUID? { userId }
        func verifyAppStoreTransaction(id: UInt64) async throws -> AppStoreEntitlement {
            await log.add("verify:\(id)")
            guard let result = results[id] else { throw AccountError.internal }
            return try result.get()
        }
    }

    private func make(signedIn: Bool = true) -> (MockStore, MockVerifier, Log, PurchaseCoordinator) {
        let log = Log()
        let store = MockStore(log: log)
        let verifier = MockVerifier(log: log, userId: signedIn ? userId : nil)
        return (store, verifier, log, PurchaseCoordinator(store: store, verifier: verifier))
    }

    // MARK: purchase

    func testSuccessVerifiesThenFinishesAndUsesAccountToken() async {
        let (store, verifier, log, coordinator) = make()
        store.purchaseResult = .success(.verified(store.transaction(7)))
        await verifier.set(7, .success(pro))
        let outcome = await coordinator.purchase(.yearly)
        XCTAssertEqual(outcome, .entitlement(pro))
        XCTAssertEqual(store.purchasedToken, userId)
        let events = await log.events
        XCTAssertEqual(events, ["verify:7", "finish:7"])
    }

    func testServerFailureDoesNotFinish() async {
        let (store, verifier, log, coordinator) = make()
        store.purchaseResult = .success(.verified(store.transaction(8)))
        await verifier.set(8, .failure(.offline))
        let outcome = await coordinator.purchase(.monthly)
        XCTAssertEqual(outcome, .failed(.offline))
        let events = await log.events
        XCTAssertEqual(events, ["verify:8"])
    }

    func testUnavailableAndRateLimitedDoNotFinish() async {
        let (store, verifier, log, coordinator) = make()
        store.purchaseResult = .success(.verified(store.transaction(9)))
        await verifier.set(9, .failure(.appStoreUnavailable))
        let first = await coordinator.purchase(.monthly)
        XCTAssertEqual(first, .failed(.storeUnavailable))
        await verifier.set(9, .failure(.rateLimited(retryAfter: 12)))
        let second = await coordinator.purchase(.monthly)
        XCTAssertEqual(second, .failed(.rateLimited(retryAfter: 12)))
        let events = await log.events
        XCTAssertFalse(events.contains("finish:9"))
    }

    func testPendingGivesNothing() async {
        let (store, _, log, coordinator) = make()
        store.purchaseResult = .pending
        let outcome = await coordinator.purchase(.monthly)
        XCTAssertEqual(outcome, .pending)
        let events = await log.events
        XCTAssertEqual(events, [])
    }

    func testCancelIsSilent() async {
        let (store, _, log, coordinator) = make()
        store.purchaseResult = .userCancelled
        let outcome = await coordinator.purchase(.monthly)
        XCTAssertEqual(outcome, .cancelled)
        let events = await log.events
        XCTAssertEqual(events, [])
    }

    func testUnverifiedIsFinishedAndNeverSent() async {
        let (store, _, log, coordinator) = make()
        store.purchaseResult = .success(.unverified(store.transaction(10)))
        let outcome = await coordinator.purchase(.monthly)
        XCTAssertEqual(outcome, .failed(.unverified))
        let events = await log.events
        XCTAssertEqual(events, ["finish:10"])
    }

    func testMismatchIsReportedAndFinished() async {
        let (store, verifier, log, coordinator) = make()
        store.purchaseResult = .success(.verified(store.transaction(11)))
        await verifier.set(11, .failure(.appStoreAccountMismatch))
        let outcome = await coordinator.purchase(.monthly)
        XCTAssertEqual(outcome, .failed(.accountMismatch))
        let events = await log.events
        XCTAssertEqual(events, ["verify:11", "finish:11"])
    }

    func testBadRequestIsNotFinished() async {
        let (store, verifier, log, coordinator) = make()
        store.purchaseResult = .success(.verified(store.transaction(13)))
        await verifier.set(13, .failure(.badRequest))
        let outcome = await coordinator.purchase(.monthly)
        XCTAssertEqual(outcome, .failed(.server))
        let events = await log.events
        XCTAssertEqual(events, ["verify:13"])
    }

    func testSignedOutCannotPurchase() async {
        let (store, _, log, coordinator) = make(signedIn: false)
        store.purchaseResult = .success(.verified(store.transaction(12)))
        let outcome = await coordinator.purchase(.monthly)
        XCTAssertEqual(outcome, .failed(.signInRequired))
        XCTAssertEqual(store.purchaseCalls, 0)
        let events = await log.events
        XCTAssertEqual(events, [])
    }

    func testStoreKitErrors() async {
        let (store, _, _, coordinator) = make()
        store.purchaseError = StoreServiceError.productUnavailable
        let missing = await coordinator.purchase(.monthly)
        XCTAssertEqual(missing, .failed(.productUnavailable))
        store.purchaseError = StoreServiceError.failed
        let failed = await coordinator.purchase(.monthly)
        XCTAssertEqual(failed, .failed(.storeUnavailable))
    }

    // MARK: updates / unfinished

    func testUpdateOfOtherProductIsIgnored() async {
        let (store, _, log, coordinator) = make()
        let outcome = await coordinator.handle(.verified(store.transaction(20, product: nil)))
        XCTAssertNil(outcome)
        let events = await log.events
        XCTAssertEqual(events, [])
    }

    func testUnfinishedAreSentThenFinished() async {
        let (store, verifier, log, coordinator) = make()
        store.unfinishedList = [.verified(store.transaction(21)), .verified(store.transaction(22))]
        await verifier.set(21, .failure(.offline))
        await verifier.set(22, .success(pro))
        let last = await coordinator.processUnfinished()
        XCTAssertEqual(last, pro)
        let events = await log.events
        XCTAssertEqual(events, ["verify:21", "verify:22", "finish:22"])
    }

    // MARK: restore

    func testRestoreSyncsThenSendsEntitlements() async {
        let (store, verifier, log, coordinator) = make()
        store.entitlements = [.verified(store.transaction(30, product: .yearly))]
        await verifier.set(30, .success(pro))
        let outcome = await coordinator.restore()
        XCTAssertEqual(outcome, .entitlement(pro))
        let events = await log.events
        XCTAssertEqual(events, ["sync", "verify:30", "finish:30"])
    }

    func testRestoreMismatch() async {
        let (store, verifier, _, coordinator) = make()
        store.entitlements = [.verified(store.transaction(31))]
        await verifier.set(31, .failure(.appStoreAccountMismatch))
        let outcome = await coordinator.restore()
        XCTAssertEqual(outcome, .failed(.accountMismatch))
    }

    func testRestorePrefersProOverFailure() async {
        let (store, verifier, log, coordinator) = make()
        store.entitlements = [.verified(store.transaction(40)), .verified(store.transaction(41, product: .yearly))]
        await verifier.set(40, .failure(.offline))
        await verifier.set(41, .success(pro))
        let outcome = await coordinator.restore()
        XCTAssertEqual(outcome, .entitlement(pro))
        let events = await log.events
        XCTAssertFalse(events.contains("finish:40"), "a failed verify is not finished")
        XCTAssertTrue(events.contains("finish:41"))
    }

    func testRestoreNothing() async {
        let (_, _, _, coordinator) = make()
        let outcome = await coordinator.restore()
        XCTAssertEqual(outcome, .nothingToRestore)
    }

    func testRestoreSyncFailure() async {
        let (store, _, _, coordinator) = make()
        store.syncError = StoreServiceError.failed
        let outcome = await coordinator.restore()
        XCTAssertEqual(outcome, .failed(.storeUnavailable))
    }

    func testRestoreSignedOut() async {
        let (_, _, log, coordinator) = make(signedIn: false)
        let outcome = await coordinator.restore()
        XCTAssertEqual(outcome, .failed(.signInRequired))
        let events = await log.events
        XCTAssertEqual(events, [])
    }

    func testLocalHintIgnoresRevokedAndUnverified() async {
        let (store, _, _, coordinator) = make()
        store.entitlements = [.verified(store.transaction(40, revoked: true)), .unverified(store.transaction(41))]
        let none = await coordinator.hasLocalProEntitlement()
        XCTAssertFalse(none)
        store.entitlements.append(.verified(store.transaction(42)))
        let some = await coordinator.hasLocalProEntitlement()
        XCTAssertTrue(some)
    }

    // MARK: products and server answer

    func testProductMap() {
        XCTAssertEqual(ProProduct.monthly.productID, "io.github.narek814.nexuspc.pro.monthly")
        XCTAssertEqual(ProProduct.yearly.productID, "io.github.narek814.nexuspc.pro.yearly")
        XCTAssertEqual(ProProduct.monthly.serverProduct, "pro_monthly")
        XCTAssertEqual(ProProduct.yearly.serverProduct, "pro_yearly")
        XCTAssertEqual(ProProduct(productID: "io.github.narek814.nexuspc.pro.yearly"), .yearly)
        XCTAssertNil(ProProduct(productID: "io.github.narek814.nexuspc.pro.weekly"))
    }

    func testEntitlementParse() {
        let full = AppStoreEntitlement.parse(Data(#"{"plan":"pro","state":"active","expires":"2027-01-01T00:00:00Z"}"#.utf8))
        XCTAssertEqual(full?.plan, .pro)
        XCTAssertEqual(full?.expires, Date(timeIntervalSince1970: 1_798_761_600))
        let free = AppStoreEntitlement.parse(Data(#"{"plan":"free","state":"revoked","expires":null}"#.utf8))
        XCTAssertEqual(free, AppStoreEntitlement(plan: .free, state: "revoked", expires: nil))
        XCTAssertNil(AppStoreEntitlement.parse(Data(#"{"plan":"pro"}"#.utf8)))
        XCTAssertNil(AppStoreEntitlement.parse(Data(#"{"plan":"pro","state":"active","expires":"soon"}"#.utf8)))
    }

    func testVerifyErrorCodes() {
        XCTAssertEqual(GoTrueAccountService.functionError(status: 403, body: Data(#"{"error":"appstore.account_mismatch"}"#.utf8),
                                                          retryAfterHeader: nil), .appStoreAccountMismatch)
        XCTAssertEqual(GoTrueAccountService.functionError(status: 503, body: Data(#"{"error":"appstore.unavailable"}"#.utf8),
                                                          retryAfterHeader: nil), .appStoreUnavailable)
        XCTAssertEqual(PurchaseCoordinator.failure(for: AccountError.authRequired), .signInRequired)
        XCTAssertEqual(PurchaseCoordinator.failure(for: AccountError.badRequest), .server)
    }
}
