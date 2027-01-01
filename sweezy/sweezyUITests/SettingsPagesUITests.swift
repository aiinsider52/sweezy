import XCTest

final class SettingsPagesUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// Deleting asks on its own page, says what goes, and the data page is still there afterwards.
    @MainActor
    func testDeletingDataFromThePhone() throws {
        let app = launch("data")
        let delete = app.buttons["data.delete.phone"]
        XCTAssertTrue(app.buttons["data.register"].waitForExistence(timeout: 20))
        reveal(delete, in: app)
        delete.tap()

        let cancel = app.buttons["data.delete.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        keep(app, "delete-question")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["data.note"].exists, "nothing was deleted yet")

        delete.tap()
        app.buttons["data.delete.confirm"].tap()
        XCTAssertTrue(app.buttons["data.delete.confirm"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["data.note"].waitForExistence(timeout: 5))
        keep(app, "deleted")
        XCTAssertTrue(app.buttons["data.delete.phone"].exists, "the page is still open")
    }

    @MainActor
    func testOneTapChangesTheLanguage() throws {
        var app = launch("languages")
        let german = app.buttons["language.option.de"]
        XCTAssertTrue(german.waitForExistence(timeout: 20))
        // The phone may still be set to German from the last run.
        let (choice, title) = german.isSelected ? ("en", "Language") : ("de", "Sprache")
        app.buttons["language.option.\(choice)"].tap()
        XCTAssertTrue(german.waitForNonExistence(timeout: 5), "one tap is enough, the page closes by itself")

        app.terminate()
        app = launch("languages")
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 20), "the choice is kept")
        XCTAssertTrue(app.buttons["language.option.\(choice)"].isSelected)
    }

    /// Every tap on a switch counts, also right after the one before, and the page closes with its own button.
    @MainActor
    func testNotificationSwitchesFollowEveryTap() throws {
        let app = launch("notifications")
        let master = app.switches["settings.notifications.masterToggle"]
        XCTAssertTrue(master.waitForExistence(timeout: 20))
        if !becomes("1", master, within: 2) {
            flip(master)
            let question = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
            if question.waitForExistence(timeout: 3) { question.buttons.element(boundBy: 1).tap() }
            guard becomes("1", master) else { throw XCTSkip("Notifications are blocked on this device") }
        }
        keep(app, "notifications")
        for _ in 0..<3 {
            flip(master)
            XCTAssertTrue(becomes("0", master))
            flip(master)
            XCTAssertTrue(becomes("1", master))
        }
        let deadlines = app.switches["settings.notifications.topic.deadlines"]
        reveal(deadlines, in: app)
        let before = try XCTUnwrap(deadlines.value as? String)
        flip(deadlines)
        XCTAssertTrue(becomes(before == "1" ? "0" : "1", deadlines))
        flip(deadlines)
        XCTAssertTrue(becomes(before, deadlines))
        app.buttons["settings.sheet.close"].firstMatch.tap()
        XCTAssertTrue(master.waitForNonExistence(timeout: 5))
    }

    /// The row around a switch can be part of the element, so the tap goes to the switch itself.
    @MainActor
    private func flip(_ toggle: XCUIElement) {
        let inner = toggle.switches.firstMatch
        (inner.exists ? inner : toggle).tap()
    }

    @MainActor
    private func becomes(_ value: String, _ toggle: XCUIElement, within seconds: TimeInterval = 6) -> Bool {
        let change = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: toggle)
        return XCTWaiter().wait(for: [change], timeout: seconds) == .completed
    }

    /// Every tile leads to its part of the app, and the policy opens from here too.
    @MainActor
    func testAboutLeadsIntoTheApp() throws {
        let app = launch("about")
        let privacy = app.buttons["about.privacy"]
        reveal(privacy, in: app)
        privacy.tap()
        XCTAssertTrue(app.buttons["privacy.data"].waitForExistence(timeout: 5))
        app.buttons["settings.sheet.close"].firstMatch.tap()

        app.swipeDown()
        app.swipeDown()
        let calculator = app.buttons["about.part.calculator"]
        XCTAssertTrue(calculator.waitForExistence(timeout: 5))
        calculator.tap()
        XCTAssertTrue(app.buttons["calculator.close"].waitForExistence(timeout: 15))
    }

    @MainActor
    private func launch(_ route: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-debugRoute", route, "--skip-feature-onboarding", "-onboarding_completed", "YES",
            "-initial_auth_choice_completed", "YES", "-pending_initial_auth_entry", "NO"]
        app.launch()
        return app
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 20))
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.6)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
