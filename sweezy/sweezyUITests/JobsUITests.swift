import XCTest

/// The job search with invented vacancies; nothing is sent.
final class JobsUITests: XCTestCase {
    private static let largestText = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(_ screen: String, theme: String = "light", language: String = "uk", textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-job-\(screen)", "--skip-feature-onboarding", "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES", "-pending_initial_auth_entry", "NO",
            "-selected_locale", language, "-AppleLanguages", "(\(language))", "-AppleLocale", language == "uk" ? "uk_UA" : "\(language)_CH",
            "-selectedTheme", theme, "-AppleInterfaceStyle", theme == "dark" ? "Dark" : "Light", "-festiveSeason", "off"
        ]
        if let textSize { app.launchArguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func keep(_ name: String, after seconds: TimeInterval = 0.8) {
        Thread.sleep(forTimeInterval: seconds)
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "jobs-" + name
        picture.lifetime = .keepAlways
        add(picture)
    }

    @MainActor
    private func find(_ id: String, in app: XCUIApplication, scrolls: Int = 14) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        _ = element.waitForExistence(timeout: 6)
        for _ in 0..<scrolls where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        return element
    }

    @MainActor
    private func open(_ job: String, in app: XCUIApplication) {
        let card = find("jobs.card.sample-\(job)", in: app)
        XCTAssertTrue(card.isHittable, job)
        card.tap()
        XCTAssertTrue(app.buttons["jobs.detail.close"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func tap(_ id: String, in app: XCUIApplication, line: UInt = #line) {
        let element = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 8), id, line: line)
        element.tap()
    }

    // MARK: Searching

    @MainActor
    func testSearchFiltersAndSaving() throws {
        let app = launch("search")
        XCTAssertTrue(app.buttons["careerHub.primaryAction"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["jobs.card.sample-kitchen"].waitForExistence(timeout: 8))
        keep("list")
        let field = app.textFields["jobs.search.field"]
        field.tap()
        field.typeText("кух")
        keep("suggestions")
        tap("jobs.suggestion.kitchen_help", in: app)
        XCTAssertTrue(app.buttons["jobs.card.sample-hotel"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["jobs.card.sample-kitchen"].exists)
        tap("jobs.alert.add", in: app)
        keep("alert-added", after: 1.4)
        if app.buttons["jobs.alerts.close"].exists { app.buttons["jobs.alerts.close"].tap() } else if !app.buttons["jobs.filters"].isHittable { app.swipeDown(velocity: .fast) }
        tap("jobs.search.clear", in: app)
        tap("jobs.filters", in: app)
        XCTAssertTrue(app.buttons["jobs.filters.show"].waitForExistence(timeout: 5))
        keep("filters")
    }

    @MainActor
    func testAVacancyFromTopToBottom() throws {
        let app = launch("search")
        open("hotel", in: app)
        keep("detail-1", after: 1.2)
        for page in 2...4 {
            app.swipeUp()
            keep("detail-\(page)")
        }
        XCTAssertTrue(app.buttons["jobs.detail.kit"].isHittable)
        app.swipeDown(); app.swipeDown(); app.swipeDown(); app.swipeDown()
        tap("jobs.detail.save", in: app)
        app.buttons["jobs.detail.close"].tap()
        tap("jobs.tab.mine", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["jobs.mine.row.sample-hotel"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testOneTapPutsASkillIntoTheCV() throws {
        let app = launch("search")
        open("warehouse", in: app)
        app.swipeUp(velocity: .slow)
        let add = find("jobs.fit.add.forklift", in: app)
        XCTAssertTrue(add.isHittable)
        add.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        keep("fit-question")
        app.alerts.firstMatch.buttons["Так, додати"].tap()
        let undo = app.buttons["jobs.notice.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertTrue(add.waitForNonExistence(timeout: 5))
        keep("fit-added")
        undo.tap()
        XCTAssertTrue(app.descendants(matching: .any)["jobs.fit.add.forklift"].waitForExistence(timeout: 5))
    }

    // MARK: Applying

    @MainActor
    func testApplyingInsideSweezy() throws {
        let app = launch("search")
        open("kitchen", in: app)
        app.buttons["jobs.detail.kit"].tap()
        XCTAssertTrue(app.buttons["jobs.apply.paper"].waitForExistence(timeout: 8))
        keep("apply-1-cv", after: 1.5)
        app.buttons["jobs.apply.next"].tap()
        tap("jobs.apply.letter.ai", in: app)
        let consent = app.alerts.firstMatch
        if consent.waitForExistence(timeout: 3) { consent.buttons.element(boundBy: consent.buttons.count - 1).tap() }
        let gap = app.buttons["jobs.apply.gap"]
        XCTAssertTrue(gap.waitForExistence(timeout: 10), "An open place in the letter has to be named")
        keep("apply-2-letter")
        // Neither the button nor the step at the top leads past an open place.
        app.buttons["jobs.apply.next"].tap()
        app.buttons["jobs.apply.step.send"].tap()
        XCTAssertFalse(app.switches["jobs.apply.consent"].waitForExistence(timeout: 2))
        XCTAssertTrue(gap.exists)
        gap.tap()
        // A new simulator explains its keyboard first.
        if app.buttons["Continue"].waitForExistence(timeout: 2) { app.buttons["Continue"].tap() }
        app.typeText("sofort")
        XCTAssertTrue(gap.waitForNonExistence(timeout: 5), "Typing replaces the marked place")
        keep("apply-2-typing")
        app.buttons["jobs.apply.keyboard.done"].tap()
        tap("jobs.apply.next", in: app)
        let agree = find("jobs.apply.consent", in: app)
        XCTAssertTrue(agree.isHittable)
        XCTAssertFalse(app.buttons["jobs.apply.next"].isEnabled, "Nothing goes out without the consent")
        keep("apply-3-inapp")
        app.switches["jobs.apply.consent"].switches.firstMatch.tap()
        app.swipeUp()
        keep("apply-3-inapp-ready")
        XCTAssertTrue(app.buttons["jobs.apply.next"].isEnabled)
        app.buttons["jobs.apply.next"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["jobs.apply.done"].waitForExistence(timeout: 10))
        keep("apply-done", after: 1.2)
        app.buttons["jobs.apply.done.mine"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["jobs.mine.row.sample-kitchen"].waitForExistence(timeout: 8))
        keep("mine-after")
    }

    @MainActor
    func testSendingIsNotOfferedWhileTheServerHasItOff() throws {
        let app = launch("closed")
        open("kitchen", in: app)
        XCTAssertTrue(app.buttons["jobs.detail.write"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["jobs.detail.kit"].exists)
        for _ in 0..<3 { app.swipeUp() }
        keep("detail-not-yet")
    }

    @MainActor
    func testApplyingByMail() throws {
        let app = launch("search")
        open("hotel", in: app)
        app.buttons["jobs.detail.kit"].tap()
        XCTAssertTrue(app.buttons["jobs.apply.paper"].waitForExistence(timeout: 8))
        app.buttons["jobs.apply.next"].tap()
        XCTAssertTrue(app.textViews["jobs.apply.letter"].waitForExistence(timeout: 5))
        keep("apply-2-empty")
        app.buttons["jobs.apply.next"].tap()
        keep("apply-3-mail")
        app.buttons["jobs.apply.next"].tap()
        // The simulator has no mail account, so the files go to the share sheet and the app asks afterwards.
        keep("apply-mail-share", after: 2.5)
    }

    @MainActor
    func testApplyingOnAPageEndsWithAQuestion() throws {
        let app = launch("search")
        open("warehouse", in: app)
        app.buttons["jobs.detail.kit"].tap()
        XCTAssertTrue(app.buttons["jobs.apply.paper"].waitForExistence(timeout: 8))
        app.buttons["jobs.apply.next"].tap()
        app.buttons["jobs.apply.next"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["jobs.apply.form.save"].waitForExistence(timeout: 5))
        keep("apply-3-form")
        app.buttons["jobs.apply.next"].tap()
        let close = app.buttons["Close"].exists ? app.buttons["Close"] : app.buttons.matching(NSPredicate(format: "label IN %@", ["Done", "Close", "Закрити", "Готово"])).firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        keep("apply-page", after: 1.5)
        close.tap()
        XCTAssertTrue(app.buttons["jobs.return.yes"].waitForExistence(timeout: 8))
        keep("return")
        app.buttons["jobs.return.yes"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["jobs.apply.done"].waitForExistence(timeout: 8))
        keep("apply-noted", after: 1.2)
    }

    // MARK: Own vacancies

    @MainActor
    func testOwnVacancies() throws {
        let app = launch("mine")
        XCTAssertTrue(app.buttons["jobs.mine.sent"].waitForExistence(timeout: 20))
        keep("mine-sent")
        app.buttons["jobs.mine.next.sample-warehouse"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["jobs.ask.field"].waitForExistence(timeout: 5))
        keep("mine-ask")
        app.buttons["paperwork.sheet.close"].tap()
        tap("jobs.mine.saved", in: app)
        keep("mine-saved")
        tap("jobs.mine.archive", in: app)
        keep("mine-archive")
        XCTAssertTrue(app.buttons["jobs.tracker.report"].exists)
    }

    @MainActor
    func testTheQuestionComesAfterARestart() throws {
        let app = launch("return")
        XCTAssertTrue(app.buttons["jobs.return.no"].waitForExistence(timeout: 20))
        app.buttons["jobs.return.no"].tap()
        XCTAssertTrue(app.buttons["jobs.return.no"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["jobs.filters"].isHittable)
    }

    @MainActor
    func testEmployerPages() throws {
        let app = launch("employer")
        XCTAssertTrue(app.buttons["jobs.employer.application.row-1"].waitForExistence(timeout: 20))
        keep("employer")
        app.buttons["jobs.employer.application.row-1"].tap()
        XCTAssertTrue(app.buttons["jobs.candidate.cv"].waitForExistence(timeout: 5))
        keep("employer-candidate")
        app.buttons["paperwork.sheet.close"].tap()
        tap("jobs.employer.new", in: app)
        let title = app.textFields["jobs.vacancy.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap(); title.typeText("Koch")
        app.textFields["jobs.vacancy.place"].tap(); app.textFields["jobs.vacancy.place"].typeText("Bern")
        XCTAssertFalse(app.buttons["jobs.vacancy.next"].isEnabled, "The canton is not guessed")
        app.descendants(matching: .any)["jobs.employer.area"].firstMatch.tap()
        app.buttons["Bern"].firstMatch.tap()
        keep("employer-new-1")
        app.buttons["jobs.vacancy.next"].tap()
        keep("employer-new-2")
        app.buttons["jobs.vacancy.next"].tap()
        XCTAssertFalse(app.buttons["jobs.vacancy.next"].isEnabled)
        keep("employer-new-3")
    }

    // MARK: States and looks

    @MainActor
    func testStates() throws {
        for (screen, id) in [("guest", "careerHub.guestGate"), ("nocv", "careerHub.primaryAction"), ("old", "jobs.card.sample-kitchen"), ("none", "jobs.state.empty"),
                             ("down", "jobs.state.action"), ("offline", "jobs.card.sample-kitchen")] {
            let app = launch(screen)
            XCTAssertTrue(app.descendants(matching: .any)[id].firstMatch.waitForExistence(timeout: 20), screen)
            keep("state-\(screen)")
            app.terminate()
        }
    }

    @MainActor
    func testVacancyWithoutACV() throws {
        let app = launch("nocv")
        open("warehouse", in: app)
        XCTAssertTrue(find("jobs.fit.create_cv", in: app).isHittable)
        keep("detail-no-cv")
    }

    @MainActor
    func testLooks() throws {
        for (language, theme) in [("de", "light"), ("en", "dark"), ("uk", "dark")] { try look(language: language, theme: theme) }
    }

    @MainActor
    func testLargestText() throws { try look(language: "de", theme: "light", textSize: Self.largestText) }

    @MainActor
    private func look(language: String, theme: String, textSize: String? = nil) throws {
        let name = [language, theme, textSize == nil ? nil : "xxxl"].compactMap { $0 }.joined(separator: "-")
        var app = launch("search", theme: theme, language: language, textSize: textSize)
        XCTAssertTrue(app.descendants(matching: .any)["careerHub.primaryAction"].firstMatch.waitForExistence(timeout: 20))
        keep("\(name)-list")
        if textSize != nil { app.swipeUp(); keep("\(name)-list-2") }
        open("warehouse", in: app)
        keep("\(name)-detail", after: 1.2)
        app.swipeUp()
        keep("\(name)-detail-2")
        app.buttons["jobs.detail.kit"].tap()
        XCTAssertTrue(app.buttons["jobs.apply.next"].waitForExistence(timeout: 8))
        keep("\(name)-apply-1", after: 1.5)
        app.buttons["jobs.apply.next"].tap()
        keep("\(name)-apply-2")
        app.buttons["jobs.apply.next"].tap()
        keep("\(name)-apply-3")
        app.terminate()
        app = launch("mine", theme: theme, language: language, textSize: textSize)
        XCTAssertTrue(app.buttons["jobs.mine.sent"].waitForExistence(timeout: 20))
        keep("\(name)-mine")
        app.terminate()
        app = launch("employer", theme: theme, language: language, textSize: textSize)
        XCTAssertTrue(app.descendants(matching: .any)["jobs.employer.company"].waitForExistence(timeout: 20))
        keep("\(name)-employer")
        app.terminate()
    }
}
