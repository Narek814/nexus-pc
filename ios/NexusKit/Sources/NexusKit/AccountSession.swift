import CryptoKit
import Foundation

// Account session, its storage and PKCE (E5-3). Only `GoTrueAccountService` reads tokens; screens never do.

/// A signed-in account session. Stored only through `AccountSessionStore` (Keychain in the app).
public struct AccountSession: Codable, Equatable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date

    public init(accessToken: String, refreshToken: String, expiresAt: Date) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    /// The `aal` claim of the access token ("aal1" / "aal2"); `nil` if it cannot be read.
    /// The token is not verified here: the server does that on every call.
    public var assuranceLevel: String? {
        let parts = accessToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let data = Base64URL.decode(String(parts[1])),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["aal"] as? String
    }

    /// The `sub` claim (account user id); `nil` if it cannot be read. Used only as a local key (A8a "seen" mark).
    public var subject: String? {
        let parts = accessToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let data = Base64URL.decode(String(parts[1])),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sub = object["sub"] as? String, !sub.isEmpty else { return nil }
        return sub
    }

}

extension AccountSession: CustomStringConvertible, CustomDebugStringConvertible {
    /// So a session never ends up in a log by accident.
    public var description: String { "AccountSession(redacted)" }
    public var debugDescription: String { description }
}

/// Last account data shown on A5, kept for the offline state.
public struct CachedAccountSnapshot: Codable, Equatable, Sendable {
    public let email: String
    public let signInMethod: String
    public let plan: String
    public let totpEnabled: Bool
    public let fetchedAt: Date

    public init(_ snapshot: AccountSnapshot) {
        email = snapshot.email
        signInMethod = snapshot.signInMethod.rawValue
        plan = snapshot.plan.rawValue
        totpEnabled = snapshot.totpEnabled
        fetchedAt = snapshot.fetchedAt
    }

    public var snapshot: AccountSnapshot {
        AccountSnapshot(email: email, signInMethod: SignInMethod(rawValue: signInMethod) ?? .password,
                        plan: AccountPlan(rawValue: plan) ?? .free, totpEnabled: totpEnabled, fetchedAt: fetchedAt)
    }
}

/// Which email link a PKCE verifier belongs to.
public enum AuthLinkKind: String, Codable, Equatable, Sendable {
    /// Sign-up confirmation (`nexuspc://auth/confirm`).
    case confirm
    /// Password reset (`nexuspc://auth/reset`).
    case reset
}

/// PKCE verifiers waiting for an email link, one per link kind. Dropped after the exchange or after 1 hour.
public struct PendingPKCE: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let verifier: String
        public let createdAt: Date

        public init(verifier: String, createdAt: Date) {
            self.verifier = verifier
            self.createdAt = createdAt
        }
    }

    public var confirm: Entry?
    public var reset: Entry?

    public init(confirm: Entry? = nil, reset: Entry? = nil) {
        self.confirm = confirm
        self.reset = reset
    }

    public subscript(kind: AuthLinkKind) -> Entry? {
        get { kind == .confirm ? confirm : reset }
        set {
            switch kind {
            case .confirm: confirm = newValue
            case .reset: reset = newValue
            }
        }
    }

    public var isEmpty: Bool { confirm == nil && reset == nil }
}

/// Storage of the account session, the cached A5 snapshot and PKCE verifiers.
/// The app keeps them in the Keychain under `account.*` only; paired PCs and the device key are elsewhere
/// and are never touched by an implementation of this protocol.
public protocol AccountSessionStore: Sendable {
    func loadSession() -> AccountSession?
    func saveSession(_ session: AccountSession) throws
    func loadSnapshot() -> CachedAccountSnapshot?
    func saveSnapshot(_ snapshot: CachedAccountSnapshot) throws
    func loadPKCE() -> PendingPKCE?
    func savePKCE(_ pkce: PendingPKCE) throws
    func clearPKCE()
    /// Session and snapshot (sign-out). PKCE verifiers stay: an email link may still be on its way.
    func clearSession()
}

/// PKCE (RFC 7636) with the S256 method.
public enum PKCE {
    /// 32 random bytes, base64url without padding: 43 characters from the unreserved set.
    public static func makeVerifier() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Base64URL.encode(Data(bytes))
    }

    /// base64url(SHA256(verifier)) without "=".
    public static func challenge(for verifier: String) -> String {
        Base64URL.encode(Data(SHA256.hash(data: Data(verifier.utf8))))
    }
}

enum Base64URL {
    static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func decode(_ text: String) -> Data? {
        var base64 = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: base64)
    }
}
