import XCTest

/// The tools page: every tile opens its own screen, and swiping back returns to the page.
final class ToolsPageUITests: XCTestCase {
    private let everywhere = ["letters", "language", "interview", "myPlan", "deadlines", "holidays", "appointments", "digest", "taxes", "documents",
                              "templates", "officeVisit", "careerHub", "cv", "experts", "glossary", "usefulServices"]
    private let onlySwitzerland = ["healthInsurance", "discoverSwitzerland", "cityHub", "roadmap", "moments"]

    override func setUpWithError() throws { continueAfterFailure = true }

    @MainActor
    func testTimeAndPaperToolsOpen() throws {
        try openEach(["letters", "language", "interview", "myPlan", "deadlines", "holidays", "appointments", "digest", "taxes", "documents", "templates", "officeVisit"])
    }

    @MainActor
    func testWorkSwitzerlandAndPeopleToolsOpen() throws {
        try openEach(["healthInsurance", "careerHub", "cv", "discoverSwitzerland", "cityHub", "roadmap", "moments", "experts", "glossary", "usefulServices"])
    }

    /// Photo carousels: they turn their own pages, and the edge swipe still means "back".
    @MainActor
    func testPhotoPagesTurnAndLetTheBackSwipeThrough() throws {
        let app = launch(opensDiscovery: true)
        let screenBack = app.buttons["swiss.discovery.back"]
        XCTAssertTrue(screenBack.waitForExistence(timeout: 15))
        keep(app, "discovery-top")
        // The photo itself, not its button: the carousel turns its pages, and a button may slide away before the tap.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.36)).tap()
        let placeBack = app.buttons["swiss.discovery.detail.back"]
        XCTAssertTrue(placeBack.waitForExistence(timeout: 10))
        app.swipeLeft()
        keep(app, "place-second-photo")
        XCTAssertTrue(placeBack.exists, "A swipe in the middle of the photo turns the page and stays")
        app.swipeUp()
        app.swipeUp()
        keep(app, "place-scrolled")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        goBack(app)
        XCTAssertTrue(placeBack.waitForNonExistence(timeout: 5), "The edge swipe closes the place")
        app.swipeUp()
        app.swipeUp()
        keep(app, "discovery-list")
        app.swipeDown(velocity: .fast)
        app.swipeDown(velocity: .fast)
        goBack(app)
        XCTAssertTrue(screenBack.waitForNonExistence(timeout: 5), "The edge swipe closes the Switzerland screen")
    }

    @MainActor
    func testGermanyLeavesOutSwissTools() throws {
        let app = launch(country: "DE", language: "de", theme: "dark")
        for tool in everywhere { XCTAssertTrue(app.buttons["journey.tool.\(tool)"].exists, tool) }
        for tool in onlySwitzerland { XCTAssertFalse(app.buttons["journey.tool.\(tool)"].exists, tool) }
        keepPage(app, "tools-de-dark")
    }

    @MainActor
    func testPageOutsideTheSeason() throws {
        let app = launch(country: "CH", language: "en", theme: "light", season: "off")
        for tool in everywhere + onlySwitzerland { XCTAssertTrue(app.buttons["journey.tool.\(tool)"].exists, tool) }
        keepPage(app, "tools-en-plain")
    }

    // MARK: - Helpers

    @MainActor
    private func openEach(_ tools: [String]) throws {
        let app = launch()
        let first = app.buttons["journey.tool.letters"]
        for tool in tools {
            let tile = app.buttons["journey.tool.\(tool)"]
            reveal(tile, in: app)
            tile.tap()
            XCTAssertTrue(first.waitForNonExistence(timeout: 8), "\(tool) did not open")
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            keep(app, "tool-\(tool)")
            goBack(app)
            XCTAssertTrue(first.waitForExistence(timeout: 8), "\(tool) did not come back")
        }
    }

    /// The swipe from the left edge. It starts where the Switzerland screen has its photo carousel, which must let it through.
    @MainActor
    private func goBack(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.001, dy: 0.45))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.45)))
    }

    /// Scrolls the page, or the Switzerland row for a card that lies beside the screen.
    @MainActor
    private func reveal(_ tile: XCUIElement, in app: XCUIApplication) {
        let screen = app.frame
        for _ in 0..<14 {
            let frame = tile.frame
            if frame.midX > screen.maxX - 20, frame.midY > 120, frame.midY < screen.maxY - 130 {
                let row = frame.midY / screen.height
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: row))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: row)))
            } else if frame.midY > screen.maxY - 130 {
                drag(app, from: 0.7, to: 0.4)
            } else if frame.midY < 120 {
                drag(app, from: 0.4, to: 0.7)
            } else {
                return
            }
        }
    }

    @MainActor
    private func drag(_ app: XCUIApplication, from: CGFloat, to: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: from))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: to)))
    }

    @MainActor
    private func launch(country: String = "CH", language: String = "uk", theme: String = "light", season: String = "on",
                        opensDiscovery: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--skip-feature-onboarding", "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES",
            "-pending_initial_auth_entry", "NO", "-screenshotTab", "1", "-screenshotDirectoryWorkspace", "tools",
            "-screenshotToolsCountry", country, "-festiveSeason", season, "-selectedTheme", theme,
            "-AppleInterfaceStyle", theme == "dark" ? "Dark" : "Light", "-selected_locale", language, "-AppleLanguages", "(\(language))"
        ]
        if opensDiscovery { app.launchArguments += ["-screenshotDiscovery", "YES"] }
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons[opensDiscovery ? "swiss.discovery.back" : "journey.tool.letters"].waitForExistence(timeout: 25))
        RunLoop.current.run(until: Date().addingTimeInterval(3.5))
        return app
    }

    @MainActor
    private func keepPage(_ app: XCUIApplication, _ name: String) {
        keep(app, "\(name)-1")
        for part in 2...3 {
            drag(app, from: 0.8, to: 0.18)
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            keep(app, "\(name)-\(part)")
        }
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
