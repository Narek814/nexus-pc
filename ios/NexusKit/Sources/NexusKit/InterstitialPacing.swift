import Foundation

/// When the Free plan may show an interstitial ad (owner decision 2026-12-25, replaces the banner).
/// Pure and in memory only: the app records completed user actions and asks for a decision; time is
/// passed in so tests control it. Plan and SDK state are decided elsewhere (`AdsGate`).
///
/// Rules: one ad per `actionsPerAd` completed actions, at most once per `minInterval`, never in the first
/// `launchGrace` after launch, never while a blocking context is on screen. A refused decision does not
/// reset the counter: the ad waits for the next suitable action.
public struct InterstitialPacing: Equatable, Sendable {
    /// Why an ad is or is not shown now.
    public enum Decision: Equatable, Sendable {
        case show
        /// Fewer than `actionsPerAd` actions since the last ad.
        case notEnoughActions
        /// Still inside `launchGrace` after launch.
        case launchGrace
        /// Less than `minInterval` since the last ad.
        case tooSoon
        /// Touchpad, keyboard, screen, file transfer, a sheet or dialog, pairing, or the app is not active.
        case blocked
    }

    public static let defaultActionsPerAd = 5
    public static let defaultMinInterval: TimeInterval = 180
    public static let defaultLaunchGrace: TimeInterval = 60

    public let actionsPerAd: Int
    public let minInterval: TimeInterval
    public let launchGrace: TimeInterval
    public let launchedAt: Date
    /// Completed actions since launch or since the last shown ad.
    public private(set) var actionCount = 0
    public private(set) var lastShownAt: Date?

    public init(launchedAt: Date,
                actionsPerAd: Int = InterstitialPacing.defaultActionsPerAd,
                minInterval: TimeInterval = InterstitialPacing.defaultMinInterval,
                launchGrace: TimeInterval = InterstitialPacing.defaultLaunchGrace) {
        self.launchedAt = launchedAt
        self.actionsPerAd = max(1, actionsPerAd)
        self.minInterval = minInterval
        self.launchGrace = launchGrace
    }

    /// One user action completed successfully (the agent answered).
    public mutating func recordAction() {
        actionCount += 1
    }

    /// Whether an ad may be shown now. Does not change the state.
    public func decision(now: Date, blocked: Bool) -> Decision {
        if actionCount < actionsPerAd { return .notEnoughActions }
        if now.timeIntervalSince(launchedAt) < launchGrace { return .launchGrace }
        if let lastShownAt, now.timeIntervalSince(lastShownAt) < minInterval { return .tooSoon }
        if blocked { return .blocked }
        return .show
    }

    /// An ad was presented: the counter starts again and the interval runs from `now`.
    public mutating func didShow(at now: Date) {
        actionCount = 0
        lastShownAt = now
    }

    /// Pause before the next automatic load attempt after `failures` consecutive load errors;
    /// `nil` means stop retrying automatically (the next user action may try again).
    public static func retryDelay(afterFailures failures: Int) -> TimeInterval? {
        guard failures >= 1, failures <= 4 else { return nil }
        return min(30 * pow(2, Double(failures - 1)), 600)
    }
}
