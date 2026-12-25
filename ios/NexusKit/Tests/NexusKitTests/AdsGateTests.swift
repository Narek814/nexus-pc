import XCTest
@testable import NexusKit

final class AdsGateTests: XCTestCase {
    func testIDs() {
        XCTAssertTrue(AdsGate.idsConfigured(appID: "ca-app-pub-1~2", interstitialID: "ca-app-pub-1/3"))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "", interstitialID: "ca-app-pub-1/3"))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "ca-app-pub-1~2", interstitialID: nil))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "ca-app-pub-1~2", interstitialID: ""))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "  ", interstitialID: "x"))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "$(NEXUS_ADMOB_APP_ID)", interstitialID: "x"))
        XCTAssertFalse(AdsGate.idsConfigured(appID: "ca-app-pub-1~2", interstitialID: "$(NEXUS_ADMOB_INTERSTITIAL_ID)"))
    }

    func testStartOnlyForFreeWithIDs() {
        XCTAssertTrue(AdsGate.shouldStartSDK(plan: .free, idsConfigured: true))
        XCTAssertFalse(AdsGate.shouldStartSDK(plan: .pro, idsConfigured: true))
        XCTAssertFalse(AdsGate.shouldStartSDK(plan: .unknown, idsConfigured: true))
        XCTAssertFalse(AdsGate.shouldStartSDK(plan: .free, idsConfigured: false))
    }

    func testMayPresentInterstitialOnlyForFreeWithReadySDK() {
        XCTAssertTrue(AdsGate.mayPresentInterstitial(plan: .free, idsConfigured: true, sdkReady: true))
        XCTAssertFalse(AdsGate.mayPresentInterstitial(plan: .pro, idsConfigured: true, sdkReady: true))
        XCTAssertFalse(AdsGate.mayPresentInterstitial(plan: .unknown, idsConfigured: true, sdkReady: true))
        XCTAssertFalse(AdsGate.mayPresentInterstitial(plan: .free, idsConfigured: true, sdkReady: false))
        XCTAssertFalse(AdsGate.mayPresentInterstitial(plan: .free, idsConfigured: false, sdkReady: true))
    }

    func testPrivacyOptions() {
        XCTAssertTrue(AdsGate.showsPrivacyOptions(plan: .free, idsConfigured: true, privacyOptionsRequired: true))
        XCTAssertTrue(AdsGate.showsPrivacyOptions(plan: .unknown, idsConfigured: true, privacyOptionsRequired: true))
        XCTAssertFalse(AdsGate.showsPrivacyOptions(plan: .pro, idsConfigured: true, privacyOptionsRequired: true))
        XCTAssertFalse(AdsGate.showsPrivacyOptions(plan: .free, idsConfigured: true, privacyOptionsRequired: false))
        XCTAssertFalse(AdsGate.showsPrivacyOptions(plan: .free, idsConfigured: false, privacyOptionsRequired: true))
    }

    func testPlan() {
        // Pro only from the account (server plan).
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: true, serverPro: true, isLoading: false), .pro)
        // Account loading.
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: true, serverPro: false, isLoading: true), .unknown)
        // Free.
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: true, serverPro: false, isLoading: false), .free)
        XCTAssertEqual(AdsGate.plan(isLive: true, hasAccount: false, serverPro: false, isLoading: false), .free)
        XCTAssertEqual(AdsGate.plan(isLive: false, hasAccount: true, serverPro: true, isLoading: true), .free)
        XCTAssertEqual(AdsGate.plan(isLive: false, hasAccount: false, serverPro: false, isLoading: false), .free)
    }

    func testExistingSubscriptionHint() {
        XCTAssertTrue(ProSignInHint.showsExistingSubscription(isSignedIn: false, hasLocalPro: true))
        XCTAssertFalse(ProSignInHint.showsExistingSubscription(isSignedIn: false, hasLocalPro: false))
        XCTAssertFalse(ProSignInHint.showsExistingSubscription(isSignedIn: true, hasLocalPro: true))
        XCTAssertFalse(ProSignInHint.showsExistingSubscription(isSignedIn: true, hasLocalPro: false))
    }
}
