import XCTest

/// One pass through the app the way a new user takes it, against the debug build's
/// demo mode: an empty database in memory, no network and no store.
final class SmokeTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = arguments
        app.launch()
    }

    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) isn't there", file: file, line: line)
        element.tap()
    }

    private func row(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "tracker-row").matching(
            NSPredicate(format: "label == %@", name)
        ).firstMatch
    }

    private func wait(for element: XCUIElement, value: String, file: StaticString = #filePath, line: UInt = #line) {
        let predicate = NSPredicate(format: "value CONTAINS %@", value)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter().wait(for: [expectation], timeout: 10)
        XCTAssertEqual(result, .completed, "value is \(String(describing: element.value))", file: file, line: line)
    }

    @MainActor
    func testFromOnboardingToExport() {
        launch("-demo", "empty")

        // Onboard
        tap(app.buttons["Get Started"])
        tap(app.buttons["HVAC Filter"])
        tap(app.buttons["Continue"])
        tap(app.buttons["Start Using Last Logged"])
        XCTAssertTrue(row("HVAC Filter").waitForExistence(timeout: 15))

        // Add
        tap(app.buttons["Add Tracker"])
        tap(app.buttons["New Tracker"])
        let name = app.textFields["Name"]
        tap(name)
        name.typeText("Descale Kettle")
        tap(app.buttons["Save"])
        let kettle = row("Descale Kettle")
        XCTAssertTrue(kettle.waitForExistence(timeout: 10))
        wait(for: kettle, value: "Due for its first log")

        // Log, then undo. A long press opens the menu and nothing else.
        kettle.press(forDuration: 1.2)
        tap(app.buttons["Log Now"])
        wait(for: kettle, value: "Just now")
        tap(app.buttons["Undo"])
        wait(for: kettle, value: "Never logged")

        // Archive and restore
        kettle.press(forDuration: 1.2)
        tap(app.buttons["Archive"])
        XCTAssertTrue(kettle.waitForNonExistence(timeout: 10))
        tap(app.buttons["Settings"])
        tap(app.buttons["Archived Trackers"])
        tap(app.buttons["Restore Descale Kettle"])
        XCTAssertTrue(app.staticTexts["No Archived Trackers"].waitForExistence(timeout: 10))
        tap(app.navigationBars.buttons.element(boundBy: 0))

        // Export
        let export = app.buttons["Export Data"]
        for _ in 0..<6 where !export.isHittable { app.swipeUp() }
        tap(export)
        tap(app.buttons["Everything (JSON)"])
        let shared = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS 'lastlogged-export-'")
        ).firstMatch
        XCTAssertTrue(shared.waitForExistence(timeout: 20), "the share sheet doesn't show the file")
    }

    @MainActor
    func testHistoryCanBeCorrected() {
        launch("-demo", "trackers")
        tap(row("Haircut"))
        XCTAssertTrue(app.buttons["Log Now"].waitForExistence(timeout: 10))
        let entries = app.buttons.matching(identifier: "history-row")
        for _ in 0..<5 where !entries.firstMatch.isHittable { app.swipeUp() }
        let before = entries.firstMatch.label
        tap(entries.firstMatch)
        let notes = app.textViews["Notes"].exists ? app.textViews["Notes"] : app.textFields["Notes"]
        tap(notes)
        notes.typeText("Ask for Sam")
        tap(app.buttons["Save"])
        let edited = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Ask for Sam'")).firstMatch
        XCTAssertTrue(edited.waitForExistence(timeout: 10))
        XCTAssertFalse(before.contains("Ask for Sam"))

        edited.swipeLeft()
        tap(app.buttons["Delete"].firstMatch)
        XCTAssertTrue(edited.waitForNonExistence(timeout: 10))
        tap(app.buttons["Undo"])
        XCTAssertTrue(edited.waitForExistence(timeout: 10))
    }

    @MainActor
    func testTheFreePlanLeadsToThePaywall() {
        launch("-demo", "trackers")
        tap(app.buttons["Add Tracker"])
        tap(app.buttons["New Tracker"])
        XCTAssertTrue(app.staticTexts["$24.99"].waitForExistence(timeout: 15)
            || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '$24.99'")).firstMatch.exists)
    }

    @MainActor
    func testADatabaseThatWontOpenStillShowsAWayOut() {
        launch("-demo", "broken")
        XCTAssertTrue(app.staticTexts["Your trackers can't be opened"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Try Again"].exists)
        XCTAssertTrue(app.buttons["Reset Last Logged"].exists)
    }
}
