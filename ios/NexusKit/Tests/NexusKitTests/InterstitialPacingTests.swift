import XCTest
@testable import NexusKit

final class InterstitialPacingTests: XCTestCase {
    private let launch = Date(timeIntervalSince1970: 1_000_000)

    /// Pacing with `count` actions already recorded.
    private func pacing(actions count: Int) -> InterstitialPacing {
        var pacing = InterstitialPacing(launchedAt: launch)
        for _ in 0..<count { pacing.recordAction() }
        return pacing
    }

    func testDefaults() {
        let pacing = InterstitialPacing(launchedAt: launch)
        XCTAssertEqual(pacing.actionsPerAd, 5)
        XCTAssertEqual(pacing.minInterval, 180)
        XCTAssertEqual(pacing.launchGrace, 60)
        XCTAssertEqual(pacing.actionCount, 0)
        XCTAssertNil(pacing.lastShownAt)
    }

    func testFifthActionShows() {
        let now = launch.addingTimeInterval(120)
        XCTAssertEqual(pacing(actions: 4).decision(now: now, blocked: false), .notEnoughActions)
        XCTAssertEqual(pacing(actions: 5).decision(now: now, blocked: false), .show)
    }

    func testNoAdInLaunchGrace() {
        let ready = pacing(actions: 5)
        XCTAssertEqual(ready.decision(now: launch.addingTimeInterval(59), blocked: false), .launchGrace)
        XCTAssertEqual(ready.decision(now: launch.addingTimeInterval(60), blocked: false), .show)
    }

    func testIntervalBelowThreeMinutesDoesNotShow() {
        var pacing = pacing(actions: 5)
        let shownAt = launch.addingTimeInterval(100)
        pacing.didShow(at: shownAt)
        for _ in 0..<5 { pacing.recordAction() }
        XCTAssertEqual(pacing.decision(now: shownAt.addingTimeInterval(179), blocked: false), .tooSoon)
        XCTAssertEqual(pacing.actionCount, 5, "a refused decision keeps the counter")
        XCTAssertEqual(pacing.decision(now: shownAt.addingTimeInterval(180), blocked: false), .show)
    }

    func testBlockedContextDefersWithoutReset() {
        var pacing = pacing(actions: 5)
        let now = launch.addingTimeInterval(120)
        XCTAssertEqual(pacing.decision(now: now, blocked: true), .blocked)
        XCTAssertEqual(pacing.actionCount, 5)
        // Next suitable action: the ad comes then.
        pacing.recordAction()
        XCTAssertEqual(pacing.actionCount, 6)
        XCTAssertEqual(pacing.decision(now: now.addingTimeInterval(5), blocked: false), .show)
    }

    func testCounterRestartsAfterShow() {
        var pacing = pacing(actions: 7)
        let shownAt = launch.addingTimeInterval(200)
        pacing.didShow(at: shownAt)
        XCTAssertEqual(pacing.actionCount, 0)
        XCTAssertEqual(pacing.lastShownAt, shownAt)
        let later = shownAt.addingTimeInterval(600)
        for _ in 0..<4 { pacing.recordAction() }
        XCTAssertEqual(pacing.decision(now: later, blocked: false), .notEnoughActions)
        pacing.recordAction()
        XCTAssertEqual(pacing.decision(now: later, blocked: false), .show)
    }

    func testRetryDelayIsBounded() {
        XCTAssertNil(InterstitialPacing.retryDelay(afterFailures: 0))
        XCTAssertEqual(InterstitialPacing.retryDelay(afterFailures: 1), 30)
        XCTAssertEqual(InterstitialPacing.retryDelay(afterFailures: 2), 60)
        XCTAssertEqual(InterstitialPacing.retryDelay(afterFailures: 3), 120)
        XCTAssertEqual(InterstitialPacing.retryDelay(afterFailures: 4), 240)
        XCTAssertNil(InterstitialPacing.retryDelay(afterFailures: 5), "no endless automatic retries")
    }
}
