import Foundation

/// When to ask the PC to refresh its Pro rights (`account.refresh`), PRO-SYNC-2. After a purchase the account is
/// Pro while the PC still answers `plan.required` until its service asks the server again.
/// Pure rules: no network, no timers, the time is a parameter. `PCController.syncPlan` does the work.
/// Rights come only from the PC's answer; nothing here unlocks a feature.
public struct PlanSync: Equatable, Sendable {
    public static let command = "account.refresh"
    /// The PC answered and the plans still differ (not signed in, or another account).
    public static let mismatchPause = 600
    /// No connection, or no answer in time.
    public static let connectionPause = 60
    /// `rate.limited` without `retryAfter`.
    public static let defaultRetryAfter = 60
    public static let maxRetries = 2
    /// Total waiting for `rate.limited` within one run, seconds.
    public static let maxWaiting = 90

    /// What came back from the PC.
    public enum Answer: Equatable, Sendable {
        /// `plan` of the response (`nil` if absent).
        case plan(String?)
        case rateLimited(retryAfter: Int?)
        /// Any other error code of the agent.
        case refused
        case connectionFailed

        public init(error: Error) {
            guard let error = error as? NexusError, let code = error.code else {
                self = .connectionFailed
                return
            }
            if code == "rate.limited" {
                self = .rateLimited(retryAfter: error.details?.retryAfter)
            } else {
                self = .refused
            }
        }
    }

    public enum Step: Equatable, Sendable {
        /// The run is over.
        case stop
        /// The run is over: read the PC again (`system.hello`), then check the plans once more.
        case reload
        /// Wait, then call `resume` before sending again.
        case wait(seconds: Int)
    }

    private struct Run: Equatable, Sendable {
        let id: Int
        let pcId: UUID
        var plan: AccountPlan
        var retries = 0
        var waited = 0
        /// The server confirmed a purchase after the last command was sent.
        var confirmed = false
    }

    private struct Pause: Equatable, Sendable {
        let pcId: UUID
        let plan: AccountPlan
        let from: Date
        let until: Date
    }

    private var run: Run?
    private var pause: Pause?
    private var lastRunId = 0

    public init() {}

    /// Starts a run and returns its id; `nil` when the PC must not be asked now.
    public mutating func begin(pcId: UUID, accountPlan: AccountPlan?, hello: AgentHello?, now: Date) -> Int? {
        guard run == nil, let accountPlan, Self.differs(accountPlan, hello),
              !isPaused(pcId: pcId, plan: accountPlan, now: now) else { return nil }
        lastRunId += 1
        run = Run(id: lastRunId, pcId: pcId, plan: accountPlan)
        return lastRunId
    }

    /// The run was not dropped by `reset` (another PC, or the PC was forgotten).
    public func isCurrent(_ id: Int) -> Bool { run?.id == id }

    /// `accountPlan` is the plan known now; it may have changed since the command was sent.
    public mutating func received(_ answer: Answer, run id: Int, accountPlan: AccountPlan?, now: Date) -> Step {
        guard var current = run, current.id == id else { return .stop }
        switch answer {
        case let .plan(plan):
            if let accountPlan, plan == accountPlan.rawValue {
                run = nil
                pause = nil
                return .reload
            }
            return finish(current, pauseSeconds: Self.mismatchPause, accountPlan: accountPlan, now: now)
        case let .rateLimited(retryAfter):
            let seconds = max(1, retryAfter ?? Self.defaultRetryAfter)
            guard current.retries < Self.maxRetries, seconds <= Self.maxWaiting - current.waited else {
                return finish(current, pauseSeconds: seconds, accountPlan: accountPlan, now: now)
            }
            current.retries += 1
            current.waited += seconds
            run = current
            return .wait(seconds: seconds)
        case .refused:
            return finish(current, pauseSeconds: Self.mismatchPause, accountPlan: accountPlan, now: now)
        case .connectionFailed:
            return finish(current, pauseSeconds: Self.connectionPause, accountPlan: accountPlan, now: now)
        }
    }

    /// After a wait: `true` → send again. `false` → the run is over (dropped, offline, signed out, or the plans
    /// became equal meanwhile).
    public mutating func resume(run id: Int, accountPlan: AccountPlan?, hello: AgentHello?, isOnline: Bool) -> Bool {
        guard var current = run, current.id == id else { return false }
        guard isOnline, let accountPlan, Self.differs(accountPlan, hello) else {
            run = nil
            return false
        }
        current.plan = accountPlan
        current.confirmed = false // the next command is sent after the confirmation
        run = current
        return true
    }

    /// The server confirmed a purchase: no pause; a command already on its way is followed by one more check.
    public mutating func confirm() {
        pause = nil
        run?.confirmed = true
    }

    /// Another PC or none: the pause and the current run are dropped (its late answer is ignored).
    public mutating func reset() {
        run = nil
        pause = nil
    }

    private mutating func finish(_ finished: Run, pauseSeconds: Int, accountPlan: AccountPlan?, now: Date) -> Step {
        run = nil
        // The answer may be older than the purchase or the new account plan: check again instead of pausing.
        if finished.confirmed || accountPlan != finished.plan { return .reload }
        pause = Pause(pcId: finished.pcId, plan: finished.plan, from: now,
                      until: now.addingTimeInterval(TimeInterval(pauseSeconds)))
        return .stop
    }

    private func isPaused(pcId: UUID, plan: AccountPlan, now: Date) -> Bool {
        guard let pause, pause.pcId == pcId, pause.plan == plan else { return false }
        // `from`: a clock moved back must not make the pause longer.
        return now >= pause.from && now < pause.until
    }

    /// The agent has the command, reports a plan this version knows, and it is not the account's plan.
    private static func differs(_ accountPlan: AccountPlan, _ hello: AgentHello?) -> Bool {
        guard let hello, hello.capabilities.contains(command),
              let text = hello.plan, let pcPlan = AccountPlan(rawValue: text) else { return false }
        return pcPlan != accountPlan
    }
}
