import Foundation
import NexusKit
import Observation

/// A8 My Devices (docs/design/ios-account.md 2.9): the account's PCs from `my_pcs`, rename, remove from account.
/// Parsing, name rules and the countdown live in NexusKit (tested); this model runs the requests and picks the
/// texts. The last list is kept in memory only (never written to disk). PC names and ids are never logged.
@MainActor
@Observable
final class MyDevicesModel {
    enum State: Equatable {
        case loading
        case loaded([AccountPc])
        case empty
        /// First load failed (no list to show); the text is in `error`, or `isOffline`.
        case failed
    }

    private let account: AccountModel
    private let controller: PCController?
    private(set) var state: State = .loading
    /// When the shown list came from the server (`account.cachedAt` while offline).
    private(set) var lastLoadedAt: Date?
    /// The last request had no internet: the list stays, rename and remove are off.
    private(set) var isOffline = false
    private(set) var isLoading = false
    /// A rename or remove is running.
    private(set) var isBusy = false
    /// ErrorCard text (error-texts.md). `nil` → none.
    private(set) var error: LocalizedStringResource?
    private var countdown: RetryCountdown?
    private var rateLimitTask: Task<Void, Never>?

    init(account: AccountModel, controller: PCController?) {
        self.account = account
        self.controller = controller
    }

    var pcs: [AccountPc] {
        if case let .loaded(list) = state { return list }
        return []
    }

    func pc(_ pcId: UUID) -> AccountPc? {
        pcs.first { $0.pcId == pcId }
    }

    /// Seconds left while `rate.limited`.
    var retryIn: Int { countdown?.remaining ?? 0 }

    /// Rename / remove need the server: off while offline, busy or rate-limited.
    var canModify: Bool { !isOffline && !isBusy && retryIn == 0 }

    /// "Paired with this iPhone": only an exact `pcId` match with the locally paired PC (never by name).
    func isPairedHere(_ pc: AccountPc) -> Bool {
        guard let paired = controller?.pc?.pcId else { return false }
        return pc.pcId == paired
    }

    // MARK: Actions

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        #if DEBUG
        await account.fake?.setPairedPcId(controller?.pc?.pcId)
        #endif
        if lastLoadedAt == nil { state = .loading }
        do {
            let list = try await account.service.listPcs()
            state = list.isEmpty ? .empty : .loaded(list)
            lastLoadedAt = Date()
            isOffline = false
            error = nil
        } catch {
            handle(error as? AccountError ?? .internal, pcId: nil)
            if lastLoadedAt == nil { state = .failed }
        }
    }

    /// `true` when the sheet can close (renamed, or the PC is gone). An invalid name is never sent.
    @discardableResult
    func rename(pcId: UUID, name: String) async -> Bool {
        guard canModify, let valid = AccountPcName.validate(name) else { return false }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            let renamed = try await account.service.renamePc(pcId: pcId, displayName: valid)
            replace(renamed)
            return true
        } catch {
            let failure = error as? AccountError ?? .internal
            handle(failure, pcId: pcId)
            return failure == .pcNotFound
        }
    }

    /// `true` when the PC is no longer in the list (removed now or already gone).
    @discardableResult
    func unlink(pcId: UUID) async -> Bool {
        guard canModify else { return false }
        isBusy = true
        error = nil
        defer { isBusy = false }
        do {
            try await account.service.unlinkPc(pcId: pcId)
            remove(pcId)
            account.toast = "devices.removed"
            return true
        } catch {
            let failure = error as? AccountError ?? .internal
            handle(failure, pcId: pcId)
            return failure == .pcNotFound
        }
    }

    // MARK: Errors

    private func handle(_ failure: AccountError, pcId: UUID?) {
        switch failure {
        case .pcNotFound:
            if let pcId { remove(pcId) }
            account.toast = "account.error.pcNotFound"
        case .offline:
            isOffline = true
        case let .rateLimited(retryAfter):
            error = "error.rateLimited"
            startRateLimit(retryAfter)
        case .authRequired:
            // The session was wiped by the service: drop the list and open A1, as A7 does.
            state = .failed
            lastLoadedAt = nil
            isOffline = false
            error = "account.error.authRequired"
            account.presentSignIn()
            Task { await account.refresh() } // Account then shows the signed-out state
        default:
            error = AccountModel.message(for: failure) ?? "account.error.internal"
        }
    }

    private func replace(_ pc: AccountPc) {
        var list = pcs
        guard let index = list.firstIndex(where: { $0.pcId == pc.pcId }) else { return }
        list[index] = pc
        state = .loaded(list)
    }

    private func remove(_ pcId: UUID) {
        let list = pcs.filter { $0.pcId != pcId }
        if case .loaded = state { state = list.isEmpty ? .empty : .loaded(list) }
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
