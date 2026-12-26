import XCTest
@testable import LastLogged

final class DeepLinkRouterTests: XCTestCase {
    private func target(_ text: String) -> DeepLinkRouter.Target? {
        URL(string: text).flatMap(DeepLinkRouter.parse)
    }

    func testTrackerLinksOpenTheTracker() {
        let id = UUID()
        XCTAssertEqual(target("lastlogged://tracker/\(id.uuidString)"), .trackerDetail(id))
        XCTAssertEqual(target("https://lastlogged.com/tracker/\(id.uuidString.lowercased())"), .trackerDetail(id))
        XCTAssertEqual(target("https://lastlogged.com/open"), .home)
    }

    /// The website finishes these in the browser, on any device the email is read on.
    /// The app must not swallow one and leave the user on Home.
    func testRecoveryAndConfirmationLinksAreLeftToTheWebsite() {
        XCTAssertNil(target("https://lastlogged.com/auth/reset-password?token_hash=abc&type=recovery"))
        XCTAssertNil(target("https://lastlogged.com/auth/confirmed?token_hash=abc&type=signup"))
        XCTAssertNil(target("lastlogged://auth/reset-password"))
    }

    func testTheEmailsPointAtThosePages() {
        XCTAssertEqual(SupabaseGateway.resetPasswordURL.absoluteString, "https://lastlogged.com/auth/reset-password")
        XCTAssertEqual(SupabaseGateway.confirmedURL.absoluteString, "https://lastlogged.com/auth/confirmed")
    }

    func testStrangeLinksAreIgnored() {
        XCTAssertNil(target("https://example.com/tracker/\(UUID().uuidString)"))
        XCTAssertNil(target("lastlogged://tracker/not-an-id"))
        XCTAssertNil(target("https://lastlogged.com/"))
    }
}
