import XCTest
@testable import NexusKit

/// A8a: `account_events` parsing, kind filter, "new" rules and the local "seen" mark.
final class AccountEventsTests: XCTestCase {
    private func parse(_ json: String) throws -> [AccountEvent] {
        try AccountEvent.parseList(Data(json.utf8))
    }

    private func event(_ id: String, _ iso: String) -> AccountEvent {
        AccountEvent(id: id, kind: .pcRebound, pcDisplayName: "PC", createdAt: PcLoginRequest.parseDate(iso)!)
    }

    private var defaults: UserDefaults!
    private let suite = "AccountEventsTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = nil
        super.tearDown()
    }

    // MARK: Parsing

    func testEmpty() throws {
        XCTAssertEqual(try parse("[]"), [])
    }

    func testOneRebound() throws {
        let list = try parse(#"[{"id":1,"kind":"pc.rebound","pc_display_name":"GAMING-PC","created_at":"2026-11-28T14:02:03.123456+00:00"}]"#)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].id, "1")
        XCTAssertEqual(list[0].kind, .pcRebound)
        XCTAssertEqual(list[0].shownName, "GAMING-PC")
        XCTAssertEqual(list[0].createdAt.timeIntervalSince1970, 1_795_874_523.123, accuracy: 0.001)
    }

    func testUnknownKindsAreDroppedAndOrderIsNewestFirst() throws {
        let list = try parse("""
        [{"id":"a","kind":"pc.renamed","pc_display_name":"X","created_at":"2026-11-30T10:00:00Z"},
         {"id":"b","kind":"pc.rebound","pc_display_name":"OLD","created_at":"2026-11-20T10:00:00Z"},
         {"id":"c","kind":"PC.REBOUND","pc_display_name":"X","created_at":"2026-11-29T10:00:00Z"},
         {"id":"d","kind":"pc.rebound","pc_display_name":"NEW","created_at":"2026-11-25T10:00:00Z","extra":true},
         {"id":"e","kind":"pc.rebound","pc_display_name":"BAD","created_at":"yesterday"},
         {"kind":"pc.rebound","pc_display_name":"NOID","created_at":"2026-11-25T10:00:00Z"}]
        """)
        XCTAssertEqual(list.map(\.id), ["d", "b"])
    }

    func testNotAnArrayIsBadRequest() {
        XCTAssertThrowsError(try parse(#"{"id":1}"#)) { XCTAssertEqual($0 as? AccountError, .badRequest) }
        XCTAssertThrowsError(try parse("not json")) { XCTAssertEqual($0 as? AccountError, .badRequest) }
    }

    func testNamesNullEmptyAndControlCharacters() throws {
        let list = try parse(#"""
        [{"id":1,"kind":"pc.rebound","pc_display_name":null,"created_at":"2026-11-28T10:00:05Z"},
         {"id":2,"kind":"pc.rebound","pc_display_name":"‮​ \n","created_at":"2026-11-28T10:00:04Z"},
         {"id":3,"kind":"pc.rebound","pc_display_name":"GA‮MING\u0007-PC","created_at":"2026-11-28T10:00:03Z"},
         {"id":4,"kind":"pc.rebound","created_at":"2026-11-28T10:00:02Z"},
         {"id":5,"kind":"pc.rebound","pc_display_name":7,"created_at":"2026-11-28T10:00:01Z"}]
        """#)
        XCTAssertEqual(list.map(\.id), ["1", "2", "3", "4"], "a non-string name is unreadable")
        XCTAssertNil(list[0].shownName, "null → titleUnnamed")
        XCTAssertNil(list[1].shownName, "only control/format characters and spaces → titleUnnamed")
        XCTAssertEqual(list[2].shownName, "GAMING-PC")
        XCTAssertNil(list[3].shownName)
    }

    // MARK: New / badge / mark

    func testNewCountWithoutMarkStaleMarkAndEqualMark() {
        let events = [event("3", "2026-11-28T10:00:00Z"), event("2", "2026-11-27T10:00:00Z"), event("1", "2026-11-20T10:00:00Z")]
        XCTAssertEqual(AccountEventsSeen.newCount(events, mark: nil), 3, "no mark → every event is new")
        XCTAssertEqual(AccountEventsSeen.newCount(events, mark: PcLoginRequest.parseDate("2026-11-25T00:00:00Z")), 2)
        XCTAssertEqual(AccountEventsSeen.newCount(events, mark: events[0].createdAt), 0, "equal to max → nothing new")
        XCTAssertEqual(AccountEventsSeen.newCount([], mark: nil), 0)
    }

    func testBadgeText() {
        XCTAssertNil(AccountEventsSeen.badgeText(0))
        XCTAssertEqual(AccountEventsSeen.badgeText(1), "1")
        XCTAssertEqual(AccountEventsSeen.badgeText(9), "9")
        XCTAssertEqual(AccountEventsSeen.badgeText(10), "9+")
        XCTAssertEqual(AccountEventsSeen.badgeText(50), "9+")
    }

    func testUpdatedMark() {
        let events = [event("2", "2026-11-28T10:00:00Z"), event("1", "2026-11-20T10:00:00Z")]
        let max = events[0].createdAt
        XCTAssertEqual(AccountEventsSeen.updatedMark(nil, after: events), max)
        XCTAssertEqual(AccountEventsSeen.updatedMark(events[1].createdAt, after: events), max)
        XCTAssertEqual(AccountEventsSeen.updatedMark(max, after: events), max)
        let later = max.addingTimeInterval(60)
        XCTAssertEqual(AccountEventsSeen.updatedMark(later, after: events), later, "never moves back")
        XCTAssertNil(AccountEventsSeen.updatedMark(nil, after: []))
        XCTAssertEqual(AccountEventsSeen.updatedMark(max, after: []), max)
        XCTAssertEqual(AccountEventsSeen.newCount(events, mark: AccountEventsSeen.updatedMark(nil, after: events)), 0)
    }

    // MARK: Store

    func testStoreKeepsOnlyADatePerAccount() throws {
        let store = AccountEventsSeenStore(defaults: defaults)
        XCTAssertNil(store.mark(for: "user-a"))
        let date = try XCTUnwrap(PcLoginRequest.parseDate("2026-11-28T14:02:03.123456+00:00"))
        store.setMark(date, for: "user-a")
        XCTAssertEqual(store.mark(for: "user-a"), date, "exact round trip: equal mark means nothing new")
        XCTAssertNil(store.mark(for: "user-b"), "keyed by account")
        let stored = defaults.dictionaryRepresentation().filter { $0.key.hasPrefix("account.events.seen.") }
        XCTAssertEqual(stored.count, 1)
        XCTAssertTrue(stored.values.allSatisfy { $0 is Double }, "no names or event ids on disk")
        store.setMark(date, for: "")
        XCTAssertNil(store.mark(for: ""))
    }

    func testClearAllOnSignOut() throws {
        let store = AccountEventsSeenStore(defaults: defaults)
        defaults.set("keep", forKey: "other.setting")
        store.setMark(Date(), for: "user-a")
        store.setMark(Date(), for: "user-b")
        store.clearAll()
        XCTAssertNil(store.mark(for: "user-a"))
        XCTAssertNil(store.mark(for: "user-b"))
        XCTAssertEqual(defaults.string(forKey: "other.setting"), "keep")
    }

    func testStoreKeyHashesSubject() {
        let sub = "3f2b8c1e-user-a"
        let key = AccountEventsSeenStore.key(sub)
        XCTAssertTrue(key.hasPrefix("account.events.seen."))
        XCTAssertFalse(key.contains(sub), "sub itself is never a key")
        XCTAssertEqual(key, AccountEventsSeenStore.key(sub), "deterministic")
        XCTAssertNotEqual(key, AccountEventsSeenStore.key("user-b"))
        let hex = key.dropFirst("account.events.seen.".count)
        XCTAssertEqual(hex.count, 64)
        XCTAssertTrue(hex.allSatisfy { "0123456789abcdef".contains($0) })
        // SHA-256("abc")
        XCTAssertEqual(AccountEventsSeenStore.key("abc"),
                       "account.events.seen.ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testClearAllRemovesHashedAndLegacyKeys() {
        let store = AccountEventsSeenStore(defaults: defaults)
        store.setMark(Date(), for: "user-a")
        defaults.set(1.0, forKey: "account.events.seen.user-legacy")
        defaults.set("keep", forKey: "other.setting")
        store.clearAll()
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("account.events.seen.") }.isEmpty)
        XCTAssertEqual(defaults.string(forKey: "other.setting"), "keep")
    }

    // MARK: Name length (EV-4)

    func testTruncatedForDisplay() {
        XCTAssertEqual(AccountPcName.truncatedForDisplay("Office PC"), "Office PC")
        let exact = String(repeating: "a", count: 64)
        XCTAssertEqual(AccountPcName.truncatedForDisplay(exact), exact)
        let long = String(repeating: "b", count: 200)
        let cut = AccountPcName.truncatedForDisplay(long)
        XCTAssertEqual(cut.unicodeScalars.count, 64)
        XCTAssertTrue(cut.hasSuffix("\u{2026}"))
        XCTAssertEqual(AccountPcName.truncatedForDisplay("abcdef", max: 4), "abc\u{2026}")
        // Cleaning comes first: forbidden scalars do not count.
        let withControls = String(repeating: "\u{202E}", count: 100) + "PC"
        XCTAssertEqual(AccountPcName.truncatedForDisplay(withControls), "PC")
        XCTAssertEqual(AccountPcName.truncatedForDisplay("\u{200B}"), AccountPcName.placeholder)
        let event = AccountEvent(id: "1", kind: .pcRebound, pcDisplayName: long, createdAt: Date())
        XCTAssertEqual(event.shownName?.unicodeScalars.count, 64)
    }

    func testSessionSubject() {
        func session(_ payload: [String: Any]) -> AccountSession {
            let body = Base64URL.encode(try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
            return AccountSession(accessToken: "eyJhbGciOiJIUzI1NiJ9.\(body).sig", refreshToken: "r", expiresAt: Date())
        }
        XCTAssertEqual(session(["aal": "aal1", "sub": "user-a"]).subject, "user-a")
        XCTAssertNil(session(["aal": "aal1"]).subject)
        XCTAssertNil(session(["sub": ""]).subject)
        XCTAssertNil(AccountSession(accessToken: "nope", refreshToken: "r", expiresAt: Date()).subject)
    }
}
