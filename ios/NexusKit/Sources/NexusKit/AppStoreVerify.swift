import Foundation

// appstore-verify client types (E7-4, contract in docs/BACKEND.md "appstore-verify").
// The server is the only source of Pro: the app never grants Pro from local StoreKit data.

/// The single map of App Store product ids ↔ server products (`pro_monthly` / `pro_yearly`).
/// If the Bundle ID changes, only `productPrefix` changes (it must match `APPLE_BUNDLE_ID` on the server).
public enum ProProduct: String, CaseIterable, Sendable, Comparable {
    case monthly
    case yearly

    public static let productPrefix = "io.github.narek814.nexuspc"
    /// Subscription group in App Store Connect and in `NexusPC.storekit`.
    public static let subscriptionGroup = "Nexus Pro"

    public var productID: String {
        switch self {
        case .monthly: return Self.productPrefix + ".pro.monthly"
        case .yearly: return Self.productPrefix + ".pro.yearly"
        }
    }

    /// Product name on the server (`subscriptions.product`).
    public var serverProduct: String {
        switch self {
        case .monthly: return "pro_monthly"
        case .yearly: return "pro_yearly"
        }
    }

    public init?(productID: String) {
        guard let match = Self.allCases.first(where: { $0.productID == productID }) else { return nil }
        self = match
    }

    public static func < (lhs: ProProduct, rhs: ProProduct) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// `200 {"plan":"pro"|"free","state":"active"|"revoked","expires": RFC 3339 | null}`.
public struct AppStoreEntitlement: Equatable, Sendable {
    public let plan: AccountPlan
    public let state: String
    public let expires: Date?

    public init(plan: AccountPlan, state: String, expires: Date?) {
        self.plan = plan
        self.state = state
        self.expires = expires
    }

    /// `nil` when the body is not the documented shape. Unknown plan values count as Free.
    public static func parse(_ data: Data) -> AppStoreEntitlement? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let plan = object["plan"] as? String,
              let state = object["state"] as? String else { return nil }
        var expires: Date?
        if let text = object["expires"] as? String {
            expires = parseDate(text)
            if expires == nil { return nil }
        } else if object["expires"] != nil, !(object["expires"] is NSNull) {
            return nil
        }
        return AppStoreEntitlement(plan: plan == "pro" ? .pro : .free, state: state, expires: expires)
    }

    static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

/// The account side of a purchase: who is signed in and `appstore-verify`. Implemented by `GoTrueAccountService`
/// (and by `FakeAccountService` in Debug). Errors are `AccountError`.
public protocol AppStoreVerifying: Sendable {
    /// The signed-in account id, used as `appAccountToken`; `nil` when signed out.
    func accountUserId() async -> UUID?
    func verifyAppStoreTransaction(id: UInt64) async throws -> AppStoreEntitlement
}
