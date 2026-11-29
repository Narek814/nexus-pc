import XCTest
@testable import NexusKit

final class AccountFormsTests: XCTestCase {
    func testNormalizeEmailTrimsAndLowercasesDomainOnly() {
        XCTAssertEqual(AccountForms.normalizeEmail(" A@B.COM "), "A@b.com")
        XCTAssertEqual(AccountForms.normalizeEmail("\nUser.Name@Example.Org\t"), "User.Name@example.org")
        XCTAssertEqual(AccountForms.normalizeEmail("  no-at  "), "no-at")
    }

    func testIsPlausibleEmail() {
        XCTAssertTrue(AccountForms.isPlausibleEmail("a@b.com"))
        XCTAssertFalse(AccountForms.isPlausibleEmail(""))
        XCTAssertFalse(AccountForms.isPlausibleEmail("ab.com"))
        XCTAssertFalse(AccountForms.isPlausibleEmail("a@b@c.com"))
        XCTAssertFalse(AccountForms.isPlausibleEmail("a b@c.com"))
        XCTAssertFalse(AccountForms.isPlausibleEmail("a@bcom"))
        XCTAssertFalse(AccountForms.isPlausibleEmail("@b.com"))
        XCTAssertFalse(AccountForms.isPlausibleEmail("a@"))
        XCTAssertFalse(AccountForms.isPlausibleEmail("a@.com"))
    }

    func testPasswordProblem() {
        XCTAssertEqual(AccountForms.passwordProblem("1234567"), .tooShort)
        XCTAssertNil(AccountForms.passwordProblem("12345678"))
        XCTAssertEqual(AccountForms.passwordProblem(""), .tooShort)
        // Counted in characters: 8 Cyrillic letters (16 bytes in UTF-8) and 8 emoji are enough, 7 are not.
        XCTAssertNil(AccountForms.passwordProblem("\u{043F}\u{0430}\u{0440}\u{043E}\u{043B}\u{044C}\u{0438}\u{043A}"))
        XCTAssertNil(AccountForms.passwordProblem(String(repeating: "\u{1F600}", count: 8)))
        XCTAssertEqual(AccountForms.passwordProblem(String(repeating: "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}", count: 7)), .tooShort)
    }

    func testPasswordsMatch() {
        XCTAssertTrue(AccountForms.passwordsMatch("secret-123", "secret-123"))
        XCTAssertFalse(AccountForms.passwordsMatch("secret-123", "secret-124"))
        XCTAssertFalse(AccountForms.passwordsMatch("Secret", "secret"))
    }

    func testNormalizeTotp() {
        XCTAssertEqual(AccountForms.normalizeTotp("123 456"), "123456")
        XCTAssertEqual(AccountForms.normalizeTotp("123-456"), "123456")
        XCTAssertNil(AccountForms.normalizeTotp("12345"))
        XCTAssertNil(AccountForms.normalizeTotp("1234567"))
        XCTAssertNil(AccountForms.normalizeTotp(""))
        // Non-ASCII digits are not accepted.
        XCTAssertNil(AccountForms.normalizeTotp("\u{0661}\u{0662}\u{0663}\u{0664}\u{0665}\u{0666}"))
        XCTAssertEqual(AccountForms.totpDigits("12a34 5678"), "123456")
    }

    func testIsFilled() {
        XCTAssertFalse(AccountForms.isFilled("", "x"))
        XCTAssertFalse(AccountForms.isFilled("  ", "x"))
        XCTAssertTrue(AccountForms.isFilled("a", "x"))
    }

    func testGroupedSecretAndCountdown() {
        XCTAssertEqual(AccountForms.groupedSecret("JBSWY3DPEHPK3PXP"), "JBSW Y3DP EHPK 3PXP")
        XCTAssertEqual(AccountForms.groupedSecret("ABCDEF"), "ABCD EF")
        XCTAssertEqual(AccountForms.countdownText(seconds: 59), "0:59")
        XCTAssertEqual(AccountForms.countdownText(seconds: 60), "1:00")
        XCTAssertEqual(AccountForms.countdownText(seconds: 5), "0:05")
        XCTAssertEqual(AccountForms.countdownText(seconds: -3), "0:00")
    }

    func testPlanFromEntitlementState() {
        XCTAssertEqual(AccountPlan(entitlementState: "active"), .pro)
        XCTAssertEqual(AccountPlan(entitlementState: "grace"), .pro)
        XCTAssertEqual(AccountPlan(entitlementState: "expired"), .free)
        XCTAssertEqual(AccountPlan(entitlementState: "revoked"), .free)
        XCTAssertEqual(AccountPlan(entitlementState: "none"), .free)
        XCTAssertEqual(AccountPlan(entitlementState: "zzz"), .free)
    }

    func testAppleNonce() {
        let a = AppleSignInNonce.random(), b = AppleSignInNonce.random()
        XCTAssertEqual(a.raw.count, 32)
        XCTAssertNotEqual(a.raw, b.raw)
        XCTAssertEqual(AppleSignInNonce.sha256Hex("abc"),
                       "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(a.hashed.count, 64)
    }
}
