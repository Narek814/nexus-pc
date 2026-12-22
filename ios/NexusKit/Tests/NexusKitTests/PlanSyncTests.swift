import XCTest
@testable import NexusKit

final class PlanSyncTests: XCTestCase {
    private let pc = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let otherPc = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(seconds) }

    private func hello(_ plan: String?, capabilities: [String] = ["entitlements.v1", "account.refresh"]) -> AgentHello {
        var result: [String: Any] = ["capabilities": capabilities]
        if let plan { result["plan"] = plan }
        return AgentHello(result: result)
    }

    /// A Free PC and a Pro account: the usual state right after a purchase.
    private func started(_ sync: inout PlanSync) throws -> Int {
        let run = sync.begin(pcId: pc, accountPlan: .pro, hello: hello("free"), now: now)
        return try XCTUnwrap(run)
    }

    /// Asks a copy, so the state under test does not change.
    private func canBegin(_ sync: PlanSync, pcId: UUID? = nil, plan: AccountPlan? = .pro, hello: AgentHello?,
                          now: Date) -> Bool {
        var copy = sync
        return copy.begin(pcId: pcId ?? pc, accountPlan: plan, hello: hello, now: now) != nil
    }

    // MARK: - Start

    func testStartsOnlyWhenPlansDiffer() {
        let sync = PlanSync()
        XCTAssertTrue(canBegin(sync, plan: .pro, hello: hello("free"), now: now))
        XCTAssertTrue(canBegin(sync, plan: .free, hello: hello("pro"), now: now))
        XCTAssertFalse(canBegin(sync, plan: .pro, hello: hello("pro"), now: now))
        XCTAssertFalse(canBegin(sync, plan: .free, hello: hello("free"), now: now))
    }

    func testDoesNotStartWithoutKnownPlansOrCommand() {
        let sync = PlanSync()
        XCTAssertFalse(canBegin(sync, plan: nil, hello: hello("free"), now: now))
        XCTAssertFalse(canBegin(sync, hello: nil, now: now))
        XCTAssertFalse(canBegin(sync, hello: hello("free", capabilities: ["entitlements.v1"]), now: now))
        XCTAssertFalse(canBegin(sync, hello: hello(nil), now: now))
        XCTAssertFalse(canBegin(sync, hello: hello("team"), now: now))
    }

    func testSecondStartWhileRunningIsRefused() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        XCTAssertTrue(sync.isCurrent(run))
        XCTAssertFalse(canBegin(sync, hello: hello("free"), now: now))
        XCTAssertEqual(sync.received(.rateLimited(retryAfter: 5), run: run, accountPlan: .pro, now: now), .wait(seconds: 5))
        XCTAssertFalse(canBegin(sync, hello: hello("free"), now: now), "also while waiting")
    }

    // MARK: - Answers

    func testEqualPlansReloadAndDoNotAskAgain() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        XCTAssertEqual(sync.received(.plan("pro"), run: run, accountPlan: .pro, now: now), .reload)
        // The reload brings a new hello: the second check must not reach the network.
        XCTAssertFalse(canBegin(sync, hello: hello("pro"), now: now))
        // No pause is left either.
        XCTAssertTrue(canBegin(sync, hello: hello("free"), now: now))
    }

    func testMismatchPausesThePairForTenMinutes() throws {
        let answers: [PlanSync.Answer] = [.plan("free"), .plan(nil), .plan("team"), .refused]
        for answer in answers {
            var sync = PlanSync()
            let run = try started(&sync)
            XCTAssertEqual(sync.received(answer, run: run, accountPlan: .pro, now: now), .stop)
            XCTAssertFalse(canBegin(sync, hello: hello("free"), now: at(599)))
            XCTAssertTrue(canBegin(sync, hello: hello("free"), now: at(600)))
            XCTAssertTrue(canBegin(sync, pcId: otherPc, hello: hello("free"), now: at(1)))
            XCTAssertTrue(canBegin(sync, plan: .free, hello: hello("pro"), now: at(1)))
            XCTAssertTrue(canBegin(sync, hello: hello("free"), now: at(-1)), "clock moved back")
        }
    }

    func testConfirmationClearsThePause() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        XCTAssertEqual(sync.received(.plan("free"), run: run, accountPlan: .pro, now: now), .stop)
        sync.confirm()
        XCTAssertTrue(canBegin(sync, hello: hello("free"), now: at(1)))
    }

    func testConfirmationWhileRunningGivesExactlyOneMorePass() throws {
        let answers: [PlanSync.Answer] = [.plan("free"), .connectionFailed, .rateLimited(retryAfter: 3600)]
        for answer in answers {
            var sync = PlanSync()
            let first = try started(&sync)
            sync.confirm()
            XCTAssertEqual(sync.received(answer, run: first, accountPlan: .pro, now: now), .reload)
            let second = try started(&sync)
            XCTAssertEqual(sync.received(answer, run: second, accountPlan: .pro, now: now), .stop)
            XCTAssertFalse(canBegin(sync, hello: hello("free"), now: at(1)))
        }
    }

    func testAccountPlanChangedWhileRunningIsCheckedAgain() throws {
        var sync = PlanSync()
        let begun = sync.begin(pcId: pc, accountPlan: .free, hello: hello("pro"), now: now)
        let run = try XCTUnwrap(begun)
        XCTAssertEqual(sync.received(.plan("free"), run: run, accountPlan: .pro, now: now), .reload)
        XCTAssertTrue(canBegin(sync, hello: hello("free"), now: now))
    }

    func testSignedOutWhileRunning() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        XCTAssertEqual(sync.received(.plan("pro"), run: run, accountPlan: nil, now: now), .reload)
        XCTAssertFalse(canBegin(sync, plan: nil, hello: hello("pro"), now: now))
    }

    // MARK: - rate.limited

    func testRateLimitedRetriesTwiceAtMost() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        XCTAssertEqual(sync.received(.rateLimited(retryAfter: 1), run: run, accountPlan: .pro, now: now), .wait(seconds: 1))
        XCTAssertTrue(sync.resume(run: run, accountPlan: .pro, hello: hello("free"), isOnline: true))
        XCTAssertEqual(sync.received(.rateLimited(retryAfter: 59), run: run, accountPlan: .pro, now: at(1)), .wait(seconds: 59))
        XCTAssertTrue(sync.resume(run: run, accountPlan: .pro, hello: hello("free"), isOnline: true))
        XCTAssertEqual(sync.received(.rateLimited(retryAfter: 5), run: run, accountPlan: .pro, now: at(60)), .stop)
        XCTAssertFalse(canBegin(sync, hello: hello("free"), now: at(64)))
        XCTAssertTrue(canBegin(sync, hello: hello("free"), now: at(65)))
    }

    func testRateLimitedLongerThanTheBudgetPausesWithoutWaiting() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        XCTAssertEqual(sync.received(.rateLimited(retryAfter: 3600), run: run, accountPlan: .pro, now: now), .stop)
        XCTAssertFalse(canBegin(sync, hello: hello("free"), now: at(3599)))
        XCTAssertTrue(canBegin(sync, hello: hello("free"), now: at(3600)))
    }

    func testRateLimitedBudgetIsSharedByTheRetries() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        // No value → 60 s; a second 60 s would exceed 90 s in total.
        XCTAssertEqual(sync.received(.rateLimited(retryAfter: nil), run: run, accountPlan: .pro, now: now), .wait(seconds: 60))
        XCTAssertTrue(sync.resume(run: run, accountPlan: .pro, hello: hello("free"), isOnline: true))
        XCTAssertEqual(sync.received(.rateLimited(retryAfter: nil), run: run, accountPlan: .pro, now: at(60)), .stop)
        XCTAssertFalse(canBegin(sync, hello: hello("free"), now: at(119)))
        XCTAssertTrue(canBegin(sync, hello: hello("free"), now: at(120)))
    }

    func testRateLimitedExtremeValues() throws {
        let cases: [(Int, PlanSync.Step)] = [
            (0, .wait(seconds: 1)), (-5, .wait(seconds: 1)), (90, .wait(seconds: 90)), (91, .stop), (Int.max, .stop),
        ]
        for (value, step) in cases {
            var sync = PlanSync()
            let run = try started(&sync)
            XCTAssertEqual(sync.received(.rateLimited(retryAfter: value), run: run, accountPlan: .pro, now: now), step, "\(value)")
        }
    }

    func testConfirmationDuringTheWaitIsCoveredByTheRetry() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        XCTAssertEqual(sync.received(.rateLimited(retryAfter: 30), run: run, accountPlan: .pro, now: now), .wait(seconds: 30))
        sync.confirm()
        XCTAssertTrue(sync.resume(run: run, accountPlan: .pro, hello: hello("free"), isOnline: true))
        XCTAssertEqual(sync.received(.plan("free"), run: run, accountPlan: .pro, now: at(30)), .stop)
    }

    func testResumeStopsWhenThereIsNothingToAsk() throws {
        let cases: [(plan: AccountPlan?, hello: AgentHello?, isOnline: Bool)] = [
            (.pro, hello("pro"), true), // the PC refreshed by itself
            (nil, hello("free"), true), // signed out
            (.pro, nil, true),
            (.pro, hello("free"), false), // offline
        ]
        for item in cases {
            var sync = PlanSync()
            let run = try started(&sync)
            XCTAssertEqual(sync.received(.rateLimited(retryAfter: 5), run: run, accountPlan: .pro, now: now), .wait(seconds: 5))
            XCTAssertFalse(sync.resume(run: run, accountPlan: item.plan, hello: item.hello, isOnline: item.isOnline))
            XCTAssertTrue(canBegin(sync, hello: hello("free"), now: now), "the run is over, no pause")
        }
    }

    // MARK: - Connection and reset

    func testConnectionFailurePausesForAMinute() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        XCTAssertEqual(sync.received(.connectionFailed, run: run, accountPlan: .pro, now: now), .stop)
        XCTAssertFalse(canBegin(sync, hello: hello("free"), now: at(59)))
        XCTAssertTrue(canBegin(sync, hello: hello("free"), now: at(60)))
    }

    func testResetDropsTheRunAndIgnoresItsLateAnswer() throws {
        var sync = PlanSync()
        let old = try started(&sync)
        sync.reset()
        XCTAssertFalse(sync.isCurrent(old))
        let begun = sync.begin(pcId: otherPc, accountPlan: .pro, hello: hello("free"), now: now)
        let new = try XCTUnwrap(begun)
        XCTAssertNotEqual(old, new)
        XCTAssertEqual(sync.received(.plan("pro"), run: old, accountPlan: .pro, now: now), .stop)
        XCTAssertFalse(sync.resume(run: old, accountPlan: .pro, hello: hello("free"), isOnline: true))
        XCTAssertTrue(sync.isCurrent(new))
    }

    func testResetClearsThePause() throws {
        var sync = PlanSync()
        let run = try started(&sync)
        XCTAssertEqual(sync.received(.plan("free"), run: run, accountPlan: .pro, now: now), .stop)
        sync.reset()
        XCTAssertTrue(canBegin(sync, hello: hello("free"), now: at(1)))
    }

    func testAnswerFromError() {
        let limited = NexusError.server(code: "rate.limited", message: "", details: ServerErrorDetails(retryAfter: 42))
        XCTAssertEqual(PlanSync.Answer(error: limited), .rateLimited(retryAfter: 42))
        XCTAssertEqual(PlanSync.Answer(error: NexusError.server(code: "rate.limited", message: "")),
                       .rateLimited(retryAfter: nil))
        XCTAssertEqual(PlanSync.Answer(error: NexusError.server(code: "internal", message: "")), .refused)
        XCTAssertEqual(PlanSync.Answer(error: NexusError.timeout), .connectionFailed)
        XCTAssertEqual(PlanSync.Answer(error: NexusError.connection("")), .connectionFailed)
        XCTAssertEqual(PlanSync.Answer(error: CancellationError()), .connectionFailed)
    }
}
