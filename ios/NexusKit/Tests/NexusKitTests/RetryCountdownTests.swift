import XCTest
@testable import NexusKit

final class RetryCountdownTests: XCTestCase {
    func testStartValues() {
        XCTAssertEqual(RetryCountdown(retryAfter: nil).remaining, 30)
        XCTAssertEqual(RetryCountdown(retryAfter: 0).remaining, 1)
        XCTAssertEqual(RetryCountdown(retryAfter: -5).remaining, 1)
        XCTAssertEqual(RetryCountdown(retryAfter: 42).remaining, 42)
        XCTAssertEqual(RetryCountdown(retryAfter: 3600).remaining, 3600)
        XCTAssertEqual(RetryCountdown(retryAfter: 5000).remaining, 3600)
    }

    func testTicksDownToZero() {
        var countdown = RetryCountdown(retryAfter: 3)
        XCTAssertTrue(countdown.isRunning)
        XCTAssertTrue(countdown.tick())
        XCTAssertEqual(countdown.remaining, 2)
        XCTAssertTrue(countdown.tick())
        XCTAssertTrue(countdown.tick())
        XCTAssertEqual(countdown.remaining, 0)
        XCTAssertFalse(countdown.isRunning)
        XCTAssertFalse(countdown.tick(), "at 0 nothing changes")
        XCTAssertEqual(countdown.remaining, 0)
    }

    /// Launch paywall (IOS-LAUNCH-PAYWALL): closable only after 5 one-second ticks.
    func testLaunchPaywallClosableOnlyAfterFiveSeconds() {
        var countdown = RetryCountdown(retryAfter: 5)
        for second in 1...4 {
            countdown.tick()
            XCTAssertTrue(countdown.isRunning, "still locked after \(second) s")
        }
        countdown.tick()
        XCTAssertFalse(countdown.isRunning, "closable after 5 s")
    }
}
