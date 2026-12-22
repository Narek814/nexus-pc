import XCTest
@testable import NexusKit

final class AccountPlanResolverTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var future: Date { now.addingTimeInterval(86400) }
    private var past: Date { now.addingTimeInterval(-86400) }

    private func plan(_ rows: [SubscriptionRow]) -> AccountPlan {
        AccountPlanResolver.plan(for: rows, now: now)
    }

    func testEmptyIsFree() {
        XCTAssertEqual(plan([]), .free)
    }

    func testActiveOrCanceledWithFutureEndIsPro() {
        XCTAssertEqual(plan([SubscriptionRow(status: "active", currentPeriodEnd: future)]), .pro)
        XCTAssertEqual(plan([SubscriptionRow(status: "canceled", currentPeriodEnd: future)]), .pro)
    }

    func testGraceIsProOnlyWithFutureEnd() {
        XCTAssertEqual(plan([SubscriptionRow(status: "grace", currentPeriodEnd: future)]), .pro)
        XCTAssertEqual(plan([SubscriptionRow(status: "grace", currentPeriodEnd: past)]), .free)
        XCTAssertEqual(plan([SubscriptionRow(status: "grace", currentPeriodEnd: nil)]), .free)
    }

    func testBillingRetryIsFree() {
        XCTAssertEqual(plan([SubscriptionRow(status: "billing_retry", currentPeriodEnd: future)]), .free)
    }

    func testPeriodEndEqualToNowIsFree() {
        XCTAssertEqual(plan([SubscriptionRow(status: "active", currentPeriodEnd: now)]), .free)
    }

    func testNullPeriodEndIsFree() {
        XCTAssertEqual(plan([SubscriptionRow(status: "active", currentPeriodEnd: nil)]), .free)
    }

    func testExpiredRefundedRevokedAreFree() {
        for status in ["expired", "refunded", "revoked", "unknown"] {
            XCTAssertEqual(plan([SubscriptionRow(status: status, currentPeriodEnd: future)]), .free, status)
        }
        XCTAssertEqual(plan([SubscriptionRow(status: "active", currentPeriodEnd: past)]), .free)
    }

    func testMixedRows() {
        XCTAssertEqual(plan([SubscriptionRow(status: "revoked", currentPeriodEnd: future),
                             SubscriptionRow(status: "expired", currentPeriodEnd: past),
                             SubscriptionRow(status: "canceled", currentPeriodEnd: future)]), .pro)
        XCTAssertEqual(plan([SubscriptionRow(status: "refunded", currentPeriodEnd: future),
                             SubscriptionRow(status: "active", currentPeriodEnd: past),
                             SubscriptionRow(status: "active", currentPeriodEnd: nil)]), .free)
    }

    func testDecodesPostgrestRows() throws {
        let json = #"""
        [{"id":"5d0c","status":"active","current_period_end":"2030-01-01T00:00:00.123456+00:00","updated_at":"2026-11-01 10:00:00+00"},
         {"id":"5d0d","status":"expired","current_period_end":null,"updated_at":"2026-11-01T10:00:00Z"}]
        """#
        let rows = try JSONDecoder().decode([SubscriptionRow].self, from: Data(json.utf8))
        XCTAssertEqual(rows.count, 2)
        let end = try XCTUnwrap(rows[0].currentPeriodEnd)
        XCTAssertEqual(end.timeIntervalSince1970, 1_893_456_000.123456, accuracy: 0.001)
        XCTAssertEqual(rows[0].updatedAt?.timeIntervalSince1970, 1_793_527_200)
        XCTAssertNil(rows[1].currentPeriodEnd)
        XCTAssertEqual(rows[1].updatedAt?.timeIntervalSince1970, 1_793_527_200)
        XCTAssertEqual(AccountPlanResolver.plan(for: rows, now: now), .pro)
    }
}
