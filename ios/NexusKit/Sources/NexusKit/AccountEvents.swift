import Foundation
import CryptoKit

// A8a account notifications (docs/design/ios-account.md 2.9a, `account_events`). Read-only, own rows (RLS).
// Events and PC names live in memory only; on disk there is one value per account: the newest `created_at` seen.

/// Kinds the app knows. Anything else from the server is dropped (not listed, not counted, not marked seen).
public enum AccountEventKind: String, Equatable, Sendable {
    case pcRebound = "pc.rebound"
}

/// One `account_events` row the app shows. No `pcId`, no data of the new owner (the server has none).
public struct AccountEvent: Equatable, Sendable, Identifiable {
    /// Server row id, kept as text (number or string on the wire). Never stored or logged.
    public let id: String
    public let kind: AccountEventKind
    /// As the server stores it. Show `shownName` instead.
    public let pcDisplayName: String?
    public let createdAt: Date

    public init(id: String, kind: AccountEventKind, pcDisplayName: String?, createdAt: Date) {
        self.id = id
        self.kind = kind
        self.pcDisplayName = pcDisplayName
        self.createdAt = createdAt
    }

    /// The PC name cleaned and cut to 64 scalars by `AccountPcName.truncatedForDisplay` (EV-4); `nil` when null or empty after cleaning
    /// (the screen then uses `events.rebound.titleUnnamed`).
    public var shownName: String? {
        guard let raw = pcDisplayName else { return nil }
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: raw.unicodeScalars.filter { !AccountPcName.isForbidden($0) })
        let cleaned = String(scalars)
        guard !cleaned.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return AccountPcName.truncatedForDisplay(raw)
    }

    /// PostgREST array (`id, kind, pc_display_name, created_at`). Unknown kinds and unreadable rows are skipped;
    /// the result is newest first. Not an array → `.badRequest`.
    public static func parseList(_ data: Data) throws -> [AccountEvent] {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            throw AccountError.badRequest
        }
        return array.compactMap { ($0 as? [String: Any]).flatMap(parseRow) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    static func parseRow(_ object: [String: Any]) -> AccountEvent? {
        guard let rawKind = object["kind"] as? String, let kind = AccountEventKind(rawValue: rawKind),
              let rawDate = object["created_at"] as? String, let createdAt = PcLoginRequest.parseDate(rawDate) else {
            return nil
        }
        let id: String
        switch object["id"] {
        case let text as String: id = text
        case let number as NSNumber: id = number.stringValue
        default: return nil
        }
        let name: String?
        switch object["pc_display_name"] {
        case nil, is NSNull: name = nil
        case let text as String: name = text
        default: return nil
        }
        return AccountEvent(id: id, kind: kind, pcDisplayName: name, createdAt: createdAt)
    }
}

extension AccountPcName {
    /// EV-4: `sanitizedForDisplay`, then cut to `max` Unicode scalars; a cut name ends with "…" (counted in `max`).
    public static func truncatedForDisplay(_ name: String, max: Int = maxScalars) -> String {
        let cleaned = sanitizedForDisplay(name)
        let scalars = cleaned.unicodeScalars
        guard max > 0, scalars.count > max else { return cleaned }
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars.prefix(max - 1))
        view.append("\u{2026}")
        return String(view)
    }
}

/// What `listEvents` returns: the events plus the account they belong to (for the "seen" mark key).
public struct AccountEventList: Equatable, Sendable {
    /// Account user id (JWT `sub`). Not an email.
    public let accountId: String
    /// Known kinds only, newest first.
    public let events: [AccountEvent]

    public init(accountId: String, events: [AccountEvent]) {
        self.accountId = accountId
        self.events = events
    }
}

/// "New" rules for A5 badge, A5 card and A8a dots.
public enum AccountEventsSeen {
    /// New = `createdAt` later than the mark. No mark (first sign-in, new iPhone) → every event is new.
    public static func isNew(_ event: AccountEvent, mark: Date?) -> Bool {
        guard let mark else { return true }
        return event.createdAt > mark
    }

    public static func newEvents(_ events: [AccountEvent], mark: Date?) -> [AccountEvent] {
        events.filter { isNew($0, mark: mark) }
    }

    public static func newCount(_ events: [AccountEvent], mark: Date?) -> Int {
        newEvents(events, mark: mark).count
    }

    /// Badge text: 0 → `nil` (no badge), 1...9 → the number, more → "9+".
    public static func badgeText(_ count: Int) -> String? {
        guard count > 0 else { return nil }
        return count > 9 ? "9+" : String(count)
    }

    /// The mark after showing `events`: the newest `createdAt` of them, never moving back. Empty → unchanged.
    public static func updatedMark(_ mark: Date?, after events: [AccountEvent]) -> Date? {
        guard let newest = events.map(\.createdAt).max() else { return mark }
        guard let mark else { return newest }
        return max(mark, newest)
    }
}

/// The local "seen" mark in `UserDefaults`: one date per account, nothing else (no names, no event ids).
/// Not synced between iPhones (owner decision 2026-11-30).
public struct AccountEventsSeenStore {
    static let prefix = "account.events.seen."
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// prefix + hex(SHA-256(sub, UTF-8)): the account id itself is not written to disk (EV-3).
    static func key(_ accountId: String) -> String {
        let digest = SHA256.hash(data: Data(accountId.utf8))
        return prefix + digest.map { String(format: "%02x", $0) }.joined()
    }

    public func mark(for accountId: String) -> Date? {
        guard !accountId.isEmpty, let value = defaults.object(forKey: Self.key(accountId)) as? Double else { return nil }
        return Date(timeIntervalSinceReferenceDate: value)
    }

    public func setMark(_ date: Date, for accountId: String) {
        guard !accountId.isEmpty else { return }
        defaults.set(date.timeIntervalSinceReferenceDate, forKey: Self.key(accountId))
    }

    /// Sign-out and account deletion: removes the marks of every account on this iPhone.
    public func clearAll() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.prefix) {
            defaults.removeObject(forKey: key)
        }
    }
}
