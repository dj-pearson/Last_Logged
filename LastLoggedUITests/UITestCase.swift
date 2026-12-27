import XCTest

@MainActor
class UITestCase: XCTestCase {
    var app: XCUIApplication!
    private static var isWarm = false

    override func setUp() async throws {
        app = XCUIApplication()
        // The first launch after an install can come up without its arguments, as the
        // simulator has started the app by itself. Every launch after that has them.
        if !Self.isWarm {
            Self.isWarm = true
            app.launch()
            // A simulator that has only just booted can fail to stop it. That's no
            // fault of the app, and the test's own launch replaces it anyway.
            XCTExpectFailure("the warm-up launch couldn't be stopped", options: .nonStrict()) {
                app.terminate()
            }
        }
        continueAfterFailure = false
    }

    /// Taps the first match once it's there and can take the tap. A button in a bar that
    /// is still being laid out exists before it can be hit, and a tap then goes nowhere.
    func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let target = element.firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 30), "\(element) isn't there", file: file, line: line)
        // Something off screen is never hittable, and tap() scrolls to it, so this only waits.
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: target)
        _ = XCTWaiter().wait(for: [hittable], timeout: 5)
        target.tap()
    }

    /// The screen once it has stopped moving: two pictures in a row that match, so a
    /// sheet or a push has finished. A caret or a spinner never stops, so after `attempts`
    /// pictures the last one is it. Few and spaced out, as a busy simulator can time out
    /// taking them.
    func settledScreenshot(attempts: Int = 4) -> XCUIScreenshot {
        var last = XCUIScreen.main.screenshot()
        for _ in 1..<attempts {
            // How often to look, not a guess at how long the screen takes.
            RunLoop.current.run(until: .now.addingTimeInterval(0.25))
            let next = XCUIScreen.main.screenshot()
            if next.pngRepresentation == last.pngRepresentation { return next }
            last = next
        }
        return last
    }
}
