import Foundation

/// One row of `my_pcs` (A8 My Devices): a PC linked to the signed-in account. Not a pairing:
/// an account never gives access to a PC (access needs the QR pairing).
public struct AccountPc: Equatable, Sendable, Identifiable {
    public let pcId: UUID
    /// As the server stores it. Show `shownName` instead (control and format characters removed).
    public let displayName: String
    public let platform: String
    public let addedAt: Date
    public let lastSeenAt: Date?

    public var id: UUID { pcId }

    public init(pcId: UUID, displayName: String, platform: String, addedAt: Date, lastSeenAt: Date?) {
        self.pcId = pcId
        self.displayName = displayName
        self.platform = platform
        self.addedAt = addedAt
        self.lastSeenAt = lastSeenAt
    }

    /// The name for the screen (`AccountPcName.sanitizedForDisplay`).
    public var shownName: String { AccountPcName.sanitizedForDisplay(displayName) }

    /// Parses a PostgREST array (`pc_id, display_name, platform, added_at, last_seen_at`).
    /// Unknown fields are ignored; a row with a bad `pc_id`, name or date is skipped; not an array → `.badRequest`.
    public static func parseList(_ data: Data) throws -> [AccountPc] {
        try parseRows(data).rows
    }

    /// Rows plus how many the array had (to tell "no row" from "rows that could not be read").
    static func parseRows(_ data: Data) throws -> (rows: [AccountPc], rawCount: Int) {
        guard let array = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            throw AccountError.badRequest
        }
        let rows = array.compactMap { ($0 as? [String: Any]).flatMap(parseRow) }
        return (rows, array.count)
    }

    static func parseRow(_ object: [String: Any]) -> AccountPc? {
        guard let rawId = object["pc_id"] as? String, let pcId = UUID(uuidString: rawId),
              let name = object["display_name"] as? String,
              let rawAdded = object["added_at"] as? String,
              let addedAt = PcLoginRequest.parseDate(rawAdded) else { return nil }
        var lastSeenAt: Date?
        switch object["last_seen_at"] {
        case nil, is NSNull:
            lastSeenAt = nil
        case let raw as String:
            guard let date = PcLoginRequest.parseDate(raw) else { return nil }
            lastSeenAt = date
        default:
            return nil
        }
        return AccountPc(pcId: pcId, displayName: name, platform: object["platform"] as? String ?? "",
                         addedAt: addedAt, lastSeenAt: lastSeenAt)
    }
}

/// PC names that come from the server (PCL-2): how they are shown and what a rename may send.
public enum AccountPcName {
    /// The server limit: `char_length` in code points.
    public static let maxScalars = 64
    /// Shown instead of a name that is empty after cleaning.
    public static let placeholder = "—"

    /// Cc, Cf, Zl, Zp: invisible, direction-changing or line-breaking characters.
    static func isForbidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: return true
        default: return false
        }
    }

    /// Removes Cc/Cf/Zl/Zp scalars. Empty (or only spaces) after that → `placeholder`.
    public static func sanitizedForDisplay(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: name.unicodeScalars.filter { !isForbidden($0) })
        let cleaned = String(scalars)
        return cleaned.trimmingCharacters(in: .whitespaces).isEmpty ? placeholder : cleaned
    }

    /// The name a rename sends: trimmed at both ends, 1...64 Unicode scalars, no Cc/Cf/Zl/Zp. Otherwise `nil`.
    public static func validate(_ input: String) -> String? {
        // Own predicate, not CharacterSet: Darwin's `.whitespaces` also holds U+200B, which must be refused.
        func isEdgeSpace(_ scalar: Unicode.Scalar) -> Bool {
            scalar == "\t" || scalar.properties.generalCategory == .spaceSeparator
        }
        let scalars = input.unicodeScalars
        guard let first = scalars.firstIndex(where: { !isEdgeSpace($0) }),
              let last = scalars.lastIndex(where: { !isEdgeSpace($0) }) else { return nil }
        let trimmed = String(scalars[first...last])
        let count = trimmed.unicodeScalars.count
        guard (1...maxScalars).contains(count), !trimmed.unicodeScalars.contains(where: isForbidden) else { return nil }
        return trimmed
    }
}
