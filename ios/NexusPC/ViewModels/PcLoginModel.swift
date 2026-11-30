import Foundation
import NexusKit
import Observation

/// A7 "Sign In on PC" (docs/design/ios-account.md 2.8). Step rules and error clearing live in `PcLoginFlow`,
/// the rate-limit countdown in `RetryCountdown` (NexusKit, tested); this model runs the requests and picks the
/// texts. The code, the PC name and `rebind` are never logged.
@MainActor
@Observable
final class PcLoginModel {
    private let account: AccountModel
    private(set) var flow = PcLoginFlow()
    private(set) var isLoading = false
    private var countdown: RetryCountdown?
    private var rateLimitTask: Task<Void, Never>?

    init(account: AccountModel) {
        self.account = account
    }

    var step: PcLoginFlow.Step { flow.step }

    /// ErrorCard text (error-texts.md, section 4). `nil` → none (offline has its own card; sign-in opens A1).
    var error: LocalizedStringResource? {
        guard let failure = flow.error else { return nil }
        switch failure {
        case .offline, .authRequired, .appleCancelled: return nil
        case .rateLimited: return "error.rateLimited"
        default: return AccountModel.message(for: failure) ?? "account.error.internal"
        }
    }

    /// No internet on the last request: the card offers "Try Again".
    var isOffline: Bool { flow.error == .offline }

    /// Seconds left while `rate.limited`; the main button is off until 0.
    var retryIn: Int { countdown?.remaining ?? 0 }

    /// Field binding value (no dash; the field groups it visually). A changed code clears the error (in the flow).
    var code: String {
        get { flow.code }
        set { flow.setCode(newValue) }
    }

    var canContinue: Bool { flow.codeForDescribe != nil && !isLoading && retryIn == 0 }
    var canApprove: Bool { flow.codeForApprove != nil && !isLoading && retryIn == 0 }

    // MARK: Actions

    /// Step 0 → step 1.
    func describe() async {
        guard canContinue, let sent = flow.codeForDescribe else { return }
        await run {
            let request = try await self.account.service.describePcLogin(userCode: sent)
            self.flow.described(request, for: sent)
        }
    }

    /// Step 1 → step 2 (no request: the server already has the describe).
    func continueToConfirm() {
        flow.clearError()
        flow.continueToConfirm()
    }

    /// Step 2 → done. Only for the code described on step 1.
    func approve() async {
        guard canApprove, let sent = flow.codeForApprove else { return }
        await run {
            try await self.account.service.approvePcLogin(userCode: sent)
            self.flow.approved(for: sent)
        }
    }

    func notMine() {
        flow.clearError()
        flow.notMine()
    }

    /// "Try Again" after offline: repeats the request of the current step.
    func retry() async {
        flow.retry()
        switch flow.step {
        case .enterCode: await describe()
        case .confirm: await approve()
        default: break
        }
    }

    func restart() {
        flow.restart()
    }

    // MARK: Errors

    private func run(_ body: @escaping () async throws -> Void) async {
        isLoading = true
        flow.clearError()
        defer { isLoading = false }
        do {
            try await body()
        } catch {
            handle(error as? AccountError ?? .internal)
        }
    }

    private func handle(_ failure: AccountError) {
        flow.failed(failure)
        switch failure {
        case .authRequired:
            // A1 opens; after signing in the screen is back on step 0.
            account.presentSignIn()
        case let .rateLimited(retryAfter):
            startRateLimit(retryAfter)
        default:
            break
        }
    }

    private func startRateLimit(_ retryAfter: Int?) {
        rateLimitTask?.cancel()
        countdown = RetryCountdown(retryAfter: retryAfter)
        rateLimitTask = Task { [weak self] in
            while let self, self.retryIn > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self.countdown?.tick()
            }
        }
    }
}
