import XCTest
@testable import NexusKit

/// A7 PC sign-in code: normalization, field filter, two-step flow and describe answer parsing.
final class PcLoginCodeTests: XCTestCase {
    private let request = PcLoginRequest(displayName: "PC", requestedAt: Date(timeIntervalSince1970: 0), rebind: false)

    // MARK: normalize / filter

    func testNormalizeAcceptsSeparatorsAndCase() {
        XCTAssertEqual(PcLoginCode.normalize(" abcd-efgh "), "ABCDEFGH")
        XCTAssertEqual(PcLoginCode.normalize("ABCD EFGH"), "ABCDEFGH")
        XCTAssertEqual(PcLoginCode.normalize("abcd\u{2010}efgh"), "ABCDEFGH")
        XCTAssertEqual(PcLoginCode.normalize("ABCD\u{00A0}EFGH"), "ABCDEFGH")
        XCTAssertEqual(PcLoginCode.normalize("ABCD\u{2015}EFGH"), "ABCDEFGH")
        XCTAssertEqual(PcLoginCode.normalize("ABCD\u{2212}EFGH"), "ABCDEFGH")
        XCTAssertEqual(PcLoginCode.normalize("23456789"), "23456789")
    }

    func testNormalizeRejects() {
        XCTAssertNil(PcLoginCode.normalize("ABCD0EFG"))
        XCTAssertNil(PcLoginCode.normalize("ABCDEFG"))
        XCTAssertNil(PcLoginCode.normalize("ABCDEFGHJ"))
        XCTAssertNil(PcLoginCode.normalize("ABCDEFGO"))
        XCTAssertNil(PcLoginCode.normalize("ABCDEFG1"))
        XCTAssertNil(PcLoginCode.normalize("ABCDEFGI"))
        XCTAssertNil(PcLoginCode.normalize("ABCDEFGL"))
        XCTAssertNil(PcLoginCode.normalize(""))
        XCTAssertNil(PcLoginCode.normalize("ABCD_EFGH"))
    }

    func testFilterForField() {
        XCTAssertEqual(PcLoginCode.filter("abcd-efgh"), "ABCDEFGH")
        XCTAssertEqual(PcLoginCode.filter("ABCD EFGH"), "ABCDEFGH")
        XCTAssertEqual(PcLoginCode.filter("ab0o1il"), "AB")
        XCTAssertEqual(PcLoginCode.filter("ABCDEFGHJKMN"), "ABCDEFGH")
        XCTAssertEqual(PcLoginCode.display("ABCDEFGH"), "ABCD-EFGH")
        XCTAssertEqual(PcLoginCode.display("ABC"), "ABC")
        XCTAssertEqual(PcLoginCode.alphabet.count, 31)
    }

    // MARK: Flow

    func testApproveNeedsDescribeOfSameCode() {
        var flow = PcLoginFlow()
        flow.setCode("abcd-efgh")
        XCTAssertNil(flow.codeForApprove, "step 2 is unreachable without step 1")
        XCTAssertEqual(flow.codeForDescribe, "ABCDEFGH")
        flow.continueToConfirm()
        XCTAssertEqual(flow.step, .enterCode)
        flow.described(request, for: "ABCDEFGH")
        XCTAssertEqual(flow.step, .check(request))
        XCTAssertNil(flow.codeForApprove, "still on step 1")
        flow.continueToConfirm()
        XCTAssertEqual(flow.step, .confirm(request))
        XCTAssertEqual(flow.codeForApprove, "ABCDEFGH")
        flow.approved(for: "ABCDEFGH")
        XCTAssertEqual(flow.step, .done(displayName: "PC"))
        XCTAssertNil(flow.codeForApprove)
    }

    func testDescribeOfOtherCodeIsIgnored() {
        var flow = PcLoginFlow()
        flow.setCode("ABCDEFGH")
        flow.described(request, for: "HGFEDCBA")
        XCTAssertEqual(flow.step, .enterCode)
        XCTAssertNil(flow.codeForApprove)
    }

    func testIncompleteCodeCannotBeDescribed() {
        var flow = PcLoginFlow()
        flow.setCode("ABCDEFG")
        XCTAssertNil(flow.codeForDescribe)
    }

    func testCodeInvalidClearsAndReturnsToStart() {
        var flow = PcLoginFlow()
        flow.setCode("ABCDEFGH")
        flow.described(request, for: "ABCDEFGH")
        flow.continueToConfirm()
        flow.failed(.codeInvalid)
        XCTAssertEqual(flow.step, .enterCode)
        XCTAssertEqual(flow.code, "")
        XCTAssertNil(flow.codeForApprove)
    }

    func testPcsLimitKeepsStepTwoAndCode() {
        var flow = PcLoginFlow()
        flow.setCode("ABCDEFGH")
        flow.described(request, for: "ABCDEFGH")
        flow.continueToConfirm()
        flow.failed(.pcsLimit)
        XCTAssertEqual(flow.step, .confirm(request))
        XCTAssertEqual(flow.code, "ABCDEFGH")
        XCTAssertEqual(flow.codeForApprove, "ABCDEFGH", "the same code can be approved again")
    }

    func testOtherErrorsKeepStep() {
        for error in [AccountError.offline, .rateLimited(retryAfter: 5), .internal, .badRequest] {
            var flow = PcLoginFlow()
            flow.setCode("ABCDEFGH")
            flow.described(request, for: "ABCDEFGH")
            flow.continueToConfirm()
            flow.failed(error)
            XCTAssertEqual(flow.codeForApprove, "ABCDEFGH", "\(error)")
        }
    }

    func testAuthRequiredReturnsToStepZero() {
        var flow = PcLoginFlow()
        flow.setCode("ABCDEFGH")
        flow.described(request, for: "ABCDEFGH")
        flow.continueToConfirm()
        flow.failed(.authRequired)
        XCTAssertEqual(flow.step, .enterCode)
        XCTAssertNil(flow.codeForApprove, "describe is needed again")
    }

    func testNotMineClearsCode() {
        var flow = PcLoginFlow()
        flow.setCode("ABCDEFGH")
        flow.described(request, for: "ABCDEFGH")
        flow.notMine()
        XCTAssertEqual(flow.step, .notMine)
        XCTAssertEqual(flow.code, "")
        XCTAssertNil(flow.codeForApprove)
    }

    // MARK: Rebind rule

    func testRebindWarningRule() {
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(PcLoginRequest(displayName: "PC", requestedAt: date, rebind: true).showsRebindWarning)
        XCTAssertTrue(PcLoginRequest(displayName: "PC", requestedAt: date, rebind: nil).showsRebindWarning)
        XCTAssertFalse(PcLoginRequest(displayName: "PC", requestedAt: date, rebind: false).showsRebindWarning)
    }

    func testParseDates() throws {
        XCTAssertEqual(PcLoginRequest.parseDate("2026-11-30T10:02:03Z"), Date(timeIntervalSince1970: 1_796_032_923))
        XCTAssertNotNil(PcLoginRequest.parseDate("2026-11-30T10:02:03.123456Z"))
        XCTAssertNotNil(PcLoginRequest.parseDate("2026-11-30T14:02:03+04:00"))
        XCTAssertNil(PcLoginRequest.parseDate("yesterday"))
    }

    // MARK: Error clearing (moved from PcLoginModel)

    func testErrorIsKeptUntilCodeChanges() {
        var flow = PcLoginFlow()
        flow.setCode("ABCDEFGH")
        flow.failed(.offline)
        XCTAssertEqual(flow.error, .offline)
        flow.setCode("ABCD-EFGH")
        XCTAssertEqual(flow.error, .offline, "same code after filtering: error stays")
        flow.setCode("ABCDEFGJ")
        XCTAssertNil(flow.error)
    }

    func testErrorClearedByRestartAndRetry() {
        var flow = PcLoginFlow()
        flow.setCode("ABCDEFGH")
        flow.failed(.internal)
        flow.restart()
        XCTAssertNil(flow.error)
        flow.setCode("ABCDEFGH")
        flow.failed(.rateLimited(retryAfter: 5))
        XCTAssertEqual(flow.error, .rateLimited(retryAfter: 5))
        flow.retry()
        XCTAssertNil(flow.error)
        XCTAssertEqual(flow.code, "ABCDEFGH", "retry keeps the code")
    }

    func testCodeInvalidKeepsItsErrorAfterReset() {
        var flow = PcLoginFlow()
        flow.setCode("ABCDEFGH")
        flow.failed(.codeInvalid)
        XCTAssertEqual(flow.code, "")
        XCTAssertEqual(flow.error, .codeInvalid, "the field is cleared but the message is shown")
    }
}
