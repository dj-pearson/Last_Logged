import XCTest

/// One pass through the app the way a new user takes it, against the debug build's
/// demo mode: an empty database in memory, no network and no store.
@MainActor
final class SmokeTests: UITestCase {
    private func launch(_ arguments: String...) {
        app.launchArguments = arguments
        app.launch()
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

    func testFromOnboardingToExport() {
        // Undo goes after five seconds, which a busy simulator can take to find it.
        launch("-demo", "empty", "-demo-toasts-stay")

        // Onboard
        tap(app.buttons["Get Started"])
        tap(app.buttons["HVAC Filter"])
        tap(app.buttons["Continue"])
        tap(app.buttons["Start Using Last Logged"])
        XCTAssertTrue(row("HVAC Filter").waitForExistence(timeout: 60))

        // Add
        tap(app.buttons["Add Tracker"])
        tap(app.buttons["New Tracker"])
        let name = app.descendants(matching: .any)["tracker-name"].firstMatch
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
        // On a busy iPad the sheet can still be arriving and swallow the first tap.
        let archive = app.navigationBars["Archived Trackers"]
        for _ in 0..<2 where !archive.exists {
            tap(app.buttons["Archived Trackers"])
            _ = archive.waitForExistence(timeout: 15)
        }
        XCTAssertTrue(archive.exists, "the archive didn't open")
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

    /// Save is tapped while the number still has the keyboard.
    func testATypedReminderIsSaved() {
        launch("-demo", "trackers", "-demo-premium")
        tap(app.buttons["Add Tracker"])
        tap(app.buttons["New Tracker"])
        let name = app.descendants(matching: .any)["tracker-name"].firstMatch
        tap(name)
        name.typeText("Aquarium Pump\n")
        let number = app.textFields["reminder-number"]
        for _ in 0..<3 where !number.isHittable { app.swipeUp() }
        XCTAssertTrue(number.isHittable)
        number.tap()
        number.typeText("2")
        // The cursor lands before or after the 1 that was there.
        let typed = number.value as? String ?? ""
        XCTAssertTrue(["12", "21"].contains(typed), typed)
        // On an iPad with the simulator's hardware keyboard, XCUITest counts the bar
        // buttons as unhittable while the field has focus and its tap() goes nowhere.
        // A tap at the button's own spot is what a finger does.
        let save = app.buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        save.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 10), "Save didn't close the form")

        // The form may still be on its way out and take the first tap.
        let search = app.searchFields.firstMatch
        let focused = NSPredicate(format: "hasKeyboardFocus == true")
        for _ in 0..<3 where !focused.evaluate(with: search) {
            tap(search)
            _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: focused, object: search)], timeout: 5)
        }
        search.typeText("Aquarium")
        tap(row("Aquarium Pump"))
        let interval = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "Every \(typed) months", "Every \(typed) months")
        ).firstMatch
        for _ in 0..<4 where !interval.exists { app.swipeUp() }
        XCTAssertTrue(interval.waitForExistence(timeout: 10))
    }

    func testHistoryCanBeCorrected() {
        launch("-demo", "trackers", "-demo-toasts-stay")
        tap(row("Haircut"))
        XCTAssertTrue(app.buttons["Log Now"].waitForExistence(timeout: 10))
        let entries = app.buttons.matching(identifier: "history-row")
        for _ in 0..<5 where !entries.firstMatch.isHittable { app.swipeUp() }
        let before = entries.firstMatch.label
        tap(entries.firstMatch)
        let notes = app.descendants(matching: .any)["log-notes"].firstMatch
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

    func testTheFreePlanLeadsToThePaywall() {
        launch("-demo", "trackers")
        tap(app.buttons["Add Tracker"])
        tap(app.buttons["New Tracker"])
        XCTAssertTrue(app.staticTexts["$24.99"].waitForExistence(timeout: 60)
            || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '$24.99'")).firstMatch.exists)
    }

    func testAnEditedFormAsksBeforeItIsThrownAway() {
        launch("-demo", "trackers", "-demo-premium")
        tap(app.buttons["Add Tracker"])
        tap(app.buttons["New Tracker"])
        let name = app.descendants(matching: .any)["tracker-name"].firstMatch
        tap(name)
        name.typeText("Aquarium Pump")

        tap(app.buttons["Cancel"])
        XCTAssertTrue(app.buttons["Discard Changes"].waitForExistence(timeout: 10))
        // From iOS 26 the dialog is a popover without its cancel button: a tap outside it
        // keeps editing.
        let keep = app.buttons["Keep Editing"]
        if keep.exists {
            keep.tap()
        } else {
            // Near the top: the keyboard from the name field covers the bottom.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        }
        XCTAssertTrue(app.buttons["Discard Changes"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(name.waitForExistence(timeout: 10))

        // A swipe down can't throw the edits away: the sheet springs back.
        app.navigationBars["New Tracker"].swipeDown(velocity: .fast)
        XCTAssertTrue(name.waitForExistence(timeout: 10), "the form is still there")
        XCTAssertEqual(name.value as? String, "Aquarium Pump")

        // Cancel, then Discard, throws them away.
        tap(app.buttons["Cancel"])
        tap(app.buttons["Discard Changes"])
        XCTAssertTrue(name.waitForNonExistence(timeout: 10))
        XCTAssertFalse(row("Aquarium Pump").exists)
    }

    func testSignUpCanBeFilledInFromTheKeyboard() {
        launch("-demo", "trackers")
        tap(app.buttons["Settings"])
        tap(app.buttons["Sign In to Sync"])
        tap(app.buttons["Continue with email"])
        tap(app.buttons["Sign Up"])

        let email = app.textFields["Email"]
        tap(email)
        email.typeText("someone@example.com\n")
        // Return moved on to the password; Return again puts the keyboard away.
        app.typeText("Correct7Horse")
        let password = app.secureTextFields["Password"]
        XCTAssertEqual((password.value as? String)?.count, "Correct7Horse".count, "Return moved on to the password")

        let terms = app.descendants(matching: .any)["terms-agreement"].firstMatch
        let create = app.buttons["Create account"]
        app.typeText("\n")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 10), "Return on the password puts the keyboard away")
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        XCTAssertFalse(create.isEnabled, "the terms aren't agreed to yet")
        // On the box: the middle of the row may be one of its links.
        XCTAssertTrue(terms.waitForExistence(timeout: 10))
        // The keyboard can cover the row: scroll it clear first.
        for _ in 0..<3 where !terms.isHittable { app.scrollViews.firstMatch.swipeUp(velocity: .slow) }
        terms.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        XCTAssertTrue(create.isEnabled, "terms \(terms.frame) hittable \(terms.isHittable), keyboard \(app.keyboards.firstMatch.frame), value \(terms.value ?? "-")")
        XCTAssertTrue(app.buttons["Done"].exists)
    }

    func testADatabaseThatWontOpenStillShowsAWayOut() {
        launch("-demo", "broken")
        XCTAssertTrue(app.staticTexts["Your trackers can't be opened"].waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["Try Again"].exists)
        XCTAssertTrue(app.buttons["Reset Last Logged"].exists)
    }
}
