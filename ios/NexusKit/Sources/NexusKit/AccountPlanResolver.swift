import Foundation

/// One row of `public.subscriptions` as the signed-in user may read it (RLS: own rows only).
public struct SubscriptionRow: Decodable, Equatable, Sendable {
    public let id: String?
    public let status: String
    public let currentPeriodEnd: Date?
    public let updatedAt: Date?

    public init(id: String? = nil, status: String, currentPeriodEnd: Date?, updatedAt: Date? = nil) {
        self.id = id
        self.status = status
        self.currentPeriodEnd = currentPeriodEnd
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, status
        case currentPeriodEnd = "current_period_end"
        case updatedAt = "updated_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(String.self, forKey: .id)
        status = try container.decode(String.self, forKey: .status)
        currentPeriodEnd = try container.decodeIfPresent(String.self, forKey: .currentPeriodEnd)
            .flatMap(PostgresTimestamp.parse)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt).flatMap(PostgresTimestamp.parse)
    }
}

/// The plan shown on A5, decided the same way as the server (`entitlement_for_user`, docs/BACKEND.md):
/// Pro if some subscription is `active`, `canceled` or `grace` (Apple's billing grace period) and
/// `current_period_end > now` (strictly; no date → not Pro).
/// Everything else, including `billing_retry`, `refunded`, `revoked` and `expired`, is Free.
public enum AccountPlanResolver {
    private static let paidStatuses: Set<String> = ["active", "canceled", "grace"]

    public static func plan(for rows: [SubscriptionRow], now: Date) -> AccountPlan {
        let paid = rows.contains { row in
            guard paidStatuses.contains(row.status), let end = row.currentPeriodEnd else { return false }
            return end > now
        }
        return paid ? .pro : .free
    }
}

/// `timestamptz` as PostgREST sends it: "2026-11-29T10:00:00.123456+00:00" (any number of fraction digits).
enum PostgresTimestamp {
    static func parse(_ text: String) -> Date? {
        var value = text.trimmingCharacters(in: .whitespaces)
        if value.count > 10, value[value.index(value.startIndex, offsetBy: 10)] == " " {
            value.replaceSubrange(value.index(value.startIndex, offsetBy: 10)...value.index(value.startIndex, offsetBy: 10),
                                  with: "T")
        }
        var fraction = 0.0
        if let dot = value.firstIndex(of: "."), value[..<dot].contains("T") {
            let digitsEnd = value[value.index(after: dot)...].firstIndex { !$0.isNumber } ?? value.endIndex
            let digits = value[value.index(after: dot)..<digitsEnd]
            guard !digits.isEmpty else { return nil }
            fraction = Double("0." + digits) ?? 0
            value.removeSubrange(dot..<digitsEnd)
        }
        // "+00" without minutes → "+00:00".
        if let sign = value.lastIndex(where: { $0 == "+" || $0 == "-" }), value[..<sign].contains("T"),
           value.distance(from: sign, to: value.endIndex) == 3 {
            value += ":00"
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = formatter.date(from: value) else { return nil }
        return date.addingTimeInterval(fraction)
    }
}
