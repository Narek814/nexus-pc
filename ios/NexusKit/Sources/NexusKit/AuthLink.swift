import Foundation

/// A link from an account email (E5-3): `nexuspc://auth/confirm?code=…` or `nexuspc://auth/reset?code=…`.
/// `code` is the PKCE authorization code; it is useless without the verifier kept on this iPhone.
/// The URL and the code are never logged.
public struct AuthLink: Equatable, Sendable {
    public let kind: AuthLinkKind
    /// `nil` → the link is expired or broken (`error` / `error_code` from the server, no or bad `code`).
    public let code: String?

    public init(kind: AuthLinkKind, code: String?) {
        self.kind = kind
        self.code = code
    }

    /// `nil` for anything that is not an account email link (other schemes, hosts or paths).
    public init?(url: URL) {
        guard url.scheme?.lowercased() == "nexuspc", url.host?.lowercased() == "auth",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        switch components.path {
        case "/confirm": kind = .confirm
        case "/reset": kind = .reset
        default: return nil
        }
        let items = components.queryItems ?? []
        // The server may also report an error in the fragment ("#error=…").
        let fragmentItems = components.fragment.flatMap { fragment -> [URLQueryItem]? in
            var parsed = URLComponents()
            parsed.percentEncodedQuery = fragment
            return parsed.queryItems
        } ?? []
        let hasError = (items + fragmentItems).contains { $0.name == "error" || $0.name == "error_code" }
        let codes = items.filter { $0.name == "code" }.compactMap(\.value)
        if hasError || codes.count != 1 || !Self.isPlausibleCode(codes[0]) {
            code = nil
        } else {
            code = codes[0]
        }
    }

    /// GoTrue codes are UUIDs; accept only short tokens of unreserved characters.
    static func isPlausibleCode(_ code: String) -> Bool {
        !code.isEmpty && code.count <= 256
            && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}

/// Email-link handling that only the real account service has (not part of `AccountService`).
public protocol AccountLinkHandling: Sendable {
    /// `true` while a verifier for this link kind is kept on this iPhone (at most 1 hour).
    func hasPendingVerifier(for kind: AuthLinkKind) async -> Bool
    /// Exchanges the sign-up confirmation code. Throws `.authRequired` when the link cannot be used here.
    func confirmEmail(code: String) async throws -> SignInResult
}
