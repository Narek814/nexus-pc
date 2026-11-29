import Foundation
import NexusKit

/// Account session storage in the Keychain (E5-3), on top of `KeychainStore` (this device only, after first
/// unlock, never synced). Uses only the `account.*` items; paired PCs, the device key and every other
/// Keychain item are never read or changed here.
struct KeychainAccountSessionStore: AccountSessionStore {
    static let sessionAccount = "account.session"
    static let snapshotAccount = "account.snapshot"
    static let pkceAccount = "account.pkce"

    init() {}

    func loadSession() -> AccountSession? { load(AccountSession.self, Self.sessionAccount) }

    func saveSession(_ session: AccountSession) throws { try save(session, Self.sessionAccount) }

    func loadSnapshot() -> CachedAccountSnapshot? { load(CachedAccountSnapshot.self, Self.snapshotAccount) }

    func saveSnapshot(_ snapshot: CachedAccountSnapshot) throws { try save(snapshot, Self.snapshotAccount) }

    func loadPKCE() -> PendingPKCE? { load(PendingPKCE.self, Self.pkceAccount) }

    func savePKCE(_ pkce: PendingPKCE) throws { try save(pkce, Self.pkceAccount) }

    func clearPKCE() { KeychainStore.delete(account: Self.pkceAccount) }

    func clearSession() {
        KeychainStore.delete(account: Self.sessionAccount)
        KeychainStore.delete(account: Self.snapshotAccount)
    }

    private func load<T: Decodable>(_ type: T.Type, _ account: String) -> T? {
        guard let data = KeychainStore.load(account: account) else { return nil }
        guard let value = try? JSONDecoder().decode(type, from: data) else {
            // Unreadable (older format): drop it rather than keep a broken session.
            KeychainStore.delete(account: account)
            return nil
        }
        return value
    }

    private func save<T: Encodable>(_ value: T, _ account: String) throws {
        try KeychainStore.save(JSONEncoder().encode(value), account: account)
    }
}
