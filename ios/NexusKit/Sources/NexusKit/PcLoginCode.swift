import Foundation

/// The 8-character code a PC shows to sign in to the account (docs/API.md, pc-login-*; A7).
/// Alphabet without 0, O, 1, I, L. The `XXXX-XXXX` dash is visual only: the server gets 8 bare characters.
public enum PcLoginCode {
    public static let alphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"
    public static let length = 8

    private static let allowed = Set(alphabet)
    /// Spaces (incl. no-break) and dashes (ASCII, U+2010–U+2015, U+2212) that a pasted code may carry.
    private static let separators: Set<Character> = [
        " ", "\u{00A0}", "\u{202F}", "\u{2007}", "\t",
        "-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2015}", "\u{2212}",
    ]

    /// Exactly 8 alphabet characters after upper-casing and dropping separators, else `nil`.
    public static func normalize(_ input: String) -> String? {
        let cleaned = input.uppercased().filter { !separators.contains($0) && !$0.isNewline }
        guard cleaned.count == length, cleaned.allSatisfy({ allowed.contains($0) }) else { return nil }
        return cleaned
    }

    /// For the input field: upper-cases, drops every character outside the alphabet, keeps at most 8.
    public static func filter(_ input: String) -> String {
        String(input.uppercased().filter { allowed.contains($0) }.prefix(length))
    }

    /// Display form `XXXX-XXXX` (visual only).
    public static func display(_ code: String) -> String {
        guard code.count > 4 else { return code }
        return "\(code.prefix(4))-\(code.dropFirst(4))"
    }
}

/// A7 steps without UI (ios-account.md 2.8). Approve is reachable only from `confirm`, after a successful
/// describe of the same normalized code; any change of the code returns to `enterCode`.
public struct PcLoginFlow: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case enterCode
        case check(PcLoginRequest)
        case confirm(PcLoginRequest)
        case done(displayName: String)
        case notMine
    }

    public private(set) var step: Step = .enterCode
    /// Field contents: alphabet characters only, at most 8 (no dash).
    public private(set) var code = ""
    private var describedCode: String?
    /// Last failure shown on screen. Cleared when the code changes, on restart, retry, a step change or a new request.
    public private(set) var error: AccountError?

    public init() {}

    /// Typing or pasting. Outside step 0 the code is fixed (the field is not shown).
    public mutating func setCode(_ input: String) {
        guard step == .enterCode else { return }
        let filtered = PcLoginCode.filter(input)
        if filtered != code { error = nil }
        code = filtered
        describedCode = nil
    }

    /// "Try Again" or a new request starts: the old error goes away.
    public mutating func retry() {
        error = nil
    }

    public mutating func clearError() {
        error = nil
    }

    /// The code to describe, when step 0 has a complete code.
    public var codeForDescribe: String? {
        step == .enterCode ? PcLoginCode.normalize(code) : nil
    }

    /// Describe answered for `describedCode`; ignored if the field changed meanwhile.
    public mutating func described(_ request: PcLoginRequest, for sentCode: String) {
        guard step == .enterCode, PcLoginCode.normalize(code) == sentCode else { return }
        describedCode = sentCode
        step = .check(request)
    }

    /// "Continue" on step 1.
    public mutating func continueToConfirm() {
        guard case let .check(request) = step else { return }
        step = .confirm(request)
    }

    /// Only on step 2 and only for the code that was described.
    public var codeForApprove: String? {
        guard case .confirm = step, let describedCode, PcLoginCode.normalize(code) == describedCode else { return nil }
        return describedCode
    }

    public mutating func approved(for sentCode: String) {
        guard case let .confirm(request) = step, describedCode == sentCode else { return }
        step = .done(displayName: request.displayName)
        describedCode = nil
    }

    public mutating func notMine() {
        guard case .check = step else { return }
        step = .notMine
        code = ""
        describedCode = nil
    }

    /// Applies a failed request: `codeInvalid` clears the field and returns to step 0; `authRequired`
    /// returns to step 0 (sign-in comes next); everything else, `pcsLimit` included, keeps step and code.
    public mutating func failed(_ error: AccountError) {
        switch error {
        case .codeInvalid:
            restart()
        case .authRequired:
            step = .enterCode
            describedCode = nil
        default:
            break
        }
        self.error = error
    }

    public mutating func restart() {
        step = .enterCode
        code = ""
        describedCode = nil
        error = nil
    }
}

/// Answer of `pc-login-describe`: only what step 1 shows, plus the rebind flag for step 2.
public struct PcLoginRequest: Equatable, Sendable {
    public let displayName: String
    public let requestedAt: Date
    /// `true`/`false` from a JSON bool; missing or not a bool → `nil` (treated like `true` on screen).
    public let rebind: Bool?

    public init(displayName: String, requestedAt: Date, rebind: Bool?) {
        self.displayName = displayName
        self.requestedAt = requestedAt
        self.rebind = rebind
    }

    /// Whether step 2 shows the rebind warning (ios-account.md 2.8): everything except an explicit `false`.
    public var showsRebindWarning: Bool { rebind != false }

    /// The name for the screen (PCL-2, `AccountPcName.sanitizedForDisplay`).
    public var shownName: String { AccountPcName.sanitizedForDisplay(displayName) }

    /// Parses the describe body. Unknown fields are ignored; a bad date or empty name → `.badRequest`.
    public static func parse(_ data: Data) throws -> PcLoginRequest {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AccountError.badRequest
        }
        guard let name = object["displayName"] as? String,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let raw = object["requestedAt"] as? String,
              let date = parseDate(raw) else {
            throw AccountError.badRequest
        }
        // JSONSerialization gives NSNumber for bools and numbers alike: accept only a real JSON bool.
        var rebind: Bool?
        if let number = object["rebind"] as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            rebind = number.boolValue
        }
        return PcLoginRequest(displayName: name, requestedAt: date, rebind: rebind)
    }

    /// RFC 3339 with or without fractional seconds.
    static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: value) { return date }
        // Server timestamps may carry more than 3 fraction digits (e.g. 6 from Postgres).
        guard let dot = value.firstIndex(of: "."), value[..<dot].contains("T") else { return nil }
        let digits = value[value.index(after: dot)...].prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, let fraction = Double("0." + digits) else { return nil }
        let rest = value[value.index(after: dot)...].dropFirst(digits.count)
        guard let base = plain.date(from: String(value[..<dot]) + rest) else { return nil }
        return base.addingTimeInterval(fraction)
    }
}
