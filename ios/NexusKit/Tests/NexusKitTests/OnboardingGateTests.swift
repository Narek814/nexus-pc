import XCTest
@testable import NexusKit

final class OnboardingGateTests: XCTestCase {
    private let all: [AccountPresence] = [.signedIn, .signedOut, .unknownOffline, .unknownError, .loading]

    func testNeedsOnboardingMatrix() {
        for isLive in [false, true] {
            for hasPC in [false, true] {
                for presence in all {
                    let expected = isLive && !hasPC && presence != .signedIn
                    XCTAssertEqual(
                        OnboardingGate.needsOnboarding(isLive: isLive, hasPairedPC: hasPC, account: presence),
                        expected, "isLive=\(isLive) hasPC=\(hasPC) presence=\(presence)")
                }
            }
        }
    }

    func testNoBarrierWhenNotLive() {
        for presence in all {
            XCTAssertFalse(OnboardingGate.needsOnboarding(isLive: false, hasPairedPC: false, account: presence))
            XCTAssertFalse(OnboardingGate.needsOnboarding(isLive: false, hasPairedPC: true, account: presence))
        }
    }

    func testPairedPCNeverBlocks() {
        for presence in all {
            XCTAssertFalse(OnboardingGate.needsOnboarding(isLive: true, hasPairedPC: true, account: presence))
        }
    }

    func testLiveWithoutPC() {
        XCTAssertFalse(OnboardingGate.needsOnboarding(isLive: true, hasPairedPC: false, account: .signedIn))
        for presence: AccountPresence in [.signedOut, .unknownOffline, .unknownError, .loading] {
            XCTAssertTrue(OnboardingGate.needsOnboarding(isLive: true, hasPairedPC: false, account: presence))
        }
    }

    func testShouldRestartMatrix() {
        for isLive in [false, true] {
            for hasPC in [false, true] {
                for previous in all {
                    for current in all {
                        let expected = isLive && !hasPC && previous == .signedIn && current == .signedOut
                        XCTAssertEqual(
                            OnboardingGate.shouldRestart(isLive: isLive, hasPairedPC: hasPC, previous: previous, current: current),
                            expected, "isLive=\(isLive) hasPC=\(hasPC) \(previous)→\(current)")
                    }
                }
            }
        }
    }

    func testShouldRestartCases() {
        XCTAssertTrue(OnboardingGate.shouldRestart(isLive: true, hasPairedPC: false, previous: .signedIn, current: .signedOut))
        // Session expiry (refresh refused / 401) looks the same: .signedIn → .signedOut without a PC → restart.
        XCTAssertTrue(OnboardingGate.shouldRestart(isLive: true, hasPairedPC: false, previous: .signedIn, current: .signedOut),
                      "session expiry")
        XCTAssertFalse(OnboardingGate.shouldRestart(isLive: true, hasPairedPC: true, previous: .signedIn, current: .signedOut))
        XCTAssertFalse(OnboardingGate.shouldRestart(isLive: false, hasPairedPC: false, previous: .signedIn, current: .signedOut))
        for current: AccountPresence in [.unknownOffline, .unknownError, .loading, .signedIn] {
            XCTAssertFalse(OnboardingGate.shouldRestart(isLive: true, hasPairedPC: false, previous: .signedIn, current: current))
        }
        for previous: AccountPresence in [.signedOut, .unknownOffline, .unknownError, .loading] {
            XCTAssertFalse(OnboardingGate.shouldRestart(isLive: true, hasPairedPC: false, previous: previous, current: .signedOut))
        }
    }

    func testNext() {
        XCTAssertEqual(OnboardingGate.next(after: .intro, hasPairedPC: false), .account)
        XCTAssertEqual(OnboardingGate.next(after: .intro, hasPairedPC: true), .account)
        XCTAssertNil(OnboardingGate.next(after: .account, hasPairedPC: true))
        XCTAssertEqual(OnboardingGate.next(after: .account, hasPairedPC: false), .install)
        XCTAssertEqual(OnboardingGate.next(after: .install, hasPairedPC: false), .pair)
        XCTAssertNil(OnboardingGate.next(after: .pair, hasPairedPC: false))
        XCTAssertNil(OnboardingGate.next(after: .pair, hasPairedPC: true))
    }
}
