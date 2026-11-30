import Foundation
@testable import NexusKit

/// Answers URLSession requests from a test handler; no network. Records every request (with its body).
final class StubURLProtocol: URLProtocol {
    struct Recorded {
        let method: String
        let url: URL
        let headers: [String: String]
        let body: Data?

        var path: String { url.path }
        var query: [String: String] {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        }
        var json: [String: Any]? {
            body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
    }

    enum Reply {
        case json(Int, Any, headers: [String: String] = [:])
        case failure(URLError.Code)
        /// HTTP redirect to `location` (another host in the PCL-1 tests). URLSession asks the task delegate
        /// whether to follow; if it does, the next request is recorded like any other.
        case redirect(Int, location: String)
    }

    typealias Handler = @Sendable (Recorded) -> Reply

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: Handler?
    nonisolated(unsafe) private static var recorded: [Recorded] = []

    static func install(_ handler: @escaping Handler) {
        lock.lock()
        defer { lock.unlock() }
        self.handler = handler
        recorded = []
    }

    static var requests: [Recorded] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    static func makeSession() -> URLSession {
        let configuration = GoTrueAccountService.sessionConfiguration()
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let item = Recorded(method: request.httpMethod ?? "GET", url: request.url!,
                            headers: request.allHTTPHeaderFields ?? [:], body: Self.body(of: request))
        Self.lock.lock()
        Self.recorded.append(item)
        let handler = Self.handler
        Self.lock.unlock()
        switch handler?(item) ?? .json(500, [String: Any]()) {
        case let .failure(code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case let .redirect(status, location):
            let target = URL(string: location)!
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": location])!
            var next = URLRequest(url: target)
            next.httpMethod = request.httpMethod
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            // Refused redirect: the 3xx itself is the answer.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data())
            client?.urlProtocolDidFinishLoading(self)
        case let .json(status, object, headers):
            var all = headers
            all["Content-Type"] = "application/json"
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: all)!
            // NSNull or a scalar root raises an ObjC exception that `try?` can't catch: empty body instead.
            let data = JSONSerialization.isValidJSONObject(object)
                ? ((try? JSONSerialization.data(withJSONObject: object)) ?? Data()) : Data()
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    /// URLSession moves `httpBody` into a stream before it reaches a protocol.
    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// In-memory `AccountSessionStore` over a dictionary that also holds unrelated items
/// (stand-ins for paired PCs and the device key), to check that sign-out touches only `account.*`.
final class MemoryAccountSessionStore: AccountSessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var items: [String: Data]
    private(set) var sessionWrites = 0

    init(items: [String: Data] = [:]) {
        self.items = items
    }

    func snapshotItems() -> [String: Data] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    func loadSession() -> AccountSession? { load("account.session") }
    func saveSession(_ session: AccountSession) throws {
        lock.lock()
        sessionWrites += 1
        lock.unlock()
        try save(session, "account.session")
    }
    func loadSnapshot() -> CachedAccountSnapshot? { load("account.snapshot") }
    func saveSnapshot(_ snapshot: CachedAccountSnapshot) throws { try save(snapshot, "account.snapshot") }
    func loadPKCE() -> PendingPKCE? { load("account.pkce") }
    func savePKCE(_ pkce: PendingPKCE) throws { try save(pkce, "account.pkce") }
    func clearPKCE() { remove("account.pkce") }
    func clearSession() {
        remove("account.session")
        remove("account.snapshot")
    }

    private func load<T: Decodable>(_ key: String) -> T? {
        lock.lock()
        defer { lock.unlock() }
        return items[key].flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) throws {
        let data = try JSONEncoder().encode(value)
        lock.lock()
        items[key] = data
        lock.unlock()
    }

    private func remove(_ key: String) {
        lock.lock()
        items[key] = nil
        lock.unlock()
    }
}
