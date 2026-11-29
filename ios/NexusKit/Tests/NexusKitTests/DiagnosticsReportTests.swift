import XCTest
@testable import NexusKit

/// E6-SCREENS-3, item 5: the exported log holds only white-listed fields.
final class DiagnosticsReportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    private func report(entries: [DiagnosticsEntry], plan: String? = "free", state: String? = "none",
                        connection: String = "online") -> String {
        DiagnosticsReport.text(generatedAt: now, appVersion: "1.0 (42)", osVersion: "iOS 17.5.1",
                               connectionState: connection, plan: plan, entitlementState: state,
                               capabilities: ["files.list", "system.hello", "entitlements.v1"],
                               screenJpegMode: true, entries: entries)
    }

    func testMessageIsNeverExportedButDetailsAre() {
        // The PC's message would carry a path and an IP; the entry type has no place for it at all.
        let message = #"C:\Users\x\file.txt 192.168.1.5"#
        let record = (message: message,
                      entry: DiagnosticsEntry(date: now, section: "files", code: "plan.limit",
                                              details: ServerErrorDetails(feature: "files", state: "expired", limit: 1_048_576, retryAfter: 30)))
        let text = report(entries: [record.entry])
        XCTAssertFalse(text.contains(record.message))
        XCTAssertFalse(text.contains("192.168.1.5"))
        XCTAssertFalse(text.contains(#"C:\Users"#))
        XCTAssertFalse(text.contains("file.txt"))
        XCTAssertTrue(text.contains("section=files"))
        XCTAssertTrue(text.contains("code=plan.limit"))
        XCTAssertTrue(text.contains("feature=files"))
        XCTAssertTrue(text.contains("state=expired"))
        XCTAssertTrue(text.contains("limit=1048576"))
        XCTAssertTrue(text.contains("retryAfter=30"))
    }

    func testFreeTextInCodeFieldsIsStripped() {
        let entry = DiagnosticsEntry(date: now, section: "files", code: "x C:\\Users\\x 10.0.0.1:47800",
                                     details: ServerErrorDetails(feature: "a b/c"))
        let text = report(entries: [entry])
        XCTAssertFalse(text.contains(":47800"))
        XCTAssertFalse(text.contains("\\"))
        XCTAssertFalse(text.contains("a b/c"))
    }

    func testNoPcIdentityOrKeys() {
        // The API takes no PC name, pcId, address, port, deviceId or fingerprint: check the output too.
        let hello = AgentHello(result: ["pcId": "pc-123e4567", "pcName": "GAMING-RIG", "capabilities": ["entitlements.v1"]])
        let text = report(entries: [DiagnosticsEntry(date: now, section: nil, code: "auth.failed", details: nil)])
        XCTAssertFalse(text.contains(hello.pcName))
        XCTAssertFalse(text.contains(hello.pcId))
        XCTAssertFalse(text.contains("47800"))
        XCTAssertFalse(text.lowercased().contains("fingerprint"))
        XCTAssertFalse(text.lowercased().contains("deviceid"))
        XCTAssertTrue(text.contains("section=- code=auth.failed"))
    }

    // E6-STRINGS-FIX, S3-2 (a): an unknown capability is counted, never printed by name.
    func testUnknownCapabilityIsCountedNotNamed() {
        let text = DiagnosticsReport.text(generatedAt: now, appVersion: "1", osVersion: "iOS", connectionState: "online",
                                          plan: nil, entitlementState: nil, capabilities: ["files.list", "evil.10.0.0.1"],
                                          screenJpegMode: false, entries: [])
        XCTAssertTrue(text.contains("capabilities: files.list, other=1"), text)
        XCTAssertFalse(text.contains("evil"))
        XCTAssertFalse(text.contains("10.0.0.1"))
    }

    // S3-2 (b): a huge list is cut to 200 before it is looked at.
    func testCapabilitiesAreCappedAt200() {
        let many = Set((0..<1000).map { "x\($0)" })
        let line = DiagnosticsReport.capabilityList(many)
        XCTAssertTrue(line.hasPrefix("other="), line)
        let count = Int(line.dropFirst("other=".count))
        XCTAssertNotNil(count)
        XCTAssertLessThanOrEqual(count ?? .max, 200)
        let text = DiagnosticsReport.text(generatedAt: now, appVersion: "1", osVersion: "iOS", connectionState: "online",
                                          plan: nil, entitlementState: nil, capabilities: many,
                                          screenJpegMode: false, entries: [])
        XCTAssertTrue(text.contains("errors: 0"))
    }

    // S3-2 (c): feature and state only from the ErrorPresentation white list.
    func testUnknownFeatureAndStateBecomeOther() {
        let entry = DiagnosticsEntry(date: now, section: "files", code: "plan.required",
                                     details: ServerErrorDetails(feature: #"C:\x"#, state: "zzz"))
        let text = report(entries: [entry])
        XCTAssertTrue(text.contains("feature=other"))
        XCTAssertTrue(text.contains("state=other"))
        XCTAssertFalse(text.contains("zzz"))
        XCTAssertFalse(text.contains(#"C:\x"#))
    }

    // E6-STRINGS-FIX-2: real feature ids (PlanPolicy) are printed by name.
    func testRealFeatureIdsArePrintedByName() {
        let ids = ["automations", "files", "files.unlimited", "monitoring.extended", "profiles", "rgb.sync", "screen.video"]
        for id in ids {
            let entry = DiagnosticsEntry(date: now, section: "files", code: "plan.required",
                                         details: ServerErrorDetails(feature: id))
            let text = report(entries: [entry])
            XCTAssertTrue(text.contains("feature=\(id)"), text)
        }
    }

    // E6-STRINGS-FIX-2: every entitlementState from docs/API.md is printed by name.
    func testRealEntitlementStatesArePrintedByName() {
        for state in ["none", "active", "grace", "expired", "revoked"] {
            let entry = DiagnosticsEntry(date: now, section: "files", code: "plan.required",
                                         details: ServerErrorDetails(state: state))
            let text = report(entries: [entry])
            XCTAssertTrue(text.contains("state=\(state)"), text)
        }
    }

    func testEmptyLogIsValidText() {
        let text = report(entries: [], plan: nil, state: nil, connection: "notPaired")
        XCTAssertTrue(text.hasPrefix("Nexus PC diagnostics\n"))
        XCTAssertTrue(text.contains("app: 1.0 (42)"))
        XCTAssertTrue(text.contains("os: iOS 17.5.1"))
        XCTAssertTrue(text.contains("connection: notPaired"))
        XCTAssertTrue(text.contains("errors: 0"))
        XCTAssertTrue(text.contains("screen: jpeg"))
        XCTAssertFalse(text.contains("plan:"))
        XCTAssertFalse(text.contains("entitlementState:"))
    }

    func testTimesAreIso8601UtcAndNewestFirst() {
        let older = DiagnosticsEntry(date: now, section: "files", code: "files.failed", details: nil)
        let newer = DiagnosticsEntry(date: now.addingTimeInterval(60), section: "rgb", code: "rgb.unavailable", details: nil)
        let text = report(entries: [older, newer])
        let parser = ISO8601DateFormatter()
        let lines = text.split(separator: "\n").map(String.init)
        let errorLines = lines.filter { $0.contains(" code=") }
        XCTAssertEqual(errorLines.count, 2)
        XCTAssertTrue(errorLines[0].contains("code=rgb.unavailable"))
        for line in errorLines {
            let stamp = String(line.split(separator: " ")[0])
            XCTAssertTrue(stamp.hasSuffix("Z"), stamp)
            XCTAssertNotNil(parser.date(from: stamp), stamp)
        }
        XCTAssertEqual(parser.date(from: String(errorLines[1].split(separator: " ")[0])), now)
        XCTAssertTrue(text.contains("generated: \(DiagnosticsReport.timestamp(now))"))
        XCTAssertTrue(text.contains("plan: free"))
        XCTAssertTrue(text.contains("capabilities: entitlements.v1, files.list, system.hello"))
    }

    // E5-3: the 200 names looked at are the same every time (sorted before the cut), whatever the Set order.
    func testCappedCapabilityListIsDeterministic() {
        let known = DiagnosticsReport.knownCapabilities.sorted()
        let noise = (0..<1000).map { "zz\($0)" }
        let first = DiagnosticsReport.capabilityList(Set(known + noise))
        for _ in 0..<5 {
            XCTAssertEqual(DiagnosticsReport.capabilityList(Set(noise + known)), first)
        }
        // Known names sort before "zz…", so all of them are within the first 200.
        XCTAssertTrue(first.contains("system.hello"), first)
    }
}
