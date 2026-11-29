import Foundation

/// Where the account server is (E5-3). Both values come from Info.plist (`NexusAccountURL`,
/// `NexusAccountAnonKey`, filled from the build settings `NEXUS_ACCOUNT_URL` / `NEXUS_ACCOUNT_ANON_KEY`).
/// The repository keeps them empty; any empty or malformed value means "no account server".
/// The anon key is public by design (row-level security protects the data), but it is still not logged.
public struct AccountConfig: Equatable, Sendable {
    public static let urlKey = "NexusAccountURL"
    public static let anonKeyKey = "NexusAccountAnonKey"

    /// Project URL: https, host only (no path, query or fragment).
    public let projectURL: URL
    public let anonKey: String

    public init?(url: String?, anonKey: String?) {
        guard let rawURL = url?.trimmingCharacters(in: .whitespacesAndNewlines), !rawURL.isEmpty,
              let key = anonKey?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty,
              // An unexpanded build setting ("$(NEXUS_ACCOUNT_ANON_KEY)") is not a key.
              !key.contains("$("), !key.contains(where: { $0.isWhitespace }),
              let components = URLComponents(string: rawURL),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.path.isEmpty || components.path == "/",
              components.query == nil, components.fragment == nil else {
            return nil
        }
        var clean = URLComponents()
        clean.scheme = "https"
        clean.host = host
        clean.port = components.port
        guard let projectURL = clean.url else { return nil }
        self.projectURL = projectURL
        self.anonKey = key
    }

    /// Reads the two Info.plist values (`Bundle.main.infoDictionary` in the app).
    public init?(infoDictionary: [String: Any]?) {
        self.init(url: infoDictionary?[Self.urlKey] as? String, anonKey: infoDictionary?[Self.anonKeyKey] as? String)
    }

    /// `{URL}/auth/v1`
    var authBase: URL { projectURL.appendingPathComponent("auth").appendingPathComponent("v1") }
    /// `{URL}/rest/v1`
    var restBase: URL { projectURL.appendingPathComponent("rest").appendingPathComponent("v1") }
}
