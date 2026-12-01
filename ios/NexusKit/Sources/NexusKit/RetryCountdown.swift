import Foundation

/// `rate.limited` countdown without timers (the caller sleeps one second between ticks).
/// Starts at `retryAfter` clamped to 1...3600; 30 s when the server sent none.
public struct RetryCountdown: Equatable, Sendable {
    public static let defaultSeconds = 30
    public static let maxSeconds = 3600

    public private(set) var remaining: Int

    public init(retryAfter: Int?) {
        remaining = min(Self.maxSeconds, max(1, retryAfter ?? Self.defaultSeconds))
    }

    public var isRunning: Bool { remaining > 0 }

    /// One second passed. `false` when it was already at 0 (nothing changed).
    @discardableResult
    public mutating func tick() -> Bool {
        guard remaining > 0 else { return false }
        remaining -= 1
        return true
    }
}
