import XCTest
@testable import NexusKit

/// REF-3: when the app sends `account.refresh`. Fake PC, pauses and clock: nothing really waits.
@MainActor
final class PlanRefresherTests: XCTestCase {
    /// Scripted answers of the PC; pauses are recorded and move the clock.
    @MainActor
    private final class FakePC {
        var answers: [Result<AgentHello, NexusError>]
        var sends = 0
        var waits: [TimeInterval] = []
        var date = Date(timeIntervalSince1970: 1_800_000_000)
        /// Runs inside every send, with its number (from 1).
        var onSend: (@MainActor (Int) async -> Void)?

        init(_ answers: [Result<AgentHello, NexusError>]) {
            self.answers = answers
        }

        func makeRefresher() -> PlanRefresher {
            PlanRefresher(send: { try await self.answer() },
                          wait: { seconds in
                              self.waits.append(seconds)
                              self.date.addTimeInterval(seconds)
                          },
                          now: { self.date })
        }

        private func answer() async throws -> AgentHello {
            sends += 1
            await onSend?(sends)
            guard !answers.isEmpty else {
                XCTFail("Unexpected send \(sends)")
                throw NexusError.timeout
            }
            return try answers.removeFirst().get()
        }
    }

    private func hello(_ plan: String, _ state: String, features: [String] = [],
                       capabilities: [String] = ["system.hello", "account.refresh"],
                       pcId: String = "pc-1") -> AgentHello {
        AgentHello(result: ["pcId": pcId, "capabilities": capabilities, "plan": plan, "features": features, "entitlementState": state])
    }

    private var pro: AgentHello { hello("pro", "active", features: ["rgb"]) }
    private var free: AgentHello { hello("free", "expired") }
    private var signedOut: AgentHello { hello("free", "none") }

    private func rateLimited(_ retryAfter: Int?) -> NexusError {
        .server(code: "rate.limited", message: "", details: retryAfter.map { ServerErrorDetails(retryAfter: $0) })
    }

    // MARK: - On connection

    func testEqualPlansSendNothing() async {
        let pc = FakePC([])
        let refresher = pc.makeRefresher()
        let first = await refresher.run(.connected, hello: pro, accountPlan: .pro)
        let second = await refresher.run(.connected, hello: free, accountPlan: .free)
        XCTAssertFalse(first)
        XCTAssertFalse(second)
        XCTAssertEqual(pc.sends, 0)
    }

    func testProAccountAndFreePcSend() async {
        let pc = FakePC([.success(pro)])
        let changed = await pc.makeRefresher().run(.connected, hello: free, accountPlan: .pro)
        XCTAssertTrue(changed)
        XCTAssertEqual(pc.sends, 1)
        XCTAssertEqual(pc.waits, [])
    }

    func testRefundSends() async {
        let pc = FakePC([.success(hello("free", "revoked"))])
        let changed = await pc.makeRefresher().run(.connected, hello: pro, accountPlan: .free)
        XCTAssertTrue(changed)
        XCTAssertEqual(pc.sends, 1)
    }

    func testUnknownAccountPlanSendsNothing() async {
        let pc = FakePC([])
        let changed = await pc.makeRefresher().run(.connected, hello: free, accountPlan: nil)
        XCTAssertFalse(changed)
        XCTAssertEqual(pc.sends, 0)
    }

    func testPcWithoutAccountSendsNothingOnConnection() async {
        let pc = FakePC([])
        let changed = await pc.makeRefresher().run(.connected, hello: signedOut, accountPlan: .pro)
        XCTAssertFalse(changed)
        XCTAssertEqual(pc.sends, 0)
    }

    func testNoHelloOrNoCapabilitySendsNothing() async {
        let pc = FakePC([])
        let refresher = pc.makeRefresher()
        let old = hello("free", "expired", capabilities: ["system.hello"])
        for trigger in [PlanRefresher.Trigger.purchase, .connected] {
            let withoutHello = await refresher.run(trigger, hello: nil, accountPlan: .pro)
            let withoutCapability = await refresher.run(trigger, hello: old, accountPlan: .pro)
            XCTAssertFalse(withoutHello)
            XCTAssertFalse(withoutCapability)
        }
        XCTAssertEqual(pc.sends, 0)
    }

    func testSamePairWaitsSixHours() async {
        let pc = FakePC([.success(free), .success(free)])
        let refresher = pc.makeRefresher()
        let unchanged = await refresher.run(.connected, hello: free, accountPlan: .pro)
        XCTAssertFalse(unchanged)
        pc.date.addTimeInterval(6 * 3600 - 1)
        _ = await refresher.run(.connected, hello: free, accountPlan: .pro)
        XCTAssertEqual(pc.sends, 1)
        pc.date.addTimeInterval(1)
        _ = await refresher.run(.connected, hello: free, accountPlan: .pro)
        XCTAssertEqual(pc.sends, 2)
    }

    func testAnotherPairIsSentAtOnce() async {
        let pc = FakePC([.success(free), .success(pro)])
        let refresher = pc.makeRefresher()
        _ = await refresher.run(.connected, hello: free, accountPlan: .pro)
        _ = await refresher.run(.connected, hello: pro, accountPlan: .free)
        XCTAssertEqual(pc.sends, 2)
    }

    func testSamePairOnAnotherPcIsSentAtOnce() async {
        let pc = FakePC([.success(free), .success(free)])
        let refresher = pc.makeRefresher()
        _ = await refresher.run(.connected, hello: free, accountPlan: .pro)
        _ = await refresher.run(.connected, hello: hello("free", "expired", pcId: "pc-2"), accountPlan: .pro)
        XCTAssertEqual(pc.sends, 2)
    }

    func testLostConnectionAndTimeoutAreNotRemembered() async {
        let pc = FakePC([.failure(.connection("lost")), .failure(.timeout), .success(pro)])
        let refresher = pc.makeRefresher()
        let lost = await refresher.run(.connected, hello: free, accountPlan: .pro)
        let timedOut = await refresher.run(.connected, hello: free, accountPlan: .pro)
        let changed = await refresher.run(.connected, hello: free, accountPlan: .pro)
        XCTAssertFalse(lost)
        XCTAssertFalse(timedOut)
        XCTAssertTrue(changed)
        XCTAssertEqual(pc.sends, 3)
        XCTAssertEqual(pc.waits, [])
    }

    func testOtherAgentErrorEndsThePassAndIsRemembered() async {
        let pc = FakePC([.failure(.server(code: "command.notImplemented", message: ""))])
        let refresher = pc.makeRefresher()
        let changed = await refresher.run(.connected, hello: free, accountPlan: .pro)
        _ = await refresher.run(.connected, hello: free, accountPlan: .pro)
        XCTAssertFalse(changed)
        XCTAssertEqual(pc.sends, 1)
        XCTAssertEqual(pc.waits, [])
    }

    // MARK: - rate.limited

    func testShortRetryAfterWaitsOneSecondMoreAndRepeats() async {
        let pc = FakePC([.failure(rateLimited(40)), .success(pro)])
        let changed = await pc.makeRefresher().run(.purchase, hello: free, accountPlan: .pro)
        XCTAssertTrue(changed)
        XCTAssertEqual(pc.waits, [41])
        XCTAssertEqual(pc.sends, 2)
    }

    func testRetryAfterBounds() async {
        for (retryAfter, waits) in [(1, [2.0]), (90, [91.0]), (91, []), (0, [])] as [(Int, [TimeInterval])] {
            let pc = FakePC([.failure(rateLimited(retryAfter)), .success(pro)])
            _ = await pc.makeRefresher().run(.purchase, hello: free, accountPlan: .pro)
            XCTAssertEqual(pc.waits, waits, "retryAfter \(retryAfter)")
        }
    }

    func testLongOrMissingRetryAfterEndsThePass() async {
        for retryAfter in [3600, nil] as [Int?] {
            let pc = FakePC([.failure(rateLimited(retryAfter))])
            let changed = await pc.makeRefresher().run(.purchase, hello: free, accountPlan: .pro)
            XCTAssertFalse(changed)
            XCTAssertEqual(pc.sends, 1)
            XCTAssertEqual(pc.waits, [])
        }
    }

    func testNoMoreThanThreeSends() async {
        let pc = FakePC(Array(repeating: .failure(rateLimited(40)), count: 5))
        let changed = await pc.makeRefresher().run(.purchase, hello: free, accountPlan: .pro)
        XCTAssertFalse(changed)
        XCTAssertEqual(pc.sends, 3)
        XCTAssertEqual(pc.waits, [41, 41])
    }

    // MARK: - Purchase

    func testPurchaseIsSentEvenWithEqualPlansAndRightAfterTheSamePair() async {
        let pc = FakePC([.success(free), .success(pro), .success(pro)])
        let refresher = pc.makeRefresher()
        _ = await refresher.run(.connected, hello: free, accountPlan: .pro)
        let bought = await refresher.run(.purchase, hello: free, accountPlan: .pro)
        let renewed = await refresher.run(.purchase, hello: pro, accountPlan: .pro)
        XCTAssertTrue(bought)
        XCTAssertFalse(renewed)
        XCTAssertEqual(pc.sends, 3)
        XCTAssertEqual(pc.waits, [])
    }

    func testPurchaseRepeatsOnceAfter65Seconds() async {
        let late = FakePC([.success(free), .success(pro)])
        let changed = await late.makeRefresher().run(.purchase, hello: free, accountPlan: .pro)
        XCTAssertTrue(changed)
        XCTAssertEqual(late.waits, [65])

        let never = FakePC([.success(free), .success(free)])
        let unchanged = await never.makeRefresher().run(.purchase, hello: free, accountPlan: .pro)
        XCTAssertFalse(unchanged)
        XCTAssertEqual(never.sends, 2)
        XCTAssertEqual(never.waits, [65])
    }

    func testPurchaseDoesNotRepeatWhenThePcHasNoAccount() async {
        let pc = FakePC([.success(signedOut)])
        let changed = await pc.makeRefresher().run(.purchase, hello: signedOut, accountPlan: .pro)
        XCTAssertFalse(changed)
        XCTAssertEqual(pc.sends, 1)
        XCTAssertEqual(pc.waits, [])
    }

    func testAnswerBeforeAFailedRepeatStillCounts() async {
        let pc = FakePC([.success(hello("free", "revoked")), .failure(.timeout)])
        let changed = await pc.makeRefresher().run(.purchase, hello: free, accountPlan: .pro)
        XCTAssertTrue(changed)
        XCTAssertEqual(pc.sends, 2)
    }

    func testDuringAPassConnectionIsSkippedAndPurchaseRunsAfterIt() async {
        let pc = FakePC([.success(free), .success(pro)])
        let refresher = pc.makeRefresher()
        let before = free
        var purchase: Task<Bool, Never>?
        var skipped: Bool?
        var sendsWhenQueued: Int?
        pc.onSend = { number in
            guard number == 1 else { return }
            skipped = await refresher.run(.connected, hello: before, accountPlan: .pro)
            purchase = Task { await refresher.run(.purchase, hello: before, accountPlan: .pro) }
            for _ in 0..<1000 where !refresher.hasQueuedPurchase {
                await Task.yield()
            }
            sendsWhenQueued = pc.sends
        }
        let first = await refresher.run(.connected, hello: before, accountPlan: .pro)
        let second = await purchase?.value
        XCTAssertEqual(skipped, false)
        XCTAssertEqual(sendsWhenQueued, 1)
        XCTAssertFalse(first)
        XCTAssertEqual(second, true)
        XCTAssertEqual(pc.sends, 2)

        // The pass is over: the next one starts as usual.
        pc.answers = [.success(pro)]
        _ = await refresher.run(.purchase, hello: before, accountPlan: .pro)
        XCTAssertEqual(pc.sends, 3)
    }
}
