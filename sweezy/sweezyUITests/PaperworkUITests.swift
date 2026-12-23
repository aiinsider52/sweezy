import XCTest

/// Walks the Swiss tax helper and the health insurance screen the way a person would.
final class PaperworkUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testVoluntaryTaxReturnFromQuestionsToLetter() throws {
        let app = launch("taxes")
        choose(app, "tax.permit.s", then: "tax.next")
        keep(app, "tax-2-spouse")
        choose(app, "tax.spouse.no", then: "tax.next")
        choose(app, "tax.work.employed", then: "tax.next")
        keep(app, "tax-4-extra")
        press(app, "tax.next")

        let plan = app.buttons["tax.openPlan"]
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        keep(app, "tax-result-voluntary")
        reveal(app.buttons["paperwork.reminder"], in: app)
        keep(app, "tax-result-voluntary-end")
        reveal(plan, in: app)
        plan.tap()

        for stop in ["worth", "request", "filing"] {
            let button = app.buttons["tax.stop.\(stop)"]
            reveal(button, in: app)
            if stop == "worth" { settle(1.6); keep(app, "tax-plan") }
            button.tap()
            let close = app.buttons["paperwork.sheet.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 5), stop)
            settle()
            keep(app, "tax-sheet-\(stop)")
            close.tap()
            settle()
        }

        press(app, "tax.collect")
        let salary = app.buttons["tax.paper.salary"]
        XCTAssertTrue(salary.waitForExistence(timeout: 5))
        salary.tap()
        settle()
        keep(app, "tax-papers")
        salary.tap()
    }

    /// The real way in: from the home screen, with the system bar and the dock around the page.
    @MainActor
    func testBothScreensOpenFromHome() throws {
        let app = launch(nil)
        press(app, "home.tool.healthInsurance")
        XCTAssertTrue(app.buttons["kk.subsidy"].waitForExistence(timeout: 8))
        settle(1.6)
        keep(app, "home-kk")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        settle()
        press(app, "home.tool.taxes")
        choose(app, "tax.permit.s", then: "tax.next")
        choose(app, "tax.spouse.no", then: "tax.next")
        choose(app, "tax.work.employed", then: "tax.next")
        press(app, "tax.next")
        settle(1.6)
        press(app, "tax.openPlan")
        settle(2.4)
        keep(app, "home-tax-plan")
        XCTAssertTrue(app.buttons["tax.stop.worth"].isHittable)
    }

    @MainActor
    func testSettledAndUnpaidAnswersLeadToOtherResults() throws {
        let app = launch("taxes")
        choose(app, "tax.permit.c", then: "tax.next")
        choose(app, "tax.work.employed", then: "tax.next")
        XCTAssertTrue(app.buttons["tax.openPlan"].waitForExistence(timeout: 5))
        keep(app, "tax-result-ordinary")
        app.buttons["tax.back"].tap()
        settle()
        choose(app, "tax.permit.b", then: "tax.next")
        choose(app, "tax.spouse.no", then: "tax.next")
        choose(app, "tax.work.none", then: "tax.next")
        settle()
        keep(app, "tax-result-ask")
        XCTAssertFalse(app.buttons["tax.openPlan"].exists, "Without a salary the app must not present a plan as certain")
    }

    @MainActor
    func testHealthInsuranceLetterAndCosts() throws {
        let app = launch("health")
        press(app, "kk.subsidy")
        XCTAssertTrue(app.buttons["paperwork.sheet.close"].waitForExistence(timeout: 5))
        settle()
        keep(app, "kk-sheet-subsidy")
        app.buttons["paperwork.sheet.close"].tap()
        settle()

        // The amounts sit in a row that scrolls sideways.
        let franchise = app.buttons["kk.franchise.500"]
        reveal(franchise, in: app)
        franchise.swipeLeft()
        let highest = app.buttons["kk.franchise.2500"]
        XCTAssertTrue(highest.isHittable)
        highest.tap()
        XCTAssertTrue(highest.isSelected)
        settle()
        keep(app, "kk-costs")
        reveal(app.buttons["kk.newcomer"], in: app)
        app.buttons["kk.newcomer"].tap()
        XCTAssertTrue(app.buttons["paperwork.sheet.close"].waitForExistence(timeout: 5))
        settle()
        keep(app, "kk-sheet-newcomer")
        app.buttons["paperwork.sheet.close"].tap()
        settle()

        let window = app.buttons["kk.window.newYear"]
        reveal(window, in: app)
        window.tap()
        let fill = app.buttons["kk.letter.fill"]
        XCTAssertTrue(fill.waitForExistence(timeout: 8))
        settle()
        keep(app, "kk-letter")
        reveal(fill, in: app)
        fill.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 8))
        settle()
        keep(app, "kk-letter-form")
    }

    @MainActor
    func testLargeTextInDarkModeKeepsControlsReachable() throws {
        let tax = launch("taxes", language: "de", large: true)
        keep(tax, "tax-large")
        choose(tax, "tax.permit.s", then: "tax.next")
        choose(tax, "tax.spouse.no", then: "tax.next")
        tax.terminate()
        let health = launch("health", language: "de", large: true)
        keep(health, "kk-large")
        reveal(health.buttons["kk.window.midYear"], in: health)
        keep(health, "kk-large-switch")
    }

    // MARK: - Helpers

    @MainActor
    private func launch(_ route: String?, language: String = "uk", large: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES",
            "-pending_initial_auth_entry", "NO", "--skip-feature-onboarding",
            "-selected_locale", language, "-AppleLanguages", "(\(language))",
            "-selectedTheme", large ? "dark" : "light", "-AppleInterfaceStyle", large ? "Dark" : "Light",
            "-debugRoute", route ?? "none", "-festiveSeason", "off",
            // Saved answers would skip the questions.
            "-paperwork.tax.answers", "none"
        ]
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        }
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        let first = app.buttons[route == nil ? "home.myPlan" : route == "taxes" ? "tax.next" : "kk.subsidy"]
        XCTAssertTrue(first.waitForExistence(timeout: 25))
        settle()
        return app
    }

    @MainActor
    private func choose(_ app: XCUIApplication, _ option: String, then next: String) {
        press(app, option)
        press(app, next)
        settle()
    }

    @MainActor
    private func press(_ app: XCUIApplication, _ identifier: String) {
        let button = app.buttons[identifier]
        reveal(button, in: app)
        button.tap()
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        _ = element.waitForExistence(timeout: 8)
        // The dock covers the lower edge on pushed screens.
        let dock = app.buttons["tab.home"]
        for _ in 0..<12 {
            let bottom = dock.exists && dock.isHittable ? dock.frame.minY - 12 : app.frame.maxY - 30
            if element.exists && element.isHittable && element.frame.maxY < bottom && element.frame.midY > 100 { return }
            if element.exists && element.frame.midY < 100 { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        XCTAssertTrue(element.isHittable, "Expected a reachable control: \(element)")
    }

    private func settle(_ seconds: Double = 0.9) {
        let done = expectation(description: "Animation finished")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 3)
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
