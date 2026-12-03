import Foundation

/// Sign in with Google through Supabase Auth (G-2): a web sign-in in `ASWebAuthenticationSession` (the app) plus
/// PKCE (RFC 7636, S256). No Google SDK. Pure helpers, so the flow is tested without UIKit and can be reused on
/// Android (Custom Tabs). The verifier lives only in memory for one attempt; URLs and codes are never logged.
public enum GoogleSignIn {
    /// Where Supabase sends the browser back. Must be in the Supabase redirect allow list (G-0).
    public static let redirect = "nexuspc://auth-callback"
    /// `callbackURLScheme` for `ASWebAuthenticationSession`.
    public static let callbackScheme = "nexuspc"
    static let callbackHost = "auth-callback"

    /// `<project>/auth/v1/authorize?provider=google&redirect_to=…&code_challenge=…&code_challenge_method=s256`.
    /// Built only from the configured Supabase URL.
    public static func authorizeURL(config: AccountConfig, verifier: String) -> URL {
        let base = config.authBase.appendingPathComponent("authorize")
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.queryItems = [
            URLQueryItem(name: "provider", value: "google"),
            URLQueryItem(name: "redirect_to", value: redirect),
            URLQueryItem(name: "code_challenge", value: PKCE.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "s256"),
        ]
        return components.url ?? base
    }

    /// What came back to `nexuspc://auth-callback`.
    public enum Callback: Equatable, Sendable {
        /// The PKCE authorization code (useless without the verifier).
        case code(String)
        /// Supabase or Google reported an error (`error`, `error_description`, query or fragment).
        /// `description` is server text: for diagnostics in tests only, never shown to the user.
        case error(code: String?, description: String?)
        /// Not our callback (other scheme or host) or no usable code.
        case invalid

        /// `access_denied`: the user declined on the Google page — treated as a cancel.
        public var isAccessDenied: Bool {
            if case let .error(code, _) = self { return code == "access_denied" }
            return false
        }
    }

    public static func parseCallback(_ url: URL) -> Callback {
        guard url.scheme?.lowercased() == callbackScheme, url.host?.lowercased() == callbackHost,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return .invalid }
        let items = components.queryItems ?? []
        let fragmentItems = components.fragment.flatMap { fragment -> [URLQueryItem]? in
            var parsed = URLComponents()
            parsed.percentEncodedQuery = fragment
            return parsed.queryItems
        } ?? []
        let all = items + fragmentItems
        if all.contains(where: { $0.name == "error" || $0.name == "error_code" }) {
            let code = all.first { $0.name == "error" }?.value ?? all.first { $0.name == "error_code" }?.value
            let description = all.first { $0.name == "error_description" }?.value
            return .error(code: code, description: description)
        }
        let codes = items.filter { $0.name == "code" }.compactMap(\.value)
        guard codes.count == 1, AuthLink.isPlausibleCode(codes[0]) else { return .invalid }
        return .code(codes[0])
    }
}
