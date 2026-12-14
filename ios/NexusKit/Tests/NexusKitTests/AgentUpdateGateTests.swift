import XCTest
@testable import NexusKit

final class AgentUpdateGateTests: XCTestCase {
    func testMissingVersionIsOutdated() {
        XCTAssertTrue(AgentUpdateGate.isOutdated(agentVersion: nil))
    }

    func testOlderVersionsAreOutdated() {
        XCTAssertTrue(AgentUpdateGate.isOutdated(agentVersion: "0.3.3"))
        XCTAssertTrue(AgentUpdateGate.isOutdated(agentVersion: "0.2.150"))
    }

    func testCurrentAndNewerAreNotOutdated() {
        for version in ["0.4.0", "0.4.1", "1.0.0", "0.10.0"] {
            XCTAssertFalse(AgentUpdateGate.isOutdated(agentVersion: version), version)
        }
    }

    func testGarbageIsNotOutdated() {
        for version in ["", "abc", "0.3", "0.3.3-beta", "0..1", "1.2.3.4", "-1.0.0", "٣.٠.٠"] {
            XCTAssertFalse(AgentUpdateGate.isOutdated(agentVersion: version), version)
        }
    }

    func testDismissalKeyDependsOnPcAndVersion() {
        XCTAssertNotEqual(AgentUpdateGate.dismissalKey(pcId: "a", agentVersion: "0.3.3"),
                          AgentUpdateGate.dismissalKey(pcId: "a", agentVersion: "0.3.4"))
        XCTAssertNotEqual(AgentUpdateGate.dismissalKey(pcId: "a", agentVersion: nil),
                          AgentUpdateGate.dismissalKey(pcId: "b", agentVersion: nil))
    }
}
