import XCTest
@testable import NexusKit

final class AccountCodeFormatTests: XCTestCase {
    func testPcCodeFullIsGroupedFourFourWithDash() {
        XCTAssertEqual(AccountCodeFormat.grouped("ABCDEFGH", groupSize: 4, separator: "-"), "ABCD-EFGH")
    }

    func testPcCodePartialInput() {
        let expected = ["A", "AB", "ABC", "ABCD", "ABCD-E", "ABCD-EF", "ABCD-EFG"]
        let full = Array("ABCDEFG")
        for length in 1...7 {
            XCTAssertEqual(AccountCodeFormat.grouped(String(full.prefix(length)), groupSize: 4, separator: "-"),
                           expected[length - 1], "length \(length)")
        }
    }

    func testTotpIsGroupedThreeThreeWithSpace() {
        XCTAssertEqual(AccountCodeFormat.grouped("123456", groupSize: 3), "123 456")
        XCTAssertEqual(AccountCodeFormat.grouped("1234", groupSize: 3, separator: " "), "123 4")
    }

    func testEmptyStringStaysEmpty() {
        XCTAssertEqual(AccountCodeFormat.grouped("", groupSize: 3), "")
        XCTAssertEqual(AccountCodeFormat.grouped("", groupSize: 4, separator: "-"), "")
    }

    func testNonPositiveGroupSizeReturnsInput() {
        XCTAssertEqual(AccountCodeFormat.grouped("ABCDEFGH", groupSize: 0, separator: "-"), "ABCDEFGH")
    }
}
