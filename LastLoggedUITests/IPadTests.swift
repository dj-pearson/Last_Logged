import XCTest

/// The two-column layout. Skipped on an iPhone, which doesn't have it.
@MainActor
final class IPadTests: XCTestCase {
    func testListAndTrackerAreSideBySide() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()

        for isDark in [false, true] {
            app.launchArguments = ["-demo", "trackers", "-demo-premium"] + (isDark ? ["-demo-dark"] : [])
            app.launch()
            let row = app.descendants(matching: .any).matching(identifier: "tracker-row")
                .matching(NSPredicate(format: "label == 'HVAC Filter'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 60))
            row.tap()
            XCTAssertTrue(app.buttons["Log Now"].waitForExistence(timeout: 10))
            XCTAssertTrue(row.isHittable, "the list went away")
            try save("ipad-split\(isDark ? "-dark" : "")")
        }

        // Command-N opens a new tracker from the keyboard.
        app.typeKey("n", modifierFlags: .command)
        XCTAssertTrue(app.descendants(matching: .any)["tracker-name"].firstMatch.waitForExistence(timeout: 10))
        try save("ipad-new-tracker-dark")
    }

    private func save(_ name: String) throws {
        Thread.sleep(forTimeInterval: 1.2)
        guard let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        try XCUIScreen.main.screenshot().pngRepresentation
            .write(to: URL(filePath: directory).appending(path: "app-\(name).png"))
    }
}
