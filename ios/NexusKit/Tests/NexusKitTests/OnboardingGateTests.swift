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
