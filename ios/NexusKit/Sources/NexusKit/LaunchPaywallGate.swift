import Foundation

/// Whether the Pro offer is shown on a cold launch (owner decisions IOS-LAUNCH-PAYWALL-2).
/// Pure: the caller stores `lastShown` and passes `now`.
public enum LaunchPaywallGate {
    /// Minimum time between two shows.
    public static let minInterval: TimeInterval = 24 * 60 * 60

    /// - Parameters:
    ///   - isPro: the plan is known to be Pro (unknown counts as not Pro).
    ///   - onboardingDone: no first-launch onboarding was shown in this process.
    ///   - openedByDeepLink: this launch came from a pairing or sign-in link.
    ///   - lastShown: when the offer was last shown; `nil` if never.
    public static func shouldShow(isPro: Bool, onboardingDone: Bool, openedByDeepLink: Bool,
                                  lastShown: Date?, now: Date) -> Bool {
        guard !isPro, onboardingDone, !openedByDeepLink else { return false }
        guard let lastShown else { return true }
        // A stored time more than 24 h in the future (clock was wrong) is ignored instead of blocking for good.
        return now.timeIntervalSince(lastShown) >= minInterval || now < lastShown.addingTimeInterval(-minInterval)
    }

    /// Whether an opened link cancels or closes the offer (owner decision IOS-PAYWALL-LINKS).
    /// Only pairing (`nexuspc://pair`) and sign-in (`nexuspc://auth`) links do; `nexuspc://action`
    /// and any other link leave the offer as it is.
    public static func linkDismissesPaywall(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "nexuspc", let host = url.host?.lowercased() else { return false }
        return host == "pair" || host == "auth"
    }
}
