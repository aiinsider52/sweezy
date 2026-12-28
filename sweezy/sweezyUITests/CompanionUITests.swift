import XCTest

/// Exercises existing routes and persistence; mascot artwork must never intercept controls.
final class CompanionUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        // The simulator can be left in landscape between runs; every layout assertion assumes portrait.
        XCUIDevice.shared.orientation = .portrait
    }

    @MainActor
    func testDocumentProgressAndCompanionRoutes() throws {
        let app = launch()
        keep(app, "companion-home")
        app.buttons["home.myPlan"].tap()
        let documents = app.buttons["plan.documents"]
        reveal(documents, in: app)
        keep(app, "companion-plan")
        documents.tap()

        let progress = app.staticTexts["documents.progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        keep(app, "companion-documents")
        let toggle = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "documents.toggle.")).firstMatch
        reveal(toggle, in: app)
        // Accessibility converts screen coordinates through floating-point transforms.
        XCTAssertGreaterThanOrEqual(toggle.frame.width, 44 - 0.01)
        XCTAssertGreaterThanOrEqual(toggle.frame.height, 44 - 0.01)
        let before = progress.label
        toggle.tap()
        XCTAssertNotEqual(progress.label, before)
        keep(app, "companion-document-reaction")
        // Restore the document state after verifying a real persisted toggle.
        toggle.tap()
        XCTAssertEqual(progress.label, before)

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let ask = app.buttons["plan.ask"]
        reveal(ask, in: app)
        ask.tap()
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 10))
        keep(app, "companion-ask")
    }

    @MainActor
    func testLargeTextKeepsDocumentActionsReachable() throws {
        let app = launch(largeText: true)
        let plan = app.buttons["home.myPlan"]
        reveal(plan, in: app)
        keep(app, "companion-home-large-text")
        plan.tap()
        let documents = app.buttons["plan.documents"]
        reveal(documents, in: app)
        documents.tap()
        let toggle = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "documents.toggle.")).firstMatch
        reveal(toggle, in: app)
        XCTAssertGreaterThanOrEqual(toggle.frame.minX, 0)
        XCTAssertLessThanOrEqual(toggle.frame.maxX, app.frame.maxX)
        let expiry = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "documents.expiry.")).firstMatch
        reveal(expiry, in: app)
        XCTAssertLessThanOrEqual(expiry.frame.maxX, app.frame.maxX)
        keep(app, "companion-documents-large-text")
        expiry.tap()
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testIllustratedCityMainTabs() throws {
        let app = launch()
        keep(app, "city-home")
        for (tab, name) in [("tab.directory", "city-directory"), ("tab.map", "city-map"), ("tab.marketplace", "city-market")] {
            let button = app.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            let screen = app.descendants(matching: .any)[tab.replacingOccurrences(of: "tab.", with: "") + ".screen"]
            XCTAssertTrue(screen.waitForExistence(timeout: 10))
            // Tab transitions render asynchronously after the accessibility selection changes.
            let settled = expectation(description: "Tab transition finished")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { settled.fulfill() }
            wait(for: [settled], timeout: 2)
            keep(app, name)
        }
    }

    @MainActor
    func testCitySettingsAndRegistration() throws {
        let app = launch()
        app.buttons["tab.settings"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["settings.screen"].waitForExistence(timeout: 10))
        keep(app, "city-settings")
        let notifications = app.buttons["settings.notifications.open"]
        reveal(notifications, in: app)
        notifications.tap()
        keep(app, "city-notifications")
        app.terminate()

        let guest = launch()
        guest.buttons["tab.settings"].tap()
        let profile = guest.buttons["settings.profile"]
        reveal(profile, in: guest)
        profile.tap()
        let register = guest.buttons["auth.entry.createAccount"]
        reveal(register, in: guest)
        keep(guest, "city-auth")
        register.tap()
        XCTAssertTrue(guest.textFields["auth.registration.name"].waitForExistence(timeout: 10))
        XCTAssertFalse(guest.buttons["auth.registration.submit"].isEnabled)
        keep(guest, "city-registration")
    }

    @MainActor
    func testCitySecondaryScreens() throws {
        let routes = [
            ("--ui-test-cv-builder", "cv.builder.back", "city-cv"),
            ("--ui-test-email-verification", "auth.verify.code", "city-email"),
            ("--ui-test-jobs-gate", "careerHub.guestGate", "city-jobs"),
            ("--ui-test-trip-planner", "trip.planner.screen", "city-trip"),
            ("--ui-test-discovery", "swiss.discovery.back", "city-discovery"),
            ("--ui-test-network", "network.screen", "city-network"),
            ("--ui-test-career-tools", "journey.tool.careerHub", "city-tools"),
            ("--ui-test-article-layout", "guide.article.screen", "city-article")
        ]
        for (route, identifier, name) in routes {
            let app = XCUIApplication()
            app.launchArguments = [route, "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES",
                "--skip-feature-onboarding", "-selectedTheme", "light", "-AppleInterfaceStyle", "Light",
                "-selected_locale", "uk", "-AppleLanguages", "(uk)"]
            if route == "--ui-test-cv-builder" {
                app.launchArguments += ["-screenshotTab", "1", "-screenshotDirectoryWorkspace", "tools"]
            }
            // Earlier flows can persist a pending auth sheet that would cover this screen.
            app.launchArguments += ["-pending_initial_auth_entry", "NO"]
            app.launchEnvironment["UITESTS"] = "1"
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)[identifier].waitForExistence(timeout: 20), route)
            keep(app, name)
            app.swipeUp()
            keep(app, name + "-body")
            app.terminate()
        }
    }

    @MainActor
    func testCityFormsDoNotRequireSubmission() throws {
        for page in ["listing", "event", "templates", "checklists", "roadmap", "appointments", "language"] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-city-form", "--skip-feature-onboarding",
                "-selectedTheme", "light", "-AppleInterfaceStyle", "Light", "-selected_locale", "uk"]
            // Earlier flows can persist a pending auth sheet that would cover this screen.
            app.launchArguments += ["-pending_initial_auth_entry", "NO"]
            app.launchEnvironment["UITESTS"] = "1"
            app.launchEnvironment["CITY_TEST_PAGE"] = page
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)["city.form." + page].waitForExistence(timeout: 20))
            keep(app, "city-form-" + page)
            app.swipeUp()
            keep(app, "city-form-" + page + "-body")
            app.terminate()
        }
    }

    /// Sample events in every state; one is opened for changes. Nothing is saved and nothing is sent.
    @MainActor
    func testMyEventsAndEditing() throws {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-city-form", "--skip-feature-onboarding", "-pending_initial_auth_entry", "NO",
                "-selectedTheme", theme, "-AppleInterfaceStyle", theme == "dark" ? "Dark" : "Light", "-selected_locale", "uk"]
            app.launchEnvironment["UITESTS"] = "1"
            app.launchEnvironment["CITY_TEST_PAGE"] = "myevents"
            app.launch()
            let edit = app.buttons.matching(NSPredicate(format: "label == 'Редагувати'")).firstMatch
            XCTAssertTrue(edit.waitForExistence(timeout: 20))
            keep(app, "my-events-" + theme)
            app.swipeUp()
            keep(app, "my-events-middle-" + theme)
            app.swipeUp()
            app.swipeUp()
            keep(app, "my-events-end-" + theme)
            for _ in 0..<4 { app.swipeDown() }

            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Відхилені'")).firstMatch.tap()
            let fix = app.buttons["Виправити"]
            XCTAssertTrue(fix.waitForExistence(timeout: 5))
            keep(app, "my-events-rejected-" + theme)
            fix.tap()

            let save = app.buttons["events.edit.save"]
            XCTAssertTrue(save.waitForExistence(timeout: 10))
            XCTAssertFalse(save.isEnabled, "nothing was changed yet")
            keep(app, "event-edit-" + theme)
            guard theme == "light" else {
                app.swipeUp()
                keep(app, "event-edit-body-" + theme)
                app.terminate()
                continue
            }

            let title = app.descendants(matching: .any)["events.create.title"]
            title.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            app.typeText(" від трьох років")
            Thread.sleep(forTimeInterval: 0.8)
            keep(app, "event-edit-typing")
            XCTAssertTrue(save.isEnabled)
            XCTAssertEqual(save.label, "Зберегти й надіслати знову")
            XCTAssertTrue(app.staticTexts["Змінено: назва"].exists)

            app.swipeDown()
            app.swipeDown()
            // The page below the form has a close button of its own.
            try XCTUnwrap(app.buttons.matching(NSPredicate(format: "label == 'Закрити'")).allElementsBoundByIndex.last { $0.isHittable }).tap()
            let stay = app.alerts.buttons["Продовжити"]
            XCTAssertTrue(stay.waitForExistence(timeout: 5), "closing asks first")
            keep(app, "event-edit-discard")
            stay.tap()
            app.swipeUp()
            keep(app, "event-edit-body")
            app.swipeUp()
            keep(app, "event-edit-end")
            for _ in 0..<3 { app.swipeDown() }
            app.buttons["events.edit.undo"].tap()
            XCTAssertTrue(save.waitForExistence(timeout: 5))
            XCTAssertFalse(save.isEnabled, "undo leaves nothing to save")
            app.terminate()
        }
    }

    /// Without events the page invites to create the first one.
    @MainActor
    func testMyEventsWithoutEvents() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-city-form", "--skip-feature-onboarding", "-pending_initial_auth_entry", "NO",
            "-selectedTheme", "light", "-AppleInterfaceStyle", "Light", "-selected_locale", "uk"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launchEnvironment["CITY_TEST_PAGE"] = "noevents"
        app.launch()
        let first = app.buttons["Створити подію"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        keep(app, "my-events-empty")
    }

    /// Sample listings in every state; two are opened for changes. Nothing is saved and nothing is sent.
    @MainActor
    func testMyListingsAndEditing() throws {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-city-form", "--skip-feature-onboarding", "-pending_initial_auth_entry", "NO",
                "-selectedTheme", theme, "-AppleInterfaceStyle", theme == "dark" ? "Dark" : "Light", "-selected_locale", "uk"]
            app.launchEnvironment["UITESTS"] = "1"
            app.launchEnvironment["CITY_TEST_PAGE"] = "mylistings"
            app.launch()
            // By label: the identifier of the test page covers the ones on the page.
            let edits = app.buttons.matching(NSPredicate(format: "label == 'Редагувати'"))
            XCTAssertTrue(edits.firstMatch.waitForExistence(timeout: 20))
            keep(app, "my-listings-" + theme)
            app.swipeUp()
            keep(app, "my-listings-middle-" + theme)
            app.swipeUp()
            app.swipeUp()
            keep(app, "my-listings-end-" + theme)
            for _ in 0..<4 { app.swipeDown() }

            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Відхилені'")).firstMatch.tap()
            let fix = app.buttons["Виправити"]
            XCTAssertTrue(fix.waitForExistence(timeout: 5))
            keep(app, "my-listings-rejected-" + theme)
            fix.tap()
            let save = app.buttons["listings.edit.save"]
            XCTAssertTrue(save.waitForExistence(timeout: 10))
            XCTAssertFalse(save.isEnabled, "nothing was changed yet")
            XCTAssertTrue(app.staticTexts["Оголошення відхилено"].exists)
            keep(app, "listing-edit-rejected-" + theme)
            guard theme == "light" else {
                app.swipeUp()
                keep(app, "listing-edit-body-" + theme)
                app.terminate()
                continue
            }
            app.swipeDown(velocity: .fast)
            XCTAssertTrue(save.waitForNonExistence(timeout: 5), "without changes the form closes with a swipe")

            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Усі'")).firstMatch.tap()
            app.swipeUp()
            // The sofa: goods with photos and an amount.
            try XCTUnwrap(edits.allElementsBoundByIndex.last { $0.isHittable }).tap()
            XCTAssertTrue(save.waitForExistence(timeout: 10))
            keep(app, "listing-edit-light")
            let cover = app.buttons["Зробити обкладинкою"]
            for _ in 0..<3 where !cover.isHittable { app.swipeUp() }
            cover.tap()
            XCTAssertTrue(app.staticTexts["Змінено: фото"].waitForExistence(timeout: 5))
            keep(app, "listing-edit-cover")

            let price = app.textFields["listings.price"]
            for _ in 0..<4 where !price.isHittable { app.swipeUp() }
            price.tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3))
            XCTAssertEqual(save.label, "Далі: ціна")
            app.typeText("150")
            Thread.sleep(forTimeInterval: 0.8)
            keep(app, "listing-edit-typing")
            XCTAssertEqual(save.label, "Зберегти зміни")
            XCTAssertLessThanOrEqual(price.frame.maxY, save.frame.minY)
            XCTAssertTrue(app.staticTexts["Змінено: фото, ціна"].exists)

            for _ in 0..<4 { app.swipeDown() }
            keep(app, "listing-edit-changed")
            // The page below the form has a close button of its own.
            try XCTUnwrap(app.buttons.matching(NSPredicate(format: "label == 'Закрити'")).allElementsBoundByIndex.last { $0.isHittable }).tap()
            let stay = app.alerts.buttons["Продовжити"]
            XCTAssertTrue(stay.waitForExistence(timeout: 5), "closing asks first")
            stay.tap()
            app.buttons["listings.edit.undo"].tap()
            XCTAssertTrue(save.waitForExistence(timeout: 5))
            XCTAssertFalse(save.isEnabled, "undo leaves nothing to save")
            for _ in 0..<3 { app.swipeUp() }
            keep(app, "listing-edit-end")
            app.terminate()
        }
    }

    /// Without listings the page invites to create the first one, and asks what it is.
    @MainActor
    func testMyListingsWithoutListings() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-city-form", "--skip-feature-onboarding", "-pending_initial_auth_entry", "NO",
            "-selectedTheme", "light", "-AppleInterfaceStyle", "Light", "-selected_locale", "uk"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launchEnvironment["CITY_TEST_PAGE"] = "nolistings"
        app.launch()
        let first = app.buttons["Створити оголошення"]
        XCTAssertTrue(first.waitForExistence(timeout: 20))
        keep(app, "my-listings-empty")
        first.tap()
        let item = app.buttons["Продати товар"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Запропонувати послугу"].exists)
        keep(app, "my-listings-what")
        item.tap()
        XCTAssertTrue(app.buttons["marketplace.create.submit"].waitForExistence(timeout: 10))
        keep(app, "listing-form-item")
    }

    /// What is being typed stays above the bar with the button. Nothing is sent.
    @MainActor
    func testListingFieldStaysAboveTheButton() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-city-form", "--skip-feature-onboarding", "-pending_initial_auth_entry", "NO",
            "-selectedTheme", "light", "-AppleInterfaceStyle", "Light", "-selected_locale", "uk"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launchEnvironment["CITY_TEST_PAGE"] = "listing"
        app.launch()
        let submit = app.buttons["Опублікувати"]
        XCTAssertTrue(submit.waitForExistence(timeout: 20))
        for _ in 0..<4 { app.swipeUp() }
        keep(app, "listing-form-end")
        let fields = app.textFields.allElementsBoundByIndex.filter { $0.isHittable }
        let last = try XCTUnwrap(fields.last)
        XCTAssertLessThanOrEqual(last.frame.maxY, submit.frame.minY)
        last.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("A")
        Thread.sleep(forTimeInterval: 0.8)
        keep(app, "listing-form-typing")
        XCTAssertLessThanOrEqual(last.frame.maxY, submit.frame.minY)
    }

    /// The button at the bottom leads through what is missing and becomes "publish". Nothing is sent.
    @MainActor
    func testCreateEventLeadsToPublish() throws {
        for theme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-city-form", "--skip-feature-onboarding", "-pending_initial_auth_entry", "NO",
                "-selectedTheme", theme, "-AppleInterfaceStyle", theme == "dark" ? "Dark" : "Light", "-selected_locale", "uk"]
            app.launchEnvironment["UITESTS"] = "1"
            app.launchEnvironment["CITY_TEST_PAGE"] = "event"
            app.launch()
            // By label: the identifier of the test page covers the ones in the bar.
            let next = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Далі: '")).firstMatch
            let publish = app.buttons["Опублікувати подію"]
            XCTAssertTrue(next.waitForExistence(timeout: 20))
            keep(app, "event-form-empty-" + theme)
            if theme == "dark" {
                app.swipeUp()
                keep(app, "event-form-empty-body-" + theme)
                app.terminate()
                continue
            }
            for (text, name) in [("Мовний клуб у Вінтертурі", "title"), ("Winterthur", "city"),
                                 ("Говоримо німецькою за кавою, приходь з друзями.", "about"),
                                 ("@klub", "contact"), ("Олена", "organizer")] {
                next.tap()
                XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "nothing to type into for " + name)
                app.typeText(text)
                // Long enough for the page to bring the field out from under the bar.
                Thread.sleep(forTimeInterval: 0.8)
                keep(app, "event-form-" + name)
            }
            XCTAssertTrue(publish.waitForExistence(timeout: 5))
            XCTAssertTrue(publish.isEnabled)
            keep(app, "event-form-ready")
            app.terminate()
        }
    }

    /// The version without sales: no price, no way to buy, and a plain word instead of the paywall.
    @MainActor
    func testNothingIsForSale() throws {
        for (theme, locale, more) in [("light", "uk", [String]()), ("dark", "de", []), ("light", "en", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            let app = XCUIApplication()
            app.launchArguments = ["-screenshotPaywall", "YES", "-selectedTheme", theme, "-AppleInterfaceStyle", theme == "dark" ? "Dark" : "Light",
                "-selected_locale", locale, "-pending_initial_auth_entry", "NO"] + more
            app.launchEnvironment["UITESTS"] = "1"
            app.launch()
            XCTAssertTrue(app.buttons["limit.close"].waitForExistence(timeout: 20))
            XCTAssertTrue(app.buttons["limit.close"].isHittable)
            XCTAssertTrue(app.staticTexts["limit.title"].exists)
            for id in ["subscription.purchase", "subscription.restore", "subscription.close"] { XCTAssertFalse(app.buttons[id].exists, id) }
            keep(app, "no-sale-limit-\(locale)")
            app.terminate()
        }
        let app = XCUIApplication()
        app.launchArguments = ["-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES", "--skip-feature-onboarding", "-selected_locale", "uk", "-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["home.myPlan"].waitForExistence(timeout: 20))
        for _ in 0..<8 { app.swipeUp(velocity: .fast) }
        XCTAssertFalse(app.buttons["home.plusCard"].exists)
        keep(app, "no-sale-home-end")
        app.terminate()
        app.launchArguments = ["--ui-test-discovery", "-selected_locale", "uk", "-pending_initial_auth_entry", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["swiss.discovery.back"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["swiss.discovery.hidden"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["PLUS"].exists)
        keep(app, "no-sale-discovery")
    }

    @MainActor
    func testPaywallFitsViewportAndKeepsLegalReachable() throws {
        for (name, theme, large) in [("light", "light", false), ("dark", "dark", false), ("large", "light", true)] {
            let app = XCUIApplication()
            app.launchArguments = ["-screenshotPaywall", "YES", "--sales-open", "-selectedTheme", theme,
                "-AppleInterfaceStyle", theme == "dark" ? "Dark" : "Light", "-selected_locale", "uk"]
            if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
            // Earlier flows can persist a pending auth sheet that would cover this screen.
            app.launchArguments += ["-pending_initial_auth_entry", "NO"]
            app.launchEnvironment["UITESTS"] = "1"
            app.launch()
            let purchase = app.buttons["subscription.purchase"]
            XCTAssertTrue(purchase.waitForExistence(timeout: 20))
            for control in [purchase, app.buttons["subscription.restore"], app.buttons["subscription.close"]] {
                XCTAssertTrue(control.isHittable)
                XCTAssertGreaterThanOrEqual(control.frame.minX, -0.5)
                XCTAssertLessThanOrEqual(control.frame.maxX, app.frame.maxX + 0.5)
                XCTAssertLessThanOrEqual(control.frame.maxY, app.frame.maxY)
            }
            XCTAssertLessThan(purchase.frame.height, app.frame.height * 0.25)
            keep(app, "polish-paywall-" + name)
            let privacy = app.buttons["subscription.privacy"]
            for _ in 0..<12 {
                if privacy.exists && privacy.isHittable && privacy.frame.maxY < purchase.frame.minY { break }
                app.swipeUp()
            }
            XCTAssertTrue(privacy.isHittable)
            XCTAssertGreaterThanOrEqual(privacy.frame.minX, -0.5)
            XCTAssertLessThanOrEqual(privacy.frame.maxX, app.frame.maxX + 0.5)
            XCTAssertLessThan(privacy.frame.maxY, purchase.frame.minY)
            keep(app, "polish-paywall-" + name + "-plans")
            app.terminate()
        }
    }

    @MainActor
    private func launch(largeText: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES",
            "-pending_initial_auth_entry", "NO", "--skip-feature-onboarding",
            "-selected_locale", "uk", "-AppleLanguages", "(uk)",
            "-selectedTheme", largeText ? "dark" : "light",
            "-AppleInterfaceStyle", largeText ? "Dark" : "Light"
        ]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        XCTAssertTrue(app.buttons["home.myPlan"].waitForExistence(timeout: 20))
        return app
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        // Slow CI simulators may still be pushing the destination screen.
        _ = element.waitForExistence(timeout: 8)
        for _ in 0..<10 {
            if !element.exists { app.swipeUp(); continue }
            let tab = app.buttons["tab.home"]
            let bottom = tab.exists ? tab.frame.minY - 12 : app.frame.maxY - 40
            let requiredBottom = element.frame.height > bottom - 120 ? element.frame.midY : element.frame.maxY
            if element.exists && element.isHittable && element.frame.midY > 100 && requiredBottom < bottom { return }
            if element.exists && element.frame.midY < 100 { app.swipeDown() }
            else { app.swipeUp() }
        }
        XCTAssertTrue(element.isHittable, "Expected an accessible, unobstructed control: \(element)")
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
