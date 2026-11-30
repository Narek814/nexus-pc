import XCTest
@testable import NexusKit

/// `my_pcs` parsing and PC name rules (A8, PCL-2). Placeholder names and ids only.
final class AccountPcsTests: XCTestCase {
    private let idA = "6f1c2a4e-0000-4000-8000-00000000000a"
    private let idB = "6f1c2a4e-0000-4000-8000-00000000000b"

    private func data(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }

    // MARK: Parsing

    func testParseFullRows() throws {
        let list = try AccountPc.parseList(data([
            ["pc_id": idA, "display_name": "GAMING-PC", "platform": "windows",
             "added_at": "2026-11-03T10:02:03.123456+00:00", "last_seen_at": "2026-11-30T10:02:03Z", "user_id": "x"],
            ["pc_id": idB, "display_name": "OFFICE", "platform": "windows",
             "added_at": "2026-11-04T10:02:03Z", "last_seen_at": NSNull()],
        ]))
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[0].pcId, UUID(uuidString: idA))
        XCTAssertEqual(list[0].displayName, "GAMING-PC")
        XCTAssertEqual(list[0].platform, "windows")
        XCTAssertEqual(list[0].addedAt.timeIntervalSince1970, 1_793_700_123.123, accuracy: 0.001)
        XCTAssertEqual(list[0].lastSeenAt, Date(timeIntervalSince1970: 1_796_032_923))
        XCTAssertNil(list[1].lastSeenAt, "null → nil")
        XCTAssertEqual(list[1].id, list[1].pcId)
    }

    func testParseDatesWithAndWithoutFraction() throws {
        for (raw, expected) in [("2026-11-30T10:02:03Z", 1_796_032_923.0),
                                ("2026-11-30T10:02:03+00:00", 1_796_032_923.0),
                                ("2026-11-30T10:02:03.5Z", 1_796_032_923.5),
                                ("2026-11-30T10:02:03.500000+00:00", 1_796_032_923.5)] {
            let list = try AccountPc.parseList(data([["pc_id": idA, "display_name": "PC", "platform": "windows",
                                                      "added_at": raw]]))
            XCTAssertEqual(list.first?.addedAt.timeIntervalSince1970 ?? 0, expected, accuracy: 0.001, raw)
            XCTAssertNil(list.first?.lastSeenAt, "missing last_seen_at → nil")
        }
    }

    func testBrokenRowsAreSkipped() throws {
        let good: [String: Any] = ["pc_id": idA, "display_name": "PC", "platform": "windows", "added_at": "2026-11-30T10:02:03Z"]
        var badId = good; badId["pc_id"] = "not-a-uuid"
        var badDate = good; badDate["added_at"] = "yesterday"
        var badSeen = good; badSeen["last_seen_at"] = "soon"
        var noName = good; noName["display_name"] = nil
        let list = try AccountPc.parseList(data([badId, good, badDate, badSeen, noName, "row", 5]))
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.pcId, UUID(uuidString: idA))
    }

    func testNotAnArrayIsBadRequest() {
        for body in [Data(#"{"pc_id":"x"}"#.utf8), Data("not json".utf8), Data()] {
            XCTAssertThrowsError(try AccountPc.parseList(body)) { error in
                XCTAssertEqual(error as? AccountError, .badRequest)
            }
        }
        XCTAssertEqual(try AccountPc.parseList(Data("[]".utf8)), [])
    }

    // MARK: Rename validation

    func testValidateLength() {
        XCTAssertNil(AccountPcName.validate(""))
        XCTAssertNil(AccountPcName.validate("   "))
        XCTAssertEqual(AccountPcName.validate("A"), "A")
        let max = String(repeating: "a", count: 64)
        XCTAssertEqual(AccountPcName.validate(max), max)
        XCTAssertNil(AccountPcName.validate(max + "a"))
    }

    func testValidateCountsScalars() {
        let cyrillic = String(repeating: "Ж", count: 64)
        XCTAssertEqual(AccountPcName.validate(cyrillic), cyrillic)
        XCTAssertNil(AccountPcName.validate(cyrillic + "Ж"))
        // 👍🏽 is one Character but two scalars: 32 of them are 64 scalars.
        let thumbs = String(repeating: "\u{1F44D}\u{1F3FD}", count: 32)
        XCTAssertEqual(thumbs.count, 32)
        XCTAssertEqual(AccountPcName.validate(thumbs), thumbs)
        XCTAssertNil(AccountPcName.validate(thumbs + "a"))
        // ZWJ sequences contain U+200D (Cf): refused regardless of length.
        XCTAssertNil(AccountPcName.validate("\u{1F468}\u{200D}\u{1F4BB}"))
    }

    func testValidateTrims() {
        XCTAssertEqual(AccountPcName.validate("  GAMING-PC  "), "GAMING-PC")
        let max = String(repeating: "b", count: 64)
        XCTAssertEqual(AccountPcName.validate("  \(max)  "), max, "spaces at the ends do not count")
    }

    func testValidateRefusesControlAndFormat() {
        for scalar in ["\u{202E}", "\u{200B}", "\u{0007}", "\u{2028}", "\u{2029}", "\u{FEFF}", "\n"] {
            for name in ["PC\(scalar)NAME", "PC\(scalar)", "\(scalar)PC"] {
                XCTAssertNil(AccountPcName.validate(name), "accepted \(name.debugDescription)")
            }
        }
        XCTAssertNil(AccountPcName.validate("PC\u{200B}"), "accepted \("PC\u{200B}".debugDescription)")
        XCTAssertNil(AccountPcName.validate("\u{200B}PC"), "accepted \("\u{200B}PC".debugDescription)")
    }

    // MARK: Display

    func testSanitizedForDisplay() {
        XCTAssertEqual(AccountPcName.sanitizedForDisplay("GAMING-PC"), "GAMING-PC")
        XCTAssertEqual(AccountPcName.sanitizedForDisplay("evil\u{202E}cod.exe"), "evilcod.exe")
        XCTAssertEqual(AccountPcName.sanitizedForDisplay("a\u{200B}b\u{0007}c\u{2028}d\u{2029}e\nf"), "abcdef")
        XCTAssertEqual(AccountPcName.sanitizedForDisplay("Компьютер"), "Компьютер")
        XCTAssertEqual(AccountPcName.sanitizedForDisplay(""), "—")
        XCTAssertEqual(AccountPcName.sanitizedForDisplay("\u{200B}\u{202E}"), "—")
        XCTAssertEqual(AccountPcName.sanitizedForDisplay("  "), "—")
    }

    func testShownNamesAreSanitized() {
        let pc = AccountPc(pcId: UUID(), displayName: "PC\u{202E}X", platform: "windows", addedAt: Date(), lastSeenAt: nil)
        XCTAssertEqual(pc.shownName, "PCX")
        let request = PcLoginRequest(displayName: "\u{200B}", requestedAt: Date(), rebind: nil)
        XCTAssertEqual(request.shownName, "—")
    }
}
