/// Account state as far as the first-launch barrier cares (docs/design/navigation.md §4, E6-NAV-2).
public enum AccountPresence: Equatable, Sendable {
    case signedIn, signedOut, unknownOffline, unknownError, loading
}

public enum OnboardingStep: Equatable, Sendable, CaseIterable {
    case intro, account, install, pair
}

/// First-launch barrier. Pure logic, no UI.
public enum OnboardingGate {
    /// The barrier applies only with a real account server (`isLive`) and no paired PC:
    /// a paired PC keeps working even if the sign-in expired or the phone is offline.
    public static func needsOnboarding(isLive: Bool, hasPairedPC: Bool, account: AccountPresence) -> Bool {
        isLive && !hasPairedPC && account != .signedIn
    }

    /// The step after `step`; `nil` means show the tabs.
    public static func next(after step: OnboardingStep, hasPairedPC: Bool) -> OnboardingStep? {
        switch step {
        case .intro: .account
        case .account: hasPairedPC ? nil : .install
        case .install: .pair
        case .pair: nil
        }
    }
}
