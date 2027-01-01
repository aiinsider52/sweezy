import XCTest

/// Focused smoke coverage for settings that affect privacy and retention.
final class Phase2SmokeUITests: XCTestCase {
    override func setUpWithError() throws {
        // The simulator can be left in landscape between runs; every layout assertion assumes portrait.
        XCUIDevice.shared.orientation = .portrait
        continueAfterFailure = false
    }

    @MainActor
    func testNotificationSettingsAreReachableAndExposeMasterControl() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--reset-ui-test-state"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        XCTAssertTrue(app.buttons["onboarding.skipButton"].waitForExistence(timeout: 15))
        app.buttons["onboarding.skipButton"].tap()
        XCTAssertTrue(app.buttons["auth.entry.continueAsGuest"].waitForExistence(timeout: 10))
        app.buttons["auth.entry.continueAsGuest"].tap()

        XCTAssertTrue(app.buttons["tab.settings"].waitForExistence(timeout: 15))
        app.buttons["tab.settings"].tap()
        let onboardingClose = app.buttons["featureOnboarding.close"]
        if onboardingClose.waitForExistence(timeout: 2) {
            onboardingClose.tap()
        }
        XCTAssertTrue(app.buttons["settings.notifications.open"].waitForExistence(timeout: 10))
        app.buttons["settings.notifications.open"].tap()
        XCTAssertTrue(app.switches["settings.notifications.masterToggle"].waitForExistence(timeout: 10))
    }

    /// Sweezy is not a dating app: the people search is switched off and nothing may open it.
    @MainActor
    func testPeopleSearchCannotBeOpened() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES",
            "-pending_initial_auth_entry", "NO", "--skip-feature-onboarding",
            // The people search used to be tab 4.
            "-screenshotTab", "4"
        ]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["home.screen"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["tab.people"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["friends.accessGate.title"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["friends.screen"].exists)
    }
}
