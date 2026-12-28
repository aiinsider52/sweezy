import XCTest

final class BusinessUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testBusinessOnboardingRequiresStoryBeforeContinuing() throws {
        let app = launch(["--ui-test-business-onboarding"])

        let start = app.buttons["business.onboarding.start"]
        XCTAssertTrue(scrollToElement(start, in: app))
        keepScreenshot(app, name: "business-onboarding-intro")
        start.tap()

        let next = app.buttons["business.onboarding.next"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        XCTAssertTrue(next.isEnabled, "Kind and category have defaults")
        let business = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Бізнес,'")).firstMatch
        let specialist = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Спеціаліст'")).firstMatch
        XCTAssertTrue(business.isSelected, "Business is the default kind")
        specialist.tap()
        XCTAssertTrue(specialist.isSelected)
        XCTAssertFalse(business.isSelected)
        keepScreenshot(app, name: "business-onboarding-identity")
        next.tap()

        XCTAssertFalse(next.isEnabled, "Name and description are required")
        let name = app.textFields["Назва"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Олена Шевчук")
        let story = app.textFields["Що ти робиш, для кого і чому тобі можна довіряти"]
        story.tap()
        story.typeText("Присяжні переклади документів для Gemeinde і SEM.")
        keepScreenshot(app, name: "business-onboarding-story")
        XCTAssertTrue(next.isEnabled)
    }

    /// The little shop is rebuilt for the trade that is picked: every trade has its own.
    @MainActor
    func testShopFollowsTheTrade() throws {
        for (theme, season) in [("light", "on"), ("dark", "off")] {
            let app = launch(["--ui-test-business-registration", "-festiveSeason", season], theme: theme)
            let start = app.buttons["business.welcome.start"]
            XCTAssertTrue(start.waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 2)
            keepScreenshot(app, name: "shop-welcome-\(theme)")
            start.tap()
            let trades = ["beauty", "food", "health", "legal", "translation", "finance", "education", "it",
                          "repair", "cleaning", "moving", "auto", "retail", "events", "community", "other"]
            for trade in trades {
                let tile = app.buttons["business.category.\(trade)"]
                XCTAssertTrue(tile.waitForExistence(timeout: 5), trade)
                if !tile.isHittable { app.swipeUp(velocity: .slow) }
                tile.tap()
                XCTAssertTrue(tile.isSelected, trade)
                Thread.sleep(forTimeInterval: 0.9)
                keepScreenshot(app, name: "shop-\(trade)-\(theme)")
            }
            app.terminate()
        }
    }

    /// Address in parts and a phone with a calling code. Nothing is sent.
    @MainActor
    func testRegistrationAsksForAddressAndPhoneInParts() throws {
        for theme in ["light", "dark"] {
            let app = launch(["--ui-test-business-registration"], theme: theme)
            let start = app.buttons["business.welcome.start"]
            XCTAssertTrue(start.waitForExistence(timeout: 20))
            start.tap()
            let next = app.buttons["business.reg.next"]
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            next.tap()
            XCTAssertTrue(app.textFields["business.reg.name"].waitForExistence(timeout: 5))
            XCTAssertEqual(next.label, "Далі: назва")
            next.tap()
            app.typeText("Salon Olena")
            XCTAssertEqual(next.label, "Далі: опис")
            next.tap()
            app.typeText("Haarschnitt, Farbe und Styling direkt am See.")
            next.tap()

            let postcode = app.textFields["business.reg.postcode"]
            XCTAssertTrue(postcode.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 1.2)
            keepScreenshot(app, name: "reg-place-empty-\(theme)")
            XCTAssertEqual(next.label, "Далі: індекс")
            next.tap()
            app.typeText("93207")
            XCTAssertEqual(postcode.value as? String, "9320", "a Swiss postcode has four digits")
            // The map names the town; without a connection it is typed.
            let town = app.textFields["business.reg.town"]
            let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Arbon'"), object: town)
            if XCTWaiter.wait(for: [found], timeout: 8) != .completed {
                town.tap()
                app.typeText("Arbon")
            }
            XCTAssertEqual(next.label, "Далі: вулиця")
            next.tap()
            app.typeText("Teststrasse 3")
            Thread.sleep(forTimeInterval: 1)
            keepScreenshot(app, name: "reg-place-address-\(theme)")
            XCTAssertLessThanOrEqual(app.textFields["business.reg.street"].frame.maxY, next.frame.minY, "the street stays above the button")
            XCTAssertEqual(next.label, "Далі: ім’я та прізвище")
            next.tap()
            app.typeText("Olena")
            XCTAssertEqual(next.label, "Далі: ім’я та прізвище", "one name is not enough")
            app.typeText(" Test")
            XCTAssertEqual(next.label, "Далі: телефон")
            next.tap()
            app.typeText("087777777")
            XCTAssertTrue(app.staticTexts["phone.hint"].waitForExistence(timeout: 3))
            Thread.sleep(forTimeInterval: 1.2)
            keepScreenshot(app, name: "reg-place-phone-\(theme)")
            XCTAssertLessThanOrEqual(app.staticTexts["phone.hint"].frame.maxY, next.frame.minY, "the hint stays above the button")
            XCTAssertEqual(next.label, "Далі: телефон")
            app.typeText("7")
            XCTAssertFalse(app.staticTexts["phone.hint"].exists)
            XCTAssertEqual(next.label, "Надіслати на перевірку")

            let code = app.buttons["phone.code"]
            code.tap()
            XCTAssertTrue(app.staticTexts["Код країни"].waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.6)
            keepScreenshot(app, name: "reg-codes-\(theme)")
            app.buttons.matching(NSPredicate(format: "label CONTAINS '+380'")).firstMatch.tap()
            XCTAssertTrue((code.value as? String ?? "").contains("+380"))
            Thread.sleep(forTimeInterval: 0.8)
            keepScreenshot(app, name: "reg-place-ready-\(theme)")

            app.buttons["business.reg.contact_kind"].tap()
            XCTAssertTrue(app.textFields["business.reg.email"].waitForExistence(timeout: 3))
            XCTAssertEqual(next.label, "Далі: пошта")
            app.terminate()
        }
    }

    /// Without an account the business side explains what is missing instead of failing.
    @MainActor
    func testGuestIsAskedForAnAccountFirst() throws {
        let app = launch(["-screenshotTab", "5"])
        let business = app.buttons["business.mode.business"]
        XCTAssertTrue(business.waitForExistence(timeout: 20))
        for _ in 0..<6 where !business.isHittable { app.swipeUp(velocity: .slow) }
        business.tap()

        let register = app.buttons["business.guest.register"]
        XCTAssertTrue(register.waitForExistence(timeout: 8), "a guest sees the way in")
        XCTAssertFalse(app.staticTexts["Не вдалося завантажити. Перевір інтернет."].exists)
        Thread.sleep(forTimeInterval: 2)
        keepScreenshot(app, name: "guest-business")
        register.tap()
        XCTAssertTrue(app.buttons["auth.entry.createAccount"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
        keepScreenshot(app, name: "guest-register")
        app.buttons["auth.entry.close"].tap()
        XCTAssertTrue(register.waitForExistence(timeout: 5))
        app.buttons["business.guest.sign_in"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        keepScreenshot(app, name: "guest-sign-in")
        app.swipeDown(velocity: .fast)
        let later = app.buttons["business.welcome.later"]
        XCTAssertTrue(later.waitForExistence(timeout: 5))
        for _ in 0..<3 where !later.isHittable { app.swipeDown(velocity: .fast) }
        later.tap()
        XCTAssertTrue(business.waitForExistence(timeout: 8), "back in the usual app")
    }

    @MainActor
    func testBusinessPlansShowBothPaidTiers() throws {
        let app = launch(["--ui-test-business-plans"])
        XCTAssertTrue(app.buttons["business.plans.buy.pro"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["business.plans.buy.business"].exists)
        keepScreenshot(app, name: "business-plans")
    }

    /// Needs the local seed backend (see BusinessUITests notes); skipped everywhere else.
    @MainActor
    func testDirectoryOpensBusinessPage() throws {
        try XCTSkipUnless(localBackendIsRunning(), "Local seed backend on 127.0.0.1:8765 is not running")
        let app = launch(["-screenshotTab", "3", "-screenshotMarketMode", "businesses"])

        XCTAssertTrue(app.staticTexts["Каталог"].waitForExistence(timeout: 20))
        keepScreenshot(app, name: "business-directory")
        let card = app.buttons.containing(NSPredicate(format: "label BEGINSWITH 'Борщ & Kaffee'")).firstMatch
        app.swipeUp()
        keepScreenshot(app, name: "business-directory-list")
        app.swipeDown()

        XCTAssertTrue(scrollToElement(card, in: app))
        card.tap()
        XCTAssertTrue(app.buttons["business.page.book"].waitForExistence(timeout: 15))
        keepScreenshot(app, name: "business-page-top")
        app.swipeUp()
        keepScreenshot(app, name: "business-page-offers")
        app.swipeUp()
        app.swipeUp()
        keepScreenshot(app, name: "business-page-reviews")
    }

    /// Needs the local seed backend; business pages with an address appear among map places.
    @MainActor
    func testMapListsBusinessPlaces() throws {
        try XCTSkipUnless(localBackendIsRunning(), "Local seed backend on 127.0.0.1:8765 is not running")
        let app = launch(["-screenshotTab", "2"])
        let business = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'UA Business Club' OR label CONTAINS 'Борщ'")).firstMatch
        XCTAssertTrue(business.waitForExistence(timeout: 25))
        keepScreenshot(app, name: "business-map")
    }

    /// Needs the local seed backend plus `TEST_RUNNER_UITEST_ACCESS_TOKEN` / `TEST_RUNNER_UITEST_USER_ID`.
    @MainActor
    func testOwnerDashboardShowsGrowthTools() throws {
        let environment = ProcessInfo.processInfo.environment
        guard localBackendIsRunning(), let token = environment["UITEST_ACCESS_TOKEN"], let userID = environment["UITEST_USER_ID"] else {
            throw XCTSkip("Local seed backend session is not configured")
        }
        let app = launch(["--ui-test-business-dashboard"], environment: ["UITEST_ACCESS_TOKEN": token, "UITEST_USER_ID": userID])

        let growth = app.buttons["Просування"]
        XCTAssertTrue(growth.waitForExistence(timeout: 20))
        growth.tap()
        XCTAssertTrue(app.staticTexts["Статистика"].waitForExistence(timeout: 10))
        keepScreenshot(app, name: "business-owner-growth")
        app.swipeUp()
        keepScreenshot(app, name: "business-owner-boost")
        app.swipeDown()
        app.swipeDown()
        growth.swipeLeft()
        for tab in ["Акції", "Відгуки"] {
            let button = app.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 5))
            button.tap()
            // Let the tab cross-fade settle before capturing.
            Thread.sleep(forTimeInterval: 1)
            keepScreenshot(app, name: "business-owner-\(tab == "Акції" ? "offers" : "reviews")")
        }
    }

    /// The new service as a ticket: the bar leads from the name to the price, and a price may be open or a range.
    @MainActor
    func testNewServiceNeedsANameAndAPrice() throws {
        for (theme, season) in [("dark", "on"), ("light", "off")] {
            let app = launch(["--ui-test-business-service", "-festiveSeason", season], theme: theme)
            let next = app.buttons["business.service.next"]
            XCTAssertTrue(next.waitForExistence(timeout: 20))
            XCTAssertEqual(next.label, "Далі: назва")
            Thread.sleep(forTimeInterval: 2)
            keepScreenshot(app, name: "suggest-service-empty-\(theme)")

            next.tap()
            let title = app.descendants(matching: .any)["business.service.title"].firstMatch
            waitForFocus(title)
            title.typeText("Стрижка й укладка")
            XCTAssertEqual(next.label, "Далі: ціна")
            next.tap()
            let price = app.textFields["business.service.price"]
            waitForFocus(price)
            price.typeText("79,955")
            XCTAssertEqual(price.value as? String, "79,95")
            let submit = app.buttons["business.service.submit"]
            XCTAssertTrue(submit.waitForExistence(timeout: 5))
            keepScreenshot(app, name: "suggest-service-price-\(theme)")

            app.buttons["business.service.price.range"].tap()
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            let upper = app.textFields["business.service.upperPrice"]
            upper.tap()
            waitForFocus(upper)
            upper.typeText("60")
            XCTAssertTrue(app.staticTexts["business.service.price.hint"].waitForExistence(timeout: 5), "120 to 60 is not a range")
            XCTAssertFalse(submit.exists)
            upper.typeText(XCUIKeyboardKey.delete.rawValue + XCUIKeyboardKey.delete.rawValue + "120")
            XCTAssertTrue(submit.waitForExistence(timeout: 5))

            // Above the keyboard, which goes away with the first scroll.
            let page = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            page.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)))
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            XCTAssertTrue(scrollToElement(app.buttons["business.service.length.90"], in: app))
            app.buttons["business.service.length.90"].tap()
            app.buttons["business.service.length.more"].tap()
            XCTAssertEqual(app.staticTexts["business.service.length"].label, "1 год 45 хв")
            XCTAssertTrue(scrollToElement(app.buttons["business.service.place.mobile"], in: app))
            app.buttons["business.service.place.mobile"].tap()
            XCTAssertTrue(app.buttons["business.service.place.mobile"].isSelected)
            keepScreenshot(app, name: "suggest-service-middle-\(theme)")
            app.swipeUp()
            keepScreenshot(app, name: "suggest-service-end-\(theme)")
            // Not once more than needed: at the top a pull would close the sheet.
            let stub = app.buttons["business.service.stub"]
            for _ in 0..<6 where !stub.isHittable { app.swipeDown() }
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertTrue(submit.exists && submit.isEnabled)
            keepScreenshot(app, name: "suggest-service-filled-\(theme)")

            app.buttons["business.service.price.agreed"].tap()
            XCTAssertFalse(price.exists)
            XCTAssertTrue(submit.isEnabled)
            app.terminate()
        }
    }

    /// A refusal is told on the form and loses nothing; the second try is saved and the form closes by itself.
    @MainActor
    func testNewServiceTellsWhatTheServerSaid() throws {
        let app = launch(["--ui-test-business-service", "-festiveSeason", "on"], theme: "dark")
        let title = app.descendants(matching: .any)["business.service.title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20))
        app.buttons["business.service.next"].tap()
        waitForFocus(title)
        title.typeText("Стрижка")
        // The bar brings the price above the keyboard.
        app.buttons["business.service.next"].tap()
        waitForFocus(app.textFields["business.service.price"])
        app.buttons["business.service.price.agreed"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "nothing is left to type")
        let submit = app.buttons["business.service.submit"]
        XCTAssertTrue(submit.waitForExistence(timeout: 5))
        submit.tap()
        XCTAssertTrue(app.alerts.staticTexts["Досягнуто ліміту послуг у твоєму плані."].waitForExistence(timeout: 10))
        keepScreenshot(app, name: "suggest-service-refused")
        app.alerts.buttons.firstMatch.tap()
        XCTAssertTrue(submit.waitForExistence(timeout: 5) && submit.isEnabled)
        submit.tap()
        XCTAssertTrue(app.staticTexts["Додано"].waitForExistence(timeout: 10) || app.buttons["Додано"].exists)
        keepScreenshot(app, name: "suggest-service-added")
        XCTAssertTrue(title.waitForNonExistence(timeout: 10), "the form closes by itself")
    }

    /// With every place of the plan taken, the form says so before anything is typed.
    @MainActor
    func testNewServiceSaysWhenThePlanIsFull() throws {
        let app = launch(["--ui-test-business-service", "-festiveSeason", "on"], environment: ["UITEST_PLAN_FULL": "1"], theme: "dark")
        XCTAssertTrue(app.staticTexts["Місця для послуг зайняті"].waitForExistence(timeout: 20))
        keepScreenshot(app, name: "suggest-service-full")
        XCTAssertFalse(app.buttons["business.service.plans"].exists, "nothing is for sale")
        XCTAssertTrue(app.buttons["business.service.full.close"].isHittable)
        app.terminate()

        let selling = launch(["--ui-test-business-service", "-festiveSeason", "on", "--sales-open"], environment: ["UITEST_PLAN_FULL": "1"], theme: "dark")
        XCTAssertTrue(selling.buttons["business.service.plans"].waitForExistence(timeout: 20))
        selling.buttons["business.service.plans"].tap()
        XCTAssertTrue(selling.descendants(matching: .any)["business.service.title"].firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        keepScreenshot(selling, name: "suggest-service-plans")
    }

    // Every form: how it opens, that its button leads through what is missing, and that it can be saved.

    @MainActor func testBookingForm() throws {
        fill("booking", "business.booking") { app in
            app.buttons["business.booking.next"].tap()
            type("Оксана", into: app.descendants(matching: .any)["business.booking.title"].firstMatch)
        }
    }

    @MainActor func testClientForm() throws {
        fill("client", "business.client") { app in
            app.buttons["business.client.next"].tap()
            type("Оксана Лис", into: app.descendants(matching: .any)["business.client.title"].firstMatch)
        }
    }

    @MainActor func testQuickReplyForm() throws {
        fill("reply", "business.reply") { app in
            app.buttons["business.reply.next"].tap()
            type("Вільний час", into: app.descendants(matching: .any)["business.reply.title"].firstMatch)
            app.buttons["business.reply.next"].tap()
            type("Вітаю,", into: app.descendants(matching: .any)["business.reply.text"].firstMatch)
            app.buttons["business.reply.word.client"].tap()
            let text = app.descendants(matching: .any)["business.reply.text"].firstMatch.value as? String
            XCTAssertEqual(text, "Вітаю, [ім’я]", "The word should be within reach while the keyboard is open")
        }
    }

    @MainActor func testTeamForm() throws {
        fill("team", "business.team") { app in
            app.buttons["business.team.next"].tap()
            type("Ірина", into: app.descendants(matching: .any)["business.team.title"].firstMatch)
            app.buttons["business.team.next"].tap()
            type("iryna@salon.ch", into: app.textFields["business.team.email"])
        }
    }

    @MainActor func testHoursForm() throws {
        fill("hours", "business.hours") { app in
            app.buttons["business.hours.day.5"].tap()
            XCTAssertTrue(app.buttons["business.hours.day.5"].isSelected)
        }
    }

    @MainActor func testDocumentForm() throws {
        fill("document", "business.document") { app in
            app.buttons["business.document.next"].tap()
            type("Весільний образ", into: app.descendants(matching: .any)["business.document.title"].firstMatch)
            app.buttons["business.document.next"].tap()
            type("Макіяж", into: app.textFields["business.document.line.0"])
            app.buttons["business.document.next"].tap()
            type("120", into: app.textFields["business.document.line.0.price"])
        }
    }

    @MainActor func testOfferForm() throws {
        fill("offer", "business.offer") { app in
            app.buttons["business.offer.next"].tap()
            type("Перший візит", into: app.descendants(matching: .any)["business.offer.title"].firstMatch)
            app.buttons["business.offer.next"].tap()
            type("−20%", into: app.textFields["business.offer.label"])
        }
    }

    @MainActor func testReviewReplyForm() throws {
        fill("review", "business.review") { app in
            app.buttons["business.review.next"].tap()
            type("Дякую за теплі слова!", into: app.descendants(matching: .any)["business.review.text"].firstMatch)
        }
    }

    @MainActor
    private func fill(_ form: String, _ identifier: String, steps: (XCUIApplication) -> Void) {
        for (theme, season) in [("dark", "on"), ("light", "off")] {
            let app = launch(["--ui-test-business-form", "-festiveSeason", season], environment: ["UITEST_FORM": form], theme: theme)
            XCTAssertTrue(app.descendants(matching: .any)["\(identifier).screen"].firstMatch.waitForExistence(timeout: 20), form)
            Thread.sleep(forTimeInterval: 2)
            keepScreenshot(app, name: "suggest-\(form)-empty-\(theme)")
            steps(app)
            keepScreenshot(app, name: "suggest-\(form)-typed-\(theme)")
            app.swipeDown()
            Thread.sleep(forTimeInterval: 1)
            keepScreenshot(app, name: "suggest-\(form)-filled-\(theme)")
            let submit = app.buttons["\(identifier).submit"]
            XCTAssertTrue(submit.exists && submit.isEnabled, "\(form) should stay open and be ready")
            submit.tap()
            Thread.sleep(forTimeInterval: 0.9)
            keepScreenshot(app, name: "suggest-\(form)-saved-\(theme)")
            XCTAssertTrue(submit.waitForNonExistence(timeout: 8), "\(form) should close once it is saved")
            app.terminate()
        }
    }

    @MainActor
    private func type(_ text: String, into element: XCUIElement) {
        waitForFocus(element)
        element.typeText(text)
    }

    /// In the cabinet a service opens with a tap, ready to be changed.
    @MainActor
    func testServiceOpensFromTheCabinet() throws {
        let app = launch(["--ui-test-business-form", "-festiveSeason", "on"], environment: ["UITEST_FORM": "cabinet"], theme: "dark")
        let row = app.buttons["business.list.row.1"]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 1.5)
        keepScreenshot(app, name: "suggest-cabinet-services")
        row.tap()
        let price = app.textFields["business.service.price"]
        XCTAssertTrue(price.waitForExistence(timeout: 8))
        XCTAssertEqual(price.value as? String, "80")
    }

    /// A saved service opens with its own price, has nothing to save, and can be changed.
    @MainActor
    func testServiceCanBeChanged() throws {
        let app = launch(["--ui-test-business-form", "-festiveSeason", "on"], environment: ["UITEST_FORM": "service"], theme: "dark")
        XCTAssertTrue(app.buttons["business.service.submit"].waitForExistence(timeout: 20))
        let price = app.textFields["business.service.price"]
        XCTAssertEqual(price.value as? String, "140")
        XCTAssertEqual(app.textFields["business.service.upperPrice"].value as? String, "220")
        Thread.sleep(forTimeInterval: 1.5)
        keepScreenshot(app, name: "suggest-edit-service")
        app.buttons["business.service.price.exact"].tap()
        app.buttons["business.service.submit"].tap()
        XCTAssertTrue(app.buttons["business.service.submit"].waitForNonExistence(timeout: 8))
    }

    /// The receptionist's page, and the talk with it as a customer.
    @MainActor
    func testReceptionistCanBeTried() throws {
        for (theme, season) in [("dark", "on"), ("light", "off")] {
            let app = launch(["--ui-test-business-form", "-festiveSeason", season], environment: ["UITEST_FORM": "receptionist"], theme: theme)
            let answers = app.buttons["business.ai.mode.answers"]
            XCTAssertTrue(answers.waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 2)
            keepScreenshot(app, name: "suggest-ai-top-\(theme)")
            answers.tap()
            Thread.sleep(forTimeInterval: 0.8)
            keepScreenshot(app, name: "suggest-ai-answers-\(theme)")
            app.buttons["business.ai.try"].tap()
            let question = app.buttons["business.ai.chat.question.0"]
            XCTAssertTrue(question.waitForExistence(timeout: 8))
            Thread.sleep(forTimeInterval: 1)
            keepScreenshot(app, name: "suggest-ai-chat-empty-\(theme)")
            question.tap()
            XCTAssertTrue(app.staticTexts["business.ai.chat.answer"].waitForExistence(timeout: 8))
            let field = app.descendants(matching: .any)["business.ai.chat.field"].firstMatch
            field.tap()
            waitForFocus(field)
            field.typeText("Хочу повернути гроші")
            app.buttons["business.ai.chat.send"].tap()
            Thread.sleep(forTimeInterval: 1.5)
            keepScreenshot(app, name: "suggest-ai-chat-\(theme)")
            app.buttons["Закрити"].firstMatch.tap()
            for step in 1...4 {
                app.swipeUp()
                Thread.sleep(forTimeInterval: 0.6)
                keepScreenshot(app, name: "suggest-ai-page\(step)-\(theme)")
            }
            let submit = app.buttons["business.ai.submit"]
            submit.tap()
            Thread.sleep(forTimeInterval: 3)
            XCTAssertTrue(submit.exists, "a page stays after saving")
            XCTAssertFalse(submit.isEnabled && submit.label.isEmpty)
            app.terminate()
        }
    }

    @MainActor
    private func waitForFocus(_ element: XCUIElement) {
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 8), .completed, "\(element) should be ready for typing")
        Thread.sleep(forTimeInterval: 0.8)
    }

    @MainActor
    private func launch(_ arguments: [String], environment: [String: String] = [:], theme: String = "light") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + [
            "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES",
            "--skip-feature-onboarding", "-selected_locale", "uk", "-AppleLanguages", "(uk)",
            "-selectedTheme", theme, "-pending_initial_auth_entry", "NO"
        ]
        app.launchEnvironment["UITESTS"] = "1"
        app.launchEnvironment.merge(environment) { _, new in new }
        app.launch()
        return app
    }

    private func localBackendIsRunning() -> Bool {
        guard let url = URL(string: "http://127.0.0.1:8765/health") else { return false }
        let done = expectation(description: "health")
        var ok = false
        URLSession.shared.dataTask(with: url) { _, response, _ in
            ok = (response as? HTTPURLResponse)?.statusCode == 200
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 3)
        return ok
    }

    @MainActor
    private func keepScreenshot(_ app: XCUIApplication, name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func scrollToElement(_ element: XCUIElement, in app: XCUIApplication, attempts: Int = 8) -> Bool {
        if element.waitForExistence(timeout: 3), element.isHittable { return true }
        for _ in 0..<attempts {
            app.swipeUp()
            if element.exists, element.isHittable { return true }
        }
        return false
    }
}
