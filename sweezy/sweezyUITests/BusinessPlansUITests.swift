import XCTest

/// Plans screen and boost card in every state, with a made-up App Store and server (`BusinessPlansUITestHost`).
final class BusinessPlansUITests: XCTestCase {
    private enum Size: String {
        case normal = "UICTContentSizeCategoryL"
        case largest = "UICTContentSizeCategoryAccessibilityXXXL"
    }

    override func setUpWithError() throws { continueAfterFailure = false }

    // MARK: Launch price

    @MainActor
    func testLaunchPriceShowsBothPricesWithTheirDates() throws {
        let app = open("launch")
        XCTAssertTrue(app.staticTexts["business.launch.title"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(element("business.launch.once", in: app).exists)

        let pro = app.otherElements["business.plans.card.pro"]
        XCTAssertTrue(label(of: "business.launch.step.0", in: pro).contains("14"))
        XCTAssertTrue(label(of: "business.launch.step.1", in: pro).contains("3.80"))
        XCTAssertTrue(label(of: "business.launch.step.2", in: pro).contains("19.00"))
        keepPages(app, name: "launch-month-uk-light", pages: 4)

        scrollToTop(app)
        app.buttons["business.plans.period.year"].tap()
        XCTAssertTrue(app.buttons["business.plans.period.year"].isSelected)
        XCTAssertTrue(label(of: "business.launch.step.1", in: pro).contains("19.00"))
        XCTAssertTrue(label(of: "business.launch.step.2", in: pro).contains("190.00"))
        keepPages(app, name: "launch-year-uk-light", pages: 2)
    }

    /// Goes to Apple's page and comes back without a plan: a calm text and a way to ask again.
    @MainActor
    func testComingBackWithoutAPlanOffersToCheckAgain() throws {
        let app = open("launch")
        let start = app.buttons["business.plans.buy.pro"]
        XCTAssertTrue(scroll(to: start, in: app))
        start.tap()
        XCTAssertTrue(app.buttons["business.launch.waiting"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        app.activate()
        let check = app.buttons["business.launch.check_again"]
        XCTAssertTrue(check.waitForExistence(timeout: 25))
        XCTAssertTrue(element("business.launch.not_arrived", in: app).exists)
        XCTAssertTrue(scroll(to: check, in: app))
        keep(app, "launch-not-arrived-uk-light")
        check.tap()
        XCTAssertTrue(check.waitForExistence(timeout: 10))
    }

    @MainActor
    func testCodeIsCopiedBeforeAppleAsksForIt() throws {
        let app = open("launch")
        let code = app.buttons["business.plans.code.pro"]
        XCTAssertTrue(scroll(to: code, in: app))
        XCTAssertTrue(code.label.contains("START80PRO"))
        code.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.label.contains("START80PRO"))
        keep(app, "launch-code-uk-light")
        alert.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
    }

    // MARK: The other states

    @MainActor
    func testTrialNormalAndUsedTrial() throws {
        var app = open("trial")
        XCTAssertTrue(app.buttons["business.plans.buy.pro"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["business.plans.code.pro"].exists)
        XCTAssertFalse(element("business.plans.trial_used", in: app).exists)
        keepPages(app, name: "trial-uk-light", pages: 2)

        app = open("normal")
        XCTAssertTrue(element("business.plans.trial_used", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(element("business.launch.once", in: app).exists)
        keepPages(app, name: "trial-used-business-uk-light", pages: 2)

        app = open("used_apple", language: "de", theme: "dark")
        XCTAssertTrue(element("business.plans.trial_used", in: app).waitForExistence(timeout: 10))
        keepPages(app, name: "trial-used-apple-de-dark", pages: 1)
    }

    @MainActor
    func testRunningPlanShowsWhatComesNext() throws {
        var app = open("current_trial")
        XCTAssertTrue(app.buttons["business.plans.manage"].waitForExistence(timeout: 10))
        let status = app.staticTexts["business.plans.status"].label
        XCTAssertTrue(status.contains("3.80") && status.contains("19.00"), "the launch price never stands alone: \(status)")
        XCTAssertFalse(app.buttons["business.plans.buy.pro"].exists, "the running plan is not sold again")
        XCTAssertTrue(app.buttons["business.plans.buy.business"].exists)
        keepPages(app, name: "current-in-trial-uk-light", pages: 2)
        scrollToTop(app)
        app.buttons["business.plans.period.year"].tap()
        XCTAssertTrue(app.buttons["business.plans.buy.pro"].waitForExistence(timeout: 5))
        keepPages(app, name: "current-in-trial-year-uk-light", pages: 1)

        app = open("current_business", theme: "dark")
        XCTAssertTrue(app.buttons["business.plans.manage"].waitForExistence(timeout: 10))
        keepPages(app, name: "current-business-uk-dark", pages: 2)
    }

    @MainActor
    func testScreenSaysPlainlyThatNothingIsOnSaleYet() throws {
        let app = open("empty")
        let title = app.staticTexts["business.store.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "Тарифи ще не продаються")
        XCTAssertFalse(app.buttons["business.plans.period.year"].exists)
        XCTAssertFalse(app.buttons["business.plans.buy.pro"].isEnabled)
        keepPages(app, name: "not-on-sale-uk-light", pages: 2)
        scrollToTop(app)
        app.buttons["business.store.retry"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
    }

    // MARK: Boost

    @MainActor
    func testFreeBoostStates() throws {
        var app = open("boost_free")
        let start = app.buttons["business.boost.free.button"]
        XCTAssertTrue(scroll(to: start, in: app))
        keep(app, "boost-free-uk-light")
        start.tap()
        XCTAssertTrue(element("business.boost.free.done", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(start.exists)
        keep(app, "boost-done-uk-light")

        app = open("boost_contact")
        XCTAssertTrue(scroll(to: app.buttons["business.boost.free.contact"], in: app))
        XCTAssertTrue(element("business.boost.free.contact_note", in: app).exists)
        keep(app, "boost-contact-uk-light")

        app = open("boost_pending", theme: "dark")
        XCTAssertTrue(scroll(to: app.buttons["business.boost.buy"], in: app))
        XCTAssertFalse(app.buttons["business.boost.free.button"].isEnabled)
        XCTAssertTrue(element("business.boost.needs_approval", in: app).exists)
        keep(app, "boost-needs-approval-uk-dark")

        app = open("boost_used")
        XCTAssertTrue(scroll(to: app.buttons["business.boost.buy"], in: app))
        XCTAssertFalse(app.buttons["business.boost.free.button"].exists)
        keep(app, "boost-used-uk-light")
    }

    // MARK: Languages, dark mode, largest text, small phone

    @MainActor
    func testPicturesInLanguagesAndSizes() throws {
        let looks: [(state: String, language: String, theme: String, size: Size, width: Int?, pages: Int)] = [
            ("launch", "de", "light", .normal, nil, 3),
            ("launch", "en", "dark", .normal, nil, 3),
            ("launch", "uk", "dark", .normal, 320, 3),
            ("launch", "de", "light", .largest, nil, 13),
            ("trial", "en", "light", .normal, nil, 2),
            ("trial", "uk", "dark", .largest, nil, 6),
            ("current_business", "de", "light", .normal, nil, 2),
            ("boost_free", "de", "dark", .normal, nil, 2),
            ("boost_free", "de", "light", .largest, nil, 5),
            ("empty", "de", "dark", .normal, nil, 1)
        ]
        for look in looks {
            let app = open(look.state, language: look.language, theme: look.theme, size: look.size, width: look.width)
            let ready = look.state.hasPrefix("boost") ? app.otherElements["business.boost.card"] : app.buttons["business.plans.close"]
            XCTAssertTrue(ready.waitForExistence(timeout: 15), look.state)
            let width = look.width.map { "-\($0)pt" } ?? ""
            keepPages(app, name: "\(look.state)-\(look.language)-\(look.theme)\(look.size == .largest ? "-largest" : "")\(width)", pages: look.pages)
        }
    }

    // MARK: Helpers

    private func open(_ state: String, language: String = "uk", theme: String = "light", size: Size = .normal, width: Int? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-business-plans", "--sales-open", "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES", "--skip-feature-onboarding",
            "-selected_locale", language, "-AppleLanguages", "(\(language))", "-selectedTheme", theme, "-pending_initial_auth_entry", "NO",
            "-UIPreferredContentSizeCategoryName", size.rawValue
        ]
        app.launchEnvironment = ["UITESTS": "1", "UITEST_PLANS": state]
        if let width { app.launchEnvironment["UITEST_WIDTH"] = "\(width)" }
        app.launch()
        return app
    }

    private func element(_ id: String, in root: XCUIElement) -> XCUIElement {
        root.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func label(of id: String, in root: XCUIElement) -> String {
        let element = element(id, in: root)
        return element.waitForExistence(timeout: 5) ? element.label : ""
    }

    @MainActor
    private func scroll(to element: XCUIElement, in app: XCUIApplication) -> Bool {
        _ = element.waitForExistence(timeout: 8)
        for _ in 0..<10 {
            if element.exists, element.isHittable, element.frame.maxY < app.frame.maxY - 60 { return true }
            app.swipeUp(velocity: 400)
        }
        return element.exists && element.isHittable
    }

    @MainActor
    private func scrollToTop(_ app: XCUIApplication) {
        // Never past the top: that would pull the sheet down.
        let first = app.buttons["business.plans.period.month"].exists ? app.buttons["business.plans.period.month"] : app.buttons["business.store.retry"]
        for _ in 0..<8 where !first.isHittable { app.swipeDown() }
    }

    @MainActor
    private func keepPages(_ app: XCUIApplication, name: String, pages: Int) {
        for page in 1...pages {
            keep(app, "\(name)-\(page)")
            if page < pages {
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
                from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .default, thenHoldForDuration: 0.3)
            }
        }
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        // Cards rise into place when the screen opens.
        Thread.sleep(forTimeInterval: 1)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
