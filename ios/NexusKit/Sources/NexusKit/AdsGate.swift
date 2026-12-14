import Foundation

/// Ads decisions (ADS-1, owner 2026-12-14). Pure: the app maps account and SDK state in, the view and
/// `AdsService` act on the result. Pro never sees ads, consent forms or the ATT prompt.
public enum AdsGate {
    /// What the app knows about the plan for ads purposes.
    public enum Plan: Equatable, Sendable {
        /// Still loading: no ad request and no consent prompt yet.
        case unknown
        case free
        case pro
    }

    /// What the banner slot shows.
    public enum Slot: Equatable, Sendable {
        /// Nothing, no space (Pro).
        case hidden
        /// Empty reserved slot, no ad request (plan unknown, SDK not ready, no IDs, load error).
        case empty
        /// Load a real banner.
        case banner
    }

    /// Plan for ads. `localPro`: a verified, unrevoked, unexpired StoreKit entitlement to a Pro product
    /// on this device (`nil` = still being checked). Local Pro counts even without an account or when the
    /// account feature is off; server Pro counts when live with an account; anything still loading → unknown.
    public static func plan(isLive: Bool, hasAccount: Bool, serverPro: Bool, isLoading: Bool, localPro: Bool?) -> Plan {
        if localPro == true { return .pro }
        if isLive, hasAccount, serverPro { return .pro }
        guard localPro != nil else { return .unknown }
        if isLive, hasAccount, isLoading { return .unknown }
        return .free
    }

    /// Whether current StoreKit entitlements (`Transaction.currentEntitlements`, which already omits expired
    /// subscriptions) contain a verified, unrevoked Pro product.
    public static func hasLocalPro(_ entitlements: [StoreTransactionResult]) -> Bool {
        entitlements.contains { result in
            guard case let .verified(transaction) = result else { return false }
            return !transaction.isRevoked && transaction.product != nil
        }
    }

    /// Both IDs are present (a non-empty value that is not an unexpanded `$(…)` build setting).
    public static func idsConfigured(appID: String?, bannerID: String?) -> Bool {
        isValid(appID) && isValid(bannerID)
    }

    /// Whether `AdsService` may start the consent → ATT → SDK sequence at all.
    public static func shouldStartSDK(plan: Plan, idsConfigured: Bool) -> Bool {
        idsConfigured && plan == .free
    }

    /// Banner decision. `sdkReady` means consent allows ads and the SDK has started.
    public static func slot(plan: Plan, idsConfigured: Bool, sdkReady: Bool, loadFailed: Bool) -> Slot {
        switch plan {
        case .pro: return .hidden
        case .unknown: return .empty
        case .free:
            return idsConfigured && sdkReady && !loadFailed ? .banner : .empty
        }
    }

    /// "Privacy options" row in Settings: only when UMP requires it and the user is not Pro.
    public static func showsPrivacyOptions(plan: Plan, idsConfigured: Bool, privacyOptionsRequired: Bool) -> Bool {
        idsConfigured && plan != .pro && privacyOptionsRequired
    }

    private static func isValid(_ value: String?) -> Bool {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return false }
        return !value.hasPrefix("$(")
    }
}
