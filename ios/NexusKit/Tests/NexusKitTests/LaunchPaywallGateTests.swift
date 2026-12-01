import XCTest
@testable import NexusKit

final class LaunchPaywallGateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day = LaunchPaywallGate.minInterval

    private func show(isPro: Bool = false, onboardingDone: Bool = true, deepLink: Bool = false,
                      lastShown: Date? = nil) -> Bool {
        LaunchPaywallGate.shouldShow(isPro: isPro, onboardingDone: onboardingDone, openedByDeepLink: deepLink,
                                     lastShown: lastShown, now: now)
    }

    func testNeverShownShows() { XCTAssertTrue(show()) }
    func testProHides() { XCTAssertFalse(show(isPro: true)) }
    func testOnboardingHides() { XCTAssertFalse(show(onboardingDone: false)) }
    func testDeepLinkHides() { XCTAssertFalse(show(deepLink: true)) }

    func testOncePer24Hours() {
        XCTAssertFalse(show(lastShown: now.addingTimeInterval(-60)))
        XCTAssertFalse(show(lastShown: now.addingTimeInterval(-day + 1)))
        XCTAssertTrue(show(lastShown: now.addingTimeInterval(-day)))
        XCTAssertTrue(show(lastShown: now.addingTimeInterval(-day * 3)))
    }

    func testOnlyPairAndAuthLinksDismiss() {
        func dismisses(_ s: String) -> Bool { LaunchPaywallGate.linkDismissesPaywall(URL(string: s)!) }
        XCTAssertTrue(dismisses("nexuspc://pair?h=1"))
        XCTAssertTrue(dismisses("nexuspc://auth?code=x"))
        XCTAssertFalse(dismisses("nexuspc://action/lock"))
        XCTAssertFalse(dismisses("nexuspc://other"))
        XCTAssertFalse(dismisses("https://pair"))
        XCTAssertFalse(dismisses("nexuspc:pair"))
    }

    func testClockMovedBack() {
        XCTAssertFalse(show(lastShown: now.addingTimeInterval(60)))
        XCTAssertTrue(show(lastShown: now.addingTimeInterval(day * 2)), "stored time far in the future is ignored")
    }
}
