import XCTest
@testable import NexusKit

final class AuthLinkTests: XCTestCase {
    private func link(_ text: String) -> AuthLink? {
        AuthLink(url: URL(string: text)!)
    }

    func testConfirmAndResetWithCode() {
        XCTAssertEqual(link("nexuspc://auth/confirm?code=8f2c1e9a-0000-4000-8000-000000000001"),
                       AuthLink(kind: .confirm, code: "8f2c1e9a-0000-4000-8000-000000000001"))
        XCTAssertEqual(link("nexuspc://auth/reset?code=abc_DEF-123"), AuthLink(kind: .reset, code: "abc_DEF-123"))
    }

    func testErrorInLinkMeansExpired() {
        XCTAssertEqual(link("nexuspc://auth/confirm?error=access_denied&error_code=otp_expired&error_description=x"),
                       AuthLink(kind: .confirm, code: nil))
        XCTAssertEqual(link("nexuspc://auth/reset?code=abc&error_code=flow_state_expired"), AuthLink(kind: .reset, code: nil))
        XCTAssertEqual(link("nexuspc://auth/reset#error=access_denied&error_code=otp_expired"), AuthLink(kind: .reset, code: nil))
    }

    func testEmptyOrBadCodeMeansExpired() {
        XCTAssertEqual(link("nexuspc://auth/confirm?code="), AuthLink(kind: .confirm, code: nil))
        XCTAssertEqual(link("nexuspc://auth/confirm"), AuthLink(kind: .confirm, code: nil))
        XCTAssertEqual(link("nexuspc://auth/reset?code=a%20b"), AuthLink(kind: .reset, code: nil))
        XCTAssertEqual(link("nexuspc://auth/reset?code=a&code=b"), AuthLink(kind: .reset, code: nil))
    }

    func testOtherHostsPathsAndSchemesAreNotAuthLinks() {
        XCTAssertNil(link("nexuspc://pair?d=x"))
        XCTAssertNil(link("nexuspc://action/lock"))
        XCTAssertNil(link("nexuspc://auth/other?code=abc"))
        XCTAssertNil(link("nexuspc://auth/confirm/extra?code=abc"))
        XCTAssertNil(link("nexuspc://auth?code=abc"))
        XCTAssertNil(link("https://auth/confirm?code=abc"))
        XCTAssertNil(link("otherapp://auth/confirm?code=abc"))
    }
}
