import XCTest

@MainActor
class UITestCase: XCTestCase {
    var app: XCUIApplication!
    private static var isWarm = false

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // The first launch after an install can come up without its arguments, as the
        // simulator has started the app by itself. Every launch after that has them.
        if !Self.isWarm {
            Self.isWarm = true
            app.launch()
            app.terminate()
        }
    }
}
