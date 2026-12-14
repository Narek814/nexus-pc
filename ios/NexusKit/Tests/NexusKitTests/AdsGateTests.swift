import XCTest
@testable import NexusKit

final class AdsGateTests: XCTestCase {
    func testIDs() {
        XCTAssertTrue(AdsGate.idsConfigured(appID: "ca-app-pub-1~2", bannerID: "ca-app-pub-1/3"))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "", bannerID: "ca-app-pub-1/3"))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "ca-app-pub-1~2", bannerID: nil))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "  ", bannerID: "x"))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "$(NEXUS_ADMOB_APP_ID)", bannerID: "x"))
    }

    func testStartOnlyForFreeWithIDs() {
        XCTAssertTrue(AdsGate.shouldStartSDK(plan: .free, idsConfigured: true))
        XCTAssertFalse(AdsGate.shouldStartSDK(plan: .pro, idsConfigured: true))
        XCTAssertFalse(AdsGate.shouldStartSDK(plan: .unknown, idsConfigured: true))
        XCTAssertFalse(AdsGate.shouldStartSDK(plan: .free, idsConfigured: false))
    }

    func testSlot() {
        XCTAssertEqual(AdsGate.slot(plan: .pro, idsConfigured: true, sdkReady: true, loadFailed: false), .hidden)
        XCTAssertEqual(AdsGate.slot(plan: .unknown, idsConfigured: true, sdkReady: true, loadFailed: false), .empty)
        XCTAssertEqual(AdsGate.slot(plan: .free, idsConfigured: true, sdkReady: true, loadFailed: false), .banner)
        XCTAssertEqual(AdsGate.slot(plan: .free, idsConfigured: true, sdkReady: false, loadFailed: false), .empty)
        XCTAssertEqual(AdsGate.slot(plan: .free, idsConfigured: false, sdkReady: true, loadFailed: false), .empty)
        XCTAssertEqual(AdsGate.slot(plan: .free, idsConfigured: true, sdkReady: true, loadFailed: true), .empty)
    }

    func testPrivacyOptions() {
        XCTAssertTrue(AdsGate.showsPrivacyOptions(plan: .free, idsConfigured: true, privacyOptionsRequired: true))
        XCTAssertTrue(AdsGate.showsPrivacyOptions(plan: .unknown, idsConfigured: true, privacyOptionsRequired: true))
        XCTAssertFalse(AdsGate.showsPrivacyOptions(plan: .pro, idsConfigured: true, privacyOptionsRequired: true))
        XCTAssertFalse(AdsGate.showsPrivacyOptions(plan: .free, idsConfigured: true, privacyOptionsRequired: false))
        XCTAssertFalse(AdsGate.showsPrivacyOptions(plan: .free, idsConfigured: false, privacyOptionsRequired: true))
    }

    func testPlan() {
        // Server Pro.
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: true, serverPro: true, isLoading: false, localPro: false), .pro)
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: true, serverPro: true, isLoading: false, localPro: nil), .pro)
        // Local StoreKit Pro without an account / account feature off.
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: false, serverPro: false, isLoading: false, localPro: true), .pro)
        XCTAssertEqual(AdsGate.plan(isLive: false, hasAccount: false, serverPro: false, isLoading: false, localPro: true), .pro)
        // Local check not finished.
        XCTAssertEqual(AdsGate.plan(isLive: false, hasAccount: false, serverPro: false, isLoading: false, localPro: nil), .unknown)
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: false, serverPro: false, isLoading: false, localPro: nil), .unknown)
        // Account loading.
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: true, serverPro: false, isLoading: true, localPro: false), .unknown)
        // Free.
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: false, serverPro: false, isLoading: false, localPro: false), .free)
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: true, serverPro: false, isLoading: false, localPro: false), .free)
        XCTAssertEqual(AdsGate.plan(isLive: false, hasAccount: true, serverPro: true, isLoading: true, localPro: false), .free)
    }

    func testLocalPro() {
        func tx(_ id: String, revoked: Bool = false) -> StoreTransaction {
            StoreTransaction(id: 1, productID: id, appAccountToken: nil, isRevoked: revoked, finish: {})
        }
        XCTAssertTrue(AdsGate.hasLocalPro([.verified(tx(ProProduct.monthly.productID))]))
        XCTAssertTrue(AdsGate.hasLocalPro([.verified(tx("com.example.other")), .verified(tx(ProProduct.yearly.productID))]))
        XCTAssertFalse(AdsGate.hasLocalPro([.unverified(tx(ProProduct.monthly.productID))]))
        XCTAssertFalse(AdsGate.hasLocalPro([.verified(tx(ProProduct.yearly.productID, revoked: true))]))
        XCTAssertFalse(AdsGate.hasLocalPro([.verified(tx("com.example.other"))]))
        XCTAssertFalse(AdsGate.hasLocalPro([]))
    }
}
