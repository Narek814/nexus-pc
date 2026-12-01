import Foundation
import NexusKit
import Observation

/// A8a notifications (docs/design/ios-account.md 2.9a) and the A5 badge / card. Parsing, the kind filter and
/// the "new" rules live in NexusKit (`AccountEvent`, `AccountEventsSeen`, tested). Events and PC names stay in
/// memory for the app run only; on disk there is only the "seen" mark (`AccountEventsSeenStore`). Nothing is logged.
@MainActor
@Observable
final class AccountEventsModel {
    enum State: Equatable {
        case loading
        case loaded
        case empty
        /// First load failed (nothing to show); the text is in `error`, or `isOffline`.
        case failed
    }

    /// Set by `AccountModel` right after it is made (sign-in sheet, toast, account refresh).
    @ObservationIgnored weak var account: AccountModel?
    private let service: any AccountService
    private let store: AccountEventsSeenStore

    /// Last list from the server (memory cache), newest first. Known kinds only.
    private(set) var events: [AccountEvent] = []
    private(set) var state: State = .loading
    /// When `events` came from the server (`account.cachedAt` while offline).
    private(set) var lastLoadedAt: Date?
    private(set) var isOffline = false
    private(set) var isLoading = false
    private(set) var error: LocalizedStringResource?
    /// The stored "seen" mark of the current account.
    private(set) var mark: Date?
    /// The mark as it was when A8a showed the list: dots stay on what was new for this visit.
    private(set) var screenMark: Date?
    private var accountId: String?

    init(service: any AccountService, store: AccountEventsSeenStore = AccountEventsSeenStore()) {
        self.service = service
        self.store = store
    }

    // MARK: Derived

    /// New = later than the stored mark; no mark → all of them (owner decision 2026-11-30).
    var newEvents: [AccountEvent] { AccountEventsSeen.newEvents(events, mark: mark) }
    var newCount: Int { newEvents.count }
    var badgeText: String? { AccountEventsSeen.badgeText(newCount) }

    /// A8a dot and "New" prefix.
    func isNewOnScreen(_ event: AccountEvent) -> Bool {
        AccountEventsSeen.isNew(event, mark: screenMark)
    }

    // MARK: Loading

    /// A5: for the badge and the card. Failures are silent here (the cache, if any, stays).
    func loadForBadge() async {
        _ = await fetch()
    }

    /// A8a: loads and, only after a fresh list (not the offline cache), moves the mark to its newest event.
    /// Call while A8a is on screen. Returns how many events are new for this visit (for the announcement).
    @discardableResult
    func loadForScreen() async -> Int {
        if lastLoadedAt == nil { state = .loading }
        // A5's badge load may still be running: wait for it, then load fresh for this screen.
        while isLoading {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return 0 }
        }
        let fresh = await fetch()
        if fresh {
            screenMark = mark
            markShown()
        } else if screenMark == nil {
            screenMark = mark
        }
        return AccountEventsSeen.newCount(events, mark: screenMark)
    }

    /// `true` when `events` now holds a fresh server list.
    private func fetch() async -> Bool {
        guard !isLoading else { return false }
        isLoading = true
        defer { isLoading = false }
        do {
            let list = try await service.listEvents()
            if list.accountId != accountId {
                accountId = list.accountId
                mark = store.mark(for: list.accountId)
                screenMark = nil
            }
            events = list.events
            state = events.isEmpty ? .empty : .loaded
            lastLoadedAt = Date()
            isOffline = false
            error = nil
            return true
        } catch {
            handle(error as? AccountError ?? .internal)
            if lastLoadedAt == nil, state != .failed { state = .failed }
            return false
        }
    }

    private func markShown() {
        guard let accountId, let updated = AccountEventsSeen.updatedMark(mark, after: events), updated != mark else { return }
        mark = updated
        store.setMark(updated, for: accountId)
    }

    private func handle(_ failure: AccountError) {
        switch failure {
        case .offline:
            isOffline = true
        case .authRequired:
            // The service wiped the session: drop the cache and open A1; A8a reloads after sign-in.
            clearCache()
            state = .failed
            error = "account.error.authRequired"
            account?.presentSignIn()
            Task { await account?.refresh() }
        default:
            isOffline = false
            error = AccountModel.message(for: failure) ?? "account.error.internal"
        }
    }

    // MARK: Sign-out

    /// Account session ended: forget the events kept in memory. The mark stays.
    func clearCache() {
        events = []
        state = .loading
        lastLoadedAt = nil
        isOffline = false
        error = nil
        mark = nil
        screenMark = nil
        accountId = nil
    }

    /// Sign-out and account deletion: memory cache and every "seen" mark on this iPhone.
    func forget() {
        clearCache()
        store.clearAll()
    }
}
