import Foundation

/// Ads decisions (ADS-1, owner 2026-12-14). Pure: the app maps account and SDK state in, `AdsService` acts
/// on the result (interstitials since the owner decision of 2026-12-25; the banner is gone).
/// Pro never sees ads, consent forms or the ATT prompt.
public enum AdsGate {
    /// What the app knows about the plan for ads purposes.
    public enum Plan: Equatable, Sendable {
        /// Still loading: no ad request and no consent prompt yet.
        case unknown
        case free
        case pro
    }

    /// Plan for ads. Owner decision 2026-12-14: Pro comes ONLY from the account (server plan); a local
    /// StoreKit entitlement does not remove ads. No account feature or no account → Free; loading → unknown.
    public static func plan(isLive: Bool, hasAccount: Bool, serverPro: Bool, isLoading: Bool) -> Plan {
        guard isLive, hasAccount else { return .free }
        if serverPro { return .pro }
        if isLoading { return .unknown }
        return .free
    }

    /// Both IDs (app and interstitial unit) are present: a non-empty value that is not an unexpanded
    /// `$(…)` build setting.
    public static func idsConfigured(appID: String?, interstitialID: String?) -> Bool {
        isValid(appID) && isValid(interstitialID)
    }

    /// Whether `AdsService` may start the consent → ATT → SDK sequence at all.
    public static func shouldStartSDK(plan: Plan, idsConfigured: Bool) -> Bool {
        idsConfigured && plan == .free
    }

    /// Whether an interstitial may be loaded or presented at all (plan and SDK); pacing is
    /// `InterstitialPacing`. `sdkReady` means consent allows ads and the SDK has started.
    /// Pro and unknown plans: never (owner decision IOS-PRO-NOADS).
    public static func mayPresentInterstitial(plan: Plan, idsConfigured: Bool, sdkReady: Bool) -> Bool {
        plan == .free && idsConfigured && sdkReady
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
