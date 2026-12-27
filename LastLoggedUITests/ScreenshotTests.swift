import XCTest

/// Photographs the running app with realistic data, in both appearances. CI keeps the
/// pictures; on an iPad simulator they show the two-column layout.
@MainActor
final class ScreenshotTests: UITestCase {
    private var isDark = false
    private func launch(_ arguments: [String]) {
        app.terminate()
        // Messages stay, so the Undo after a log is still there when the test looks.
        app.launchArguments = arguments + ["-demo-toasts-stay"] + (isDark ? ["-demo-dark"] : [])
        app.launch()
    }

    private func save(_ name: String) throws {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let picture = settledScreenshot()
        let attachment = XCTAttachment(screenshot: picture)
        attachment.name = "\(device)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try picture.pngRepresentation.write(to: URL(filePath: directory).appending(path: "app-\(device)-\(name).png"))
        }
    }

    private func row(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "tracker-row")
            .matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    private func tour(_ suffix: String) throws {
        launch(["-demo", "trackers", "-demo-premium"])
        XCTAssertTrue(row("HVAC Filter").waitForExistence(timeout: 60), app.debugDescription)
        try save("home\(suffix)")
        tap(row("HVAC Filter"))
        XCTAssertTrue(app.buttons["Log Now"].waitForExistence(timeout: 10))
        try save("detail\(suffix)")
        app.buttons["Log Now"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 10))
        try save("detail-logged\(suffix)")

        launch(["-demo", "trackers", "-demo-premium"])
        tap(app.buttons["Add Tracker"])
        tap(app.buttons["New Tracker"])
        let name = app.descendants(matching: .any)["tracker-name"].firstMatch
        tap(name)
        // A new simulator explains its keyboard first.
        let tip = app.buttons["Continue"].firstMatch
        if tip.waitForExistence(timeout: 3) { tip.tap() }
        name.typeText("Descale Kettle")
        try save("new-tracker\(suffix)")
        tap(app.buttons["Cancel"])
        tap(app.buttons["Settings"])
        try save("settings\(suffix)")
        app.swipeUp()
        try save("settings-end\(suffix)")

        // The website shows this one, so it holds what the free plan does.
        launch(["-demo", "trackers"])
        XCTAssertTrue(row("HVAC Filter").waitForExistence(timeout: 60))
        try save("home-free\(suffix)")
        tap(app.buttons["Settings"])
        let premium = app.buttons["See Premium"]
        for _ in 0..<4 where !premium.isHittable { app.swipeUp() }
        tap(premium)
        try save("paywall\(suffix)")

        launch(["-demo", "empty"])
        XCTAssertTrue(app.buttons["Get Started"].waitForExistence(timeout: 60))
        try save("onboarding-1\(suffix)")
        tap(app.buttons["Get Started"])
        tap(app.buttons["HVAC Filter"])
        try save("onboarding-2\(suffix)")
    }

    func testLight() throws {
        try tour("")
    }

    func testDark() throws {
        isDark = true
        try tour("-dark")
    }

    /// The largest size there is.
    func testLargestText() throws {
        launch([
            "-demo", "trackers", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        XCTAssertTrue(row("Oil Change").waitForExistence(timeout: 60))
        try save("home-xxxl")
        tap(row("Oil Change"))
        XCTAssertTrue(app.buttons["Log Now"].waitForExistence(timeout: 10))
        try save("detail-xxxl")
    }
}

/// The App Store's screenshots, in the order store-listing/screenshots.md gives them. Run
/// by scripts/export-screenshots.sh on a 6.9 inch iPhone and a 13 inch iPad, and skipped
/// everywhere else: set TEST_RUNNER_LL_SCREENSHOTS=1 to take them.
@MainActor
final class StoreScreenshotTests: UITestCase {
    private var count = 0

    override func setUp() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["LL_SCREENSHOTS"] == "1",
            "Store screenshots are taken by scripts/export-screenshots.sh"
        )
        try await super.setUp()
        XCUIDevice.shared.orientation = .portrait
    }

    func testStoreScreenshots() throws {
        // Messages stay, so the one after a log is still there for its picture.
        let trackers = ["-demo", "trackers", "-demo-premium", "-demo-toasts-stay"]

        launch(trackers)
        XCTAssertTrue(row("HVAC Filter").waitForExistence(timeout: 60), app.debugDescription)
        // An iPad has room for a tracker beside the list, which is emptier without one.
        if UIDevice.current.userInterfaceIdiom == .pad {
            tap(row("Oil Change"))
            XCTAssertTrue(app.buttons["Log Now"].waitForExistence(timeout: 10))
        }
        shoot("home")

        row("Haircut").press(forDuration: 1.2)
        tap(app.buttons["Log Now"])
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 10))
        shoot("logged")

        launch(trackers)
        tap(row("HVAC Filter"))
        XCTAssertTrue(app.buttons["Log Now"].waitForExistence(timeout: 10))
        shoot("detail")

        launch(trackers)
        tap(app.buttons["Add Tracker"])
        tap(app.buttons["Add from Templates"])
        for name in ["Gutter Cleaning", "Water Heater Flush"] { tap(button(startingWith: name)) }
        shoot("templates")

        launch(["-demo", "empty"])
        tap(app.buttons["Get Started"])
        for name in ["HVAC Filter", "Gutter Cleaning"] { tap(button(startingWith: name)) }
        shoot("onboarding")

        launch(trackers + ["-demo-dark"])
        XCTAssertTrue(row("HVAC Filter").waitForExistence(timeout: 60))
        shoot("home-dark")
    }

    private func launch(_ arguments: [String]) {
        app.terminate()
        app.launchArguments = arguments
        app.launch()
    }

    private func row(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "tracker-row")
            .matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    private func button(startingWith name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    /// Named "01-home" and so on; the script files them by that name.
    private func shoot(_ screen: String) {
        count += 1
        let attachment = XCTAttachment(screenshot: settledScreenshot())
        attachment.name = String(format: "%02d-%@", count, screen)
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
