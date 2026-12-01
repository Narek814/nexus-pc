import CryptoKit
import Foundation

/// Form rules for the account screens (docs/design/ios-account.md, 2.2–2.7). Pure functions, unit-tested.
public enum AccountForms {
    public static let minimumPasswordLength = 8
    public static let totpLength = 6
    /// A2: "Send Email Again" is disabled for this long after a tap.
    public static let resendCooldownSeconds = 60

    public enum PasswordProblem: Equatable, Sendable {
        case tooShort
    }

    /// Trims whitespace and lowercases the domain. The local part is kept as typed.
    public static func normalizeEmail(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let at = trimmed.lastIndex(of: "@") else { return trimmed }
        let local = String(trimmed[..<at])
        let domain = String(trimmed[trimmed.index(after: at)...])
        return local + "@" + domain.lowercased()
    }

    /// Shape check only: one "@", non-empty parts, a dot inside the domain, no whitespace.
    public static func isPlausibleEmail(_ email: String) -> Bool {
        guard !email.isEmpty,
              !email.contains(where: { $0.isWhitespace }) else { return false }
        let parts = email.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let local = parts[0], domain = parts[1]
        guard !local.isEmpty, !domain.isEmpty, domain.contains(".") else { return false }
        return !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }

    /// Same rule as the hint "At least 8 characters": counted in characters, not bytes.
    public static func passwordProblem(_ password: String) -> PasswordProblem? {
        password.count < minimumPasswordLength ? .tooShort : nil
    }

    public static func passwordsMatch(_ password: String, _ repeated: String) -> Bool {
        password == repeated
    }

    /// Keeps ASCII digits; returns the code only when exactly 6 digits remain.
    public static func normalizeTotp(_ raw: String) -> String? {
        let digits = String(raw.filter { $0.isASCII && $0.isNumber })
        return digits.count == totpLength ? digits : nil
    }

    /// ASCII digits of the input, at most 6 (for the code field while typing).
    public static func totpDigits(_ raw: String) -> String {
        String(raw.filter { $0.isASCII && $0.isNumber }.prefix(totpLength))
    }

    /// Submit buttons stay disabled while any required field is empty (table 2.2).
    public static func isFilled(_ fields: String...) -> Bool {
        fields.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// TOTP key in groups of 4 for reading ("JBSW Y3DP …").
    public static func groupedSecret(_ secret: String) -> String {
        var groups: [String] = []
        var current = ""
        for character in secret where !character.isWhitespace {
            current.append(character)
            if current.count == 4 {
                groups.append(current)
                current = ""
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups.joined(separator: " ")
    }

    /// "m:ss" for the resend countdown (A2: "You can resend in 0:59").
    public static func countdownText(seconds: Int) -> String {
        let value = max(0, seconds)
        let rest = value % 60
        return "\(value / 60):" + (rest < 10 ? "0\(rest)" : "\(rest)")
    }
}

/// Nonce for Sign in with Apple: the raw value goes to the account server, its SHA-256 to Apple.
public struct AppleSignInNonce: Sendable {
    public let raw: String
    public var hashed: String { Self.sha256Hex(raw) }

    public init(raw: String) {
        self.raw = raw
    }

    public static func random(length: Int = 32) -> AppleSignInNonce {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        var generator = SystemRandomNumberGenerator()
        let raw = String((0..<max(16, length)).map { _ in charset.randomElement(using: &generator)! })
        return AppleSignInNonce(raw: raw)
    }

    public static func sha256Hex(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
