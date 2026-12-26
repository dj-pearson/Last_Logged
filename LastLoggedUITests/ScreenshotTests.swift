import XCTest

/// Photographs the running app with realistic data, in both appearances. CI keeps the
/// pictures; on an iPad simulator they show the two-column layout.
@MainActor
final class ScreenshotTests: UITestCase {
    private var isDark = false
    private func launch(_ arguments: [String]) {
        app.terminate()
        app.launchArguments = arguments + (isDark ? ["-demo-dark"] : [])
        app.launch()
    }

    private func save(_ name: String) throws {
        // Let sheets and pushes settle.
        Thread.sleep(forTimeInterval: 1.2)
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let picture = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: picture)
        attachment.name = "\(device)-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try picture.pngRepresentation.write(to: URL(filePath: directory).appending(path: "app-\(device)-\(name).png"))
        }
    }

    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.firstMatch.waitForExistence(timeout: 30), "\(element) isn't there")
        element.firstMatch.tap()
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
