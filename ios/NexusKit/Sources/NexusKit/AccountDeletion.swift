import Foundation

/// 200 answer of `delete-account` (docs/BACKEND.md, E7-3): `{}`, `{"apple_revoke":"ok"|"failed"}`,
/// `{"subscription_active":true}`. Unknown fields are ignored; a body that is not an object reads as `{}`.
public struct DeleteAccountResult: Equatable, Sendable {
    /// `apple_revoke: "failed"`: the account is deleted, but the app could not revoke its Apple ID access.
    public let appleRevokeFailed: Bool
    /// `subscription_active: true`: an App Store subscription is still active (deleting does not cancel it).
    public let subscriptionActive: Bool

    public init(appleRevokeFailed: Bool = false, subscriptionActive: Bool = false) {
        self.appleRevokeFailed = appleRevokeFailed
        self.subscriptionActive = subscriptionActive
    }

    public static let plain = DeleteAccountResult()

    public static func parse(_ data: Data) -> DeleteAccountResult {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .plain }
        let revoke = object["apple_revoke"] as? String
        let subscription = (object["subscription_active"] as? NSNumber).map { number in
            CFGetTypeID(number) == CFBooleanGetTypeID() && number.boolValue
        } ?? false
        return DeleteAccountResult(appleRevokeFailed: revoke == "failed", subscriptionActive: subscription)
    }
}

/// What the A9 screen does after an attempt to delete an Sign in with Apple account. Pure, so the screen logic
/// is tested without SwiftUI (and described for Android). The Apple authorization code never appears here.
public enum AppleDeleteOutcome: Equatable, Sendable {
    /// Deleted. Notices to show after deletion (none → the screen closes).
    case deleted(DeleteAccountResult)
    /// Nothing deleted: sign in with Apple again (`reauth.required`, `apple.code_required`, `apple.code_invalid`,
    /// a failed Apple sheet).
    case signInAgain(SignInAgainReason)
    /// Two-step verification on: enter the 6-digit code, then sign in with Apple again (the Apple code is
    /// one-time, so every try is a new Apple sign-in). Nothing deleted.
    case needsTotp
    /// Wrong TOTP code: enter it again, then sign in with Apple again. Nothing deleted.
    case totpInvalid
    /// The user closed the Apple sheet: nothing is shown.
    case cancelled
    case offline
    case rateLimited(retryAfter: Int?)
    /// `.internal`: deletion is safe to repeat, but a new Apple code is needed — so again through Apple.
    case failed
    /// The session ended (`auth.required`): signed out.
    case signedOut

    public enum SignInAgainReason: Equatable, Sendable {
        /// `reauth.required`: the Apple sign-in was not fresh.
        case notFresh
        /// `apple.code_required` / `apple.code_invalid` / Apple sheet failure: the Apple code did not work.
        case codeRejected
        /// The Apple ID used is not the one this account was created with.
        case otherAppleId
    }

    public static func from(_ result: Result<DeleteAccountResult, AccountError>) -> AppleDeleteOutcome {
        switch result {
        case let .success(value): return .deleted(value)
        case let .failure(error):
            switch error {
            case .reauthRequired: return .signInAgain(.notFresh)
            case .appleCodeRequired, .appleCodeInvalid, .appleFailed, .googleFailed, .credentials:
                return .signInAgain(.codeRejected)
            // Also used for Google accounts (G-2): `.otherAppleId` then means another Google account.
            case .appleAccountMismatch, .googleAccountMismatch: return .signInAgain(.otherAppleId)
            case .totpRequired: return .needsTotp
            case .totpInvalid: return .totpInvalid
            case .appleCancelled, .googleCancelled: return .cancelled
            case .offline: return .offline
            case let .rateLimited(retryAfter): return .rateLimited(retryAfter: retryAfter)
            case .authRequired: return .signedOut
            default: return .failed
            }
        }
    }
}
