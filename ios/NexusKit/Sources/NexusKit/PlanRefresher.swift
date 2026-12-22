import Foundation

/// Decides when the app asks the PC to renew its plan (`account.refresh`, docs/API.md, «Планы») and repeats the
/// request when the PC asks to wait. No account data goes to the PC: the command has no payload.
/// One pass at a time; errors stay silent (the plan is checked again on the next connection).
@MainActor
public final class PlanRefresher {
    public enum Trigger: Equatable, Sendable {
        /// The account server confirmed a purchase or a restore: always ask.
        case purchase
        /// The PC answered or the account plan became known: ask only if the two plans differ.
        case connected
    }

    private struct PlanPair: Equatable {
        let pcId: String
        let account: AccountPlan
        let pc: String?
    }

    static let maxSends = 3
    static let samePairInterval: TimeInterval = 6 * 3600
    /// Up to 60 is the PC's own limit (once a minute); more is the account server asking to wait.
    static let longestRetryAfter = 90
    /// After a purchase, if the PC still has the old plan: later than the PC's limit of once a minute.
    static let purchaseRepeatDelay: TimeInterval = 65

    private let send: @MainActor () async throws -> AgentHello
    private let wait: @MainActor (TimeInterval) async throws -> Void
    private let now: @MainActor () -> Date

    private var lastPair: (pair: PlanPair, date: Date)?
    private var isRunning = false
    /// A purchase confirmed during a pass; it runs right after that pass. Only the latest one matters.
    private var queuedPurchase: (hello: AgentHello, accountPlan: AccountPlan?)?
    private var queuedContinuation: CheckedContinuation<Void, Never>?

    /// - Parameters:
    ///   - send: one `account.refresh`; throws `NexusError`.
    ///   - wait: pause in seconds.
    ///   - now: current time.
    public init(send: @escaping @MainActor () async throws -> AgentHello,
                wait: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
                now: @escaping @MainActor () -> Date = { Date() }) {
        self.send = send
        self.wait = wait
        self.now = now
    }

    var hasQueuedPurchase: Bool { queuedPurchase != nil }

    /// Returns `true` if the PC's answer differs from `hello` (plan, features or state): time to read `system.hello` again.
    public func run(_ trigger: Trigger, hello: AgentHello?, accountPlan: AccountPlan?) async -> Bool {
        guard var hello, hello.capabilities.contains("account.refresh") else { return false }
        var accountPlan = accountPlan
        if isRunning {
            guard trigger == .purchase else { return false }
            let alreadyQueued = queuedPurchase != nil
            queuedPurchase = (hello, accountPlan)
            if alreadyQueued { return false } // the waiting call runs with these newer values
            // `isRunning` stays true when the pass hands over, so nothing gets in between.
            await withCheckedContinuation { queuedContinuation = $0 }
            if let queued = queuedPurchase {
                (hello, accountPlan) = queued
            }
            queuedPurchase = nil
        } else {
            guard trigger == .purchase || shouldSendOnConnect(hello: hello, accountPlan: accountPlan) else { return false }
            isRunning = true
        }
        let changed = await pass(trigger, hello: hello, accountPlan: accountPlan)
        if let next = queuedContinuation {
            queuedContinuation = nil
            next.resume()
        } else {
            isRunning = false
        }
        return changed
    }

    private func shouldSendOnConnect(hello: AgentHello, accountPlan: AccountPlan?) -> Bool {
        // `EntitlementState.none` in full: a bare `.none` would be `nil` of the Optional.
        guard let accountPlan, hello.plan != accountPlan.rawValue,
              hello.entitlementState != EntitlementState.none else { return false }
        guard let lastPair, lastPair.pair == PlanPair(pcId: hello.pcId, account: accountPlan, pc: hello.plan) else { return true }
        return now().timeIntervalSince(lastPair.date) >= Self.samePairInterval
    }

    private func pass(_ trigger: Trigger, hello: AgentHello, accountPlan: AccountPlan?) async -> Bool {
        var answer: AgentHello?
        var repeatedAfterPurchase = false
        var sends = 0
        while true {
            let pause: TimeInterval
            sends += 1
            do {
                let current = try await send()
                remember(hello: hello, accountPlan: accountPlan)
                answer = current
                guard trigger == .purchase, !repeatedAfterPurchase, let expected = accountPlan,
                      current.plan != expected.rawValue,
                      current.entitlementState != EntitlementState.none else { break }
                repeatedAfterPurchase = true
                pause = Self.purchaseRepeatDelay
            } catch let error as NexusError {
                // No code: a timeout or a lost connection, not an answer. The same pair may be sent again.
                guard let code = error.code else { break }
                remember(hello: hello, accountPlan: accountPlan)
                guard code == "rate.limited", let retryAfter = error.details?.retryAfter,
                      (1...Self.longestRetryAfter).contains(retryAfter) else { break }
                pause = TimeInterval(retryAfter + 1)
            } catch {
                break
            }
            guard sends < Self.maxSends else { break }
            do {
                try await wait(pause)
            } catch {
                break
            }
        }
        guard let last = answer else { return false }
        return last.plan != hello.plan || last.features != hello.features
            || last.entitlementState != hello.entitlementState
    }

    private func remember(hello: AgentHello, accountPlan: AccountPlan?) {
        guard let accountPlan else { return }
        lastPair = (PlanPair(pcId: hello.pcId, account: accountPlan, pc: hello.plan), now())
    }
}
