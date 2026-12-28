import XCTest

/// Captures the first-visit section onboarding mid-animation and on its second slide.
final class FeatureOnboardingUITests: XCTestCase {
    @MainActor
    func testCaptureDirectoryOnboarding() throws { try capture(tab: "tab.directory", name: "onb-directory") }

    /// The map introduces itself with its own first screen instead of the slides.
    @MainActor
    func testMapIntroducesItself() throws {
        // Whoever already shares the location goes straight to the places, and an earlier test may have allowed it.
        XCUIApplication().resetAuthorizationStatus(for: .location)
        let app = open(tab: "tab.map")
        let city = app.buttons["map.start.city"]
        XCTAssertTrue(city.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["map.start.show"].exists)
        XCTAssertFalse(app.buttons["featureOnboarding.close"].exists)
        keep(app, "onb-map-1")
        city.tap()
        XCTAssertTrue(city.waitForNonExistence(timeout: 10))
        keep(app, "onb-map-2")
    }

    @MainActor
    private func open(tab: String) -> XCUIApplication {
        let app = XCUIApplication()
        // The introduction counts as not seen, also on a device where somebody has seen it. Nothing is stored.
        app.launchArguments = ["-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES",
                               "-acct.guest.onboarding.version.feature.dovidnyk", "0",
                               "-pending_initial_auth_entry", "NO", "-map.start.seen", "NO", "-selected_locale", "uk", "-AppleLanguages", "(uk)"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons[tab].waitForExistence(timeout: 20))
        app.buttons[tab].tap()
        return app
    }

    @MainActor
    private func capture(tab: String, name: String) throws {
        let app = open(tab: tab)
        let close = app.buttons["featureOnboarding.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.25)
        keep(app, "\(name)-1")
        Thread.sleep(forTimeInterval: 1.4)
        keep(app, "\(name)-2")
        app.swipeLeft()
        Thread.sleep(forTimeInterval: 1.4)
        keep(app, "\(name)-3")
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
