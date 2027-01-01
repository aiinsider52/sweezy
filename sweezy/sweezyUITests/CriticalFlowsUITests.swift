import XCTest

/// Network-independent coverage for the routes every user must be able to reach.
final class CriticalFlowsUITests: XCTestCase {
    override func setUpWithError() throws {
        // The simulator can be left in landscape between runs; every layout assertion assumes portrait.
        XCUIDevice.shared.orientation = .portrait
        continueAfterFailure = false
        XCUIApplication().terminate()
    }

    override func tearDownWithError() throws {
        XCUIApplication().terminate()
    }

    @MainActor
    func testGuestCanReachEveryPrimaryTabAndStatePersists() throws {
        let app = launchCleanApp()
        finishOnboardingAsGuest(app)

        assertScreen(app, tab: "tab.home", screen: "home.screen")
        assertScreen(app, tab: "tab.directory", screen: "directory.screen")
        assertScreen(app, tab: "tab.map", screen: "map.screen")
        assertScreen(app, tab: "tab.marketplace", screen: "marketplace.screen")

        app.terminate()
        app.launchArguments = []
        app.launch()

        XCTAssertFalse(app.buttons["onboarding.skipButton"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["auth.entry.continueAsGuest"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["tab.home"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testRegistrationRejectsIncompleteCredentialsWithoutNetworkRequest() throws {
        let app = launchCleanApp()
        let skip = app.buttons["onboarding.skipButton"]
        XCTAssertTrue(skip.waitForExistence(timeout: 15))
        skip.tap()

        let createAccount = app.buttons["auth.entry.createAccount"]
        XCTAssertTrue(createAccount.waitForExistence(timeout: 10))
        createAccount.tap()

        XCTAssertTrue(app.textFields["auth.registration.name"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["auth.registration.email"].exists)
        XCTAssertTrue(app.secureTextFields["auth.registration.password"].exists)
        XCTAssertTrue(app.buttons["auth.registration.submit"].exists)
        XCTAssertFalse(app.buttons["auth.registration.submit"].isEnabled)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "registration-redesign"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testEmailVerificationRedesignStartsInSafeState() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-email-verification"]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        XCTAssertTrue(app.textFields["auth.verify.code"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["auth.verify.submit"].exists)
        XCTAssertFalse(app.buttons["auth.verify.submit"].isEnabled)
        XCTAssertTrue(app.buttons["auth.verify.resend"].exists)

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "email-verification-redesign"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    func testSwissDiscoveryCatalogEntryIsReachable() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-discovery"]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        XCTAssertTrue(app.buttons["swiss.discovery.back"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["swiss.discovery.place.aletsch"].waitForExistence(timeout: 15))
        keepScreenshot(app, name: "swiss-discovery-catalog")
    }

    /// The button leads through what is missing, and the map finds the town and the house. Nothing is sent.
    @MainActor
    func testSuggestPlaceFormNeedsRequiredFields() throws {
        for (theme, season) in [("dark", "on"), ("light", "off")] {
            let app = XCUIApplication()
            app.launchArguments = ["--ui-test-suggest-place", "-selected_locale", "uk", "-AppleLanguages", "(uk)"]
            app.launchArguments += ["-selectedTheme", theme, "-festiveSeason", season]
            // Earlier flows can persist a pending auth sheet that would cover this screen.
            app.launchArguments += ["-pending_initial_auth_entry", "NO"]
            app.launchEnvironment["UITESTS"] = "1"
            app.launch()

            let next = app.buttons["place.suggest.next"]
            XCTAssertTrue(next.waitForExistence(timeout: 15))
            XCTAssertEqual(next.label, "Далі: назва")
            XCTAssertFalse(app.buttons["place.suggest.submit"].exists)
            Thread.sleep(forTimeInterval: 2)
            keepScreenshot(app, name: "suggest-place-empty-\(theme)")

            next.tap()
            // A name on the poster can take several lines, so it may be a field or a text view.
            let name = app.descendants(matching: .any)["place.suggest.title"].firstMatch
            waitForFocus(name)
            name.typeText("Українська суботня школа")
            XCTAssertEqual(name.value as? String, "Українська суботня школа")
            XCTAssertTrue(app.buttons["place.suggest.category.school"].isSelected, "the name picks the category")
            XCTAssertEqual(next.label, "Далі: індекс")
            next.tap()
            let postcode = app.textFields["place.suggest.postcode"]
            waitForFocus(postcode)
            postcode.typeText("80012")
            XCTAssertEqual(postcode.value as? String, "8001", "a Swiss postcode has four digits")
            // The map names the town; without a connection it is typed.
            let town = app.textFields["place.suggest.town"]
            let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Zürich'"), object: town)
            if XCTWaiter.wait(for: [found], timeout: 8) != .completed {
                town.tap()
                app.typeText("Zürich")
            }
            let street = app.textFields["place.suggest.street"]
            street.tap()
            street.typeText("Bahnhofstrasse 10")
            Thread.sleep(forTimeInterval: 1)
            keepScreenshot(app, name: "suggest-place-address-\(theme)")
            XCTAssertEqual(next.label, "Далі: опис")
            next.tap()
            let note = app.textViews["place.suggest.note"]
            XCTAssertTrue(note.waitForExistence(timeout: 5))
            waitForFocus(note)
            note.typeText("Уроки для дітей щосуботи зранку.")
            let submit = app.buttons["place.suggest.submit"]
            XCTAssertTrue(submit.waitForExistence(timeout: 5))

            let phrase = app.buttons["Безкоштовно"]
            XCTAssertTrue(phrase.isHittable, "the ready phrases stay in sight above the keyboard")
            phrase.tap()
            XCTAssertEqual(note.value as? String, "Уроки для дітей щосуботи зранку. Безкоштовно.")
            keepScreenshot(app, name: "suggest-place-about-\(theme)")
            app.swipeDown()
            app.swipeDown()
            app.swipeDown()
            Thread.sleep(forTimeInterval: 2)
            keepScreenshot(app, name: "suggest-place-filled-\(theme)")
            for _ in 0..<4 { app.swipeUp() }
            keepScreenshot(app, name: "suggest-place-end-\(theme)")
            XCTAssertTrue(submit.isEnabled)

            // Half a phone is not sent along silently.
            let phone = app.textFields["place.suggest.phone"]
            phone.tap()
            phone.typeText("7912")
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            XCTAssertEqual(next.label, "Далі: телефон")
            XCTAssertTrue(app.staticTexts["phone.hint"].exists)
            keepScreenshot(app, name: "suggest-place-phone-\(theme)")
            app.terminate()
        }
    }

    @MainActor
    func testPlusTripPlannerFitsCurrentDevice() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-trip-planner"]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["trip.planner.screen"].waitForExistence(timeout: 15))
        let create = app.buttons["trip.planner.create"]
        XCTAssertTrue(scrollToElement(create, in: app))
        XCTAssertGreaterThanOrEqual(create.frame.minX, 0)
        XCTAssertLessThanOrEqual(create.frame.maxX, app.frame.maxX)
        keepScreenshot(app, name: "plus-trip-planner-responsive")
    }

    @MainActor
    func testPrimaryMapShowsSwissDiscoveryPlaces() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-onboarding_completed", "YES",
            "-initial_auth_choice_completed", "YES",
            "--skip-feature-onboarding"
        ]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        let mapTab = app.buttons["tab.map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15))
        mapTab.tap()

        XCTAssertTrue(app.descendants(matching: .any)["map.screen"].waitForExistence(timeout: 10))
        let layers = app.buttons["map.layers"]
        XCTAssertTrue(layers.waitForExistence(timeout: 10))
        layers.tap()
        let discoveryFilter = app.buttons["journey.map.discovery.filter"]
        XCTAssertTrue(discoveryFilter.waitForExistence(timeout: 10))
        discoveryFilter.tap()

        // The closest sight comes first, so which one it is depends on where the person is.
        let cards = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'journey.map.discovery.card.'"))
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 10))
        keepScreenshot(app, name: "primary-map-swiss-discovery")
    }

    @MainActor
    func testMapWheelFiltersAndClears() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-onboarding_completed", "YES",
            "-initial_auth_choice_completed", "YES",
            "--skip-feature-onboarding",
            "-pending_initial_auth_entry", "NO"
        ]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        let mapTab = app.buttons["tab.map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15))
        mapTab.tap()
        let filter = app.buttons["map.filter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10))
        filter.tap()
        let eat = app.descendants(matching: .any)["map.need.eat"]
        XCTAssertTrue(eat.waitForExistence(timeout: 5))
        // On the words, left of the disc: that part once let the tap through to the map.
        eat.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).tap()
        // The wheel is still turning right after the tap; the second one counts once the need is chosen.
        expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: eat)
        waitForExpectations(timeout: 5)
        eat.tap()
        let clear = app.buttons["map.filter.clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "the second tap closes the wheel and keeps the filter")
        keepScreenshot(app, name: "map-wheel-eat")
        clear.tap()
        XCTAssertTrue(clear.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testCVBuilderSupportsBackButton() throws {
        let app = launchCVBuilder()
        let directory = app.descendants(matching: .any)["directory.screen"]
        let backButton = app.buttons["cv.builder.back"]
        XCTAssertTrue(backButton.waitForExistence(timeout: 10))
        backButton.tap()
        XCTAssertTrue(directory.waitForExistence(timeout: 10))
        XCTAssertFalse(backButton.exists)
    }

    @MainActor
    func testCVBuilderSupportsInteractiveSwipe() throws {
        let app = launchCVBuilder()
        let directory = app.descendants(matching: .any)["directory.screen"]
        XCTAssertTrue(app.buttons["cv.builder.back"].waitForExistence(timeout: 10))

        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.78, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)

        XCTAssertTrue(directory.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["cv.builder.back"].exists)
    }

    @MainActor
    func testCVKeyboardDismissalAndPreviewRemainUsable() throws {
        let app = launchCVBuilder()
        let phone = app.textFields["cv.field.phone"]
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
        phone.tap()
        phone.typeText("+41791234567")
        XCTAssertTrue(app.buttons["cv.keyboard.done"].waitForExistence(timeout: 5))
        app.buttons["cv.keyboard.done"].tap()

        let next = app.buttons["cv.navigation.next"]
        XCTAssertTrue(next.isHittable)
        for _ in 0..<4 { next.tap() }
        let summary = app.descendants(matching: .any)["cv.textarea.summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        summary.tap()
        summary.typeText("Керувала 4 проєктами.")
        app.swipeDown()
        XCTAssertTrue(next.isHittable)

        next.tap()
        XCTAssertTrue(app.descendants(matching: .any)["cv.preview.card"].waitForExistence(timeout: 10))
        XCTAssertTrue(next.isHittable)
    }

    /// A job and a school in a row, each closed with one tap while the keyboard is still up. Then the way on must be open.
    @MainActor
    func testCVGoesOnAfterEducation() throws {
        let app = launchCVBuilder()
        let any = app.descendants(matching: .any)
        let next = app.buttons["cv.navigation.next"]
        let done = app.buttons["cv.entry.done"]
        XCTAssertTrue(app.textFields["cv.field.name"].waitForExistence(timeout: 10))
        next.tap()
        XCTAssertTrue(any["cv.jobs.add"].waitForExistence(timeout: 5))
        any["cv.jobs.add"].tap()
        let role = app.textFields["cv.field.role"]
        XCTAssertTrue(role.waitForExistence(timeout: 5))
        role.tap()
        role.typeText("Маркетолог")
        XCTAssertTrue(done.isHittable, "the big button stays in reach while typing")
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS 'Маркетолог'")).firstMatch.waitForExistence(timeout: 5))
        next.tap()
        XCTAssertTrue(any["cv.education.add"].waitForExistence(timeout: 5))
        any["cv.education.add"].tap()
        let school = app.textFields["cv.field.school"]
        XCTAssertTrue(school.waitForExistence(timeout: 5))
        school.tap()
        school.typeText("Моя власна школа")
        app.switches["cv.period.current"].firstMatch.tap()
        let details = any["cv.textarea.details"]
        details.tap()
        details.typeText("Маркетинг")
        keepScreenshot(app, name: "cv-3-school-details")
        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS 'Моя власна школа'")).firstMatch.waitForExistence(timeout: 5), "an own name is kept as it is")
        XCTAssertTrue(next.isHittable)
        next.tap()
        XCTAssertTrue(app.textFields["cv.field.skill"].waitForExistence(timeout: 5), "the skills follow the education")
    }

    /// Real institutions drop down while typing; one tap takes the name over.
    @MainActor
    func testCVOffersRealSchools() throws {
        let app = launchCVBuilder()
        let any = app.descendants(matching: .any)
        XCTAssertTrue(app.textFields["cv.field.name"].waitForExistence(timeout: 10))
        app.buttons["cv.step.3"].tap()
        XCTAssertTrue(any["cv.education.add"].waitForExistence(timeout: 5))
        any["cv.education.add"].tap()
        let school = app.textFields["cv.field.school"]
        XCTAssertTrue(school.waitForExistence(timeout: 5))
        school.tap()
        school.typeText("КНЕУ")
        let offer = app.buttons.matching(NSPredicate(format: "identifier == 'cv.school.offer' AND label CONTAINS 'Гетьмана'")).firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        keepScreenshot(app, name: "cv-3-school-offers")
        XCTAssertTrue(offer.isHittable, "the list is in sight, not under the keyboard")
        offer.tap()
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
        XCTAssertEqual(school.value as? String, "Київський національний економічний університет імені Вадима Гетьмана")
        keepScreenshot(app, name: "cv-3-school-chosen")
        app.buttons["cv.entry.done"].tap()
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS 'Гетьмана'")).firstMatch.waitForExistence(timeout: 5))
    }

    /// From an empty form to a CV with a job, a skill and a language, mostly by tapping.
    @MainActor
    func testCVIsBuiltStepByStep() throws {
        let app = launchCVBuilder()
        let any = app.descendants(matching: .any)
        let next = app.buttons["cv.navigation.next"]
        let name = app.textFields["cv.field.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("Олена Коваленко")
        app.buttons["cv.keyboard.done"].tap()
        let latin = app.buttons["cv.name.latin"]
        XCTAssertTrue(latin.waitForExistence(timeout: 5))
        latin.tap()
        XCTAssertEqual(name.value as? String, "Olena Kovalenko")
        keepScreenshot(app, name: "cv-1-person")

        next.tap()
        let addJob = any["cv.jobs.add"]
        XCTAssertTrue(addJob.waitForExistence(timeout: 5))
        addJob.tap()
        let role = app.textFields["cv.field.role"]
        XCTAssertTrue(role.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["cv.entry.done"].isEnabled, "an empty job cannot be saved")
        role.tap()
        role.typeText("Koch")
        app.buttons["cv.keyboard.done"].firstMatch.tap()
        app.buttons["cv.period.start"].tap()
        XCTAssertTrue(app.pickerWheels.firstMatch.waitForExistence(timeout: 5))
        keepScreenshot(app, name: "cv-2-job")
        app.buttons["cv.entry.done"].tap()
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS 'Koch'")).firstMatch.waitForExistence(timeout: 5))

        next.tap()
        XCTAssertTrue(any["cv.education.add"].waitForExistence(timeout: 5))
        next.tap()
        let offer = app.buttons["cv.skill.offer"].firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 5))
        let skill = offer.label
        offer.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@ AND selected == true", skill)).firstMatch.waitForExistence(timeout: 5))
        keepScreenshot(app, name: "cv-4-skills")

        next.tap()
        let draft = any["cv.profile.draft"]
        XCTAssertTrue(draft.waitForExistence(timeout: 5))
        draft.tap()
        let summary = any["cv.textarea.summary"]
        XCTAssertTrue((summary.value as? String)?.contains("Koch") == true)
        keepScreenshot(app, name: "cv-5-profile")

        next.tap()
        XCTAssertTrue(any["cv.preview.card"].waitForExistence(timeout: 5))
        // A name alone is not enough to send: the button leads back to the contacts.
        next.tap()
        let phone = app.textFields["cv.field.phone"]
        XCTAssertTrue(phone.waitForExistence(timeout: 5))
        phone.tap()
        phone.typeText("+41790000000")
        app.buttons["cv.keyboard.done"].tap()
        app.buttons["cv.step.6"].tap()
        XCTAssertTrue(any["cv.preview.card"].waitForExistence(timeout: 5))
        XCTAssertEqual(next.label, "Завантажити PDF")
        let classic = app.buttons["cv.template.classic"]
        XCTAssertTrue(classic.waitForExistence(timeout: 5))
        classic.tap()
        XCTAssertTrue(classic.isSelected)
        app.buttons["cv.template.modern"].tap()
        keepScreenshot(app, name: "cv-6-finish")
    }

    @MainActor
    func testCareerHubConnectsCVToJobMatches() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-career-hub"]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        let primaryAction = app.buttons["careerHub.primaryAction"]
        XCTAssertTrue(primaryAction.waitForExistence(timeout: 15))
        XCTAssertTrue(scrollToElement(primaryAction, in: app))
        // The hub is now one strip (profile ring, desired role, next step); the old metric tiles are gone.
        XCTAssertTrue(primaryAction.isHittable)

        keepScreenshot(app, name: "career-hub-dashboard")
    }

    @MainActor
    func testToolsShowCurrentProductsAndNoPassport() throws {
        let app = XCUIApplication()
        // Earlier registration tests can leave the initial auth sheet pending over this route.
        app.launchArguments = ["--ui-test-career-tools", "-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        let careerHub = app.buttons["journey.tool.careerHub"]
        XCTAssertTrue(careerHub.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["journey.tool.discoverSwitzerland"].exists)
        XCTAssertTrue(app.buttons["journey.tool.myPlan"].exists)
        // The speaking trainer has its own section, with the daily German game inside.
        XCTAssertTrue(app.buttons["journey.tool.language"].exists)
        XCTAssertTrue(app.buttons["journey.tool.interview"].exists)
        // Ask Sweezy was removed from the toolkit on purpose.
        XCTAssertFalse(app.buttons["journey.tool.ask"].exists)
        XCTAssertFalse(app.buttons["journey.tool.passport"].exists)

        careerHub.tap()
        XCTAssertTrue(app.descendants(matching: .any)["careerHub.guestGate"].waitForExistence(timeout: 15))
        keepScreenshot(app, name: "current-tools-career-hub")
    }

    @MainActor
    func testProfessionalNetworkShowsIntentionalDiscoveryExperience() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-network"]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        XCTAssertTrue(app.descendants(matching: .any)["network.screen"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.descendants(matching: .any)["network.editorialHeadline"].exists)
        XCTAssertTrue(app.buttons["network.filters"].exists)
        XCTAssertTrue(scrollToElement(app.buttons["network.profile.1"], in: app))

        keepScreenshot(app, name: "professional-network")
    }

    @MainActor
    func testFriendsHubFitsPhoneViewport() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-friends", "-selectedTheme", "light", "-AppleInterfaceStyle", "Light", "-selected_locale", "uk"]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        let screen = app.descendants(matching: .any)["friends.screen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 15))
        let title = app.descendants(matching: .any)["friends.people.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(title.frame.minX, 0)
        XCTAssertLessThanOrEqual(title.frame.maxX, app.frame.maxX)
        XCTAssertTrue(app.buttons["friends.people.filters"].exists)
        XCTAssertTrue(app.staticTexts["Anna Keller"].waitForExistence(timeout: 5))
        // Swipe cards are switched off: People opens straight on the catalog.
        XCTAssertTrue(app.textFields["friends.search.query"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["friends.swipe.like"].exists)
        keepScreenshot(app, name: "friends-responsive")

        let card = app.buttons["friends.profile.preview-anna"]
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        // "Anna Keller" is already on the card behind the sheet, so wait for sheet-only text instead.
        XCTAssertTrue(app.staticTexts["96% збіг"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Anna Keller"].exists)
        XCTAssertTrue(app.staticTexts["Демо-профіль · дії вимкнені"].waitForExistence(timeout: 5))
        keepScreenshot(app, name: "friends-filled-profile")
    }

    @MainActor
    func testFriendsSwipeDeckAdvancesAfterPass() throws {
        try XCTSkipIf(true, "Swipe cards are switched off since 2.4 (FriendNetworkViewModel.swipeCardsEnabled = false).")
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-friends"]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        let first = app.descendants(matching: .any)["friends.profile.preview-anna"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        first.swipeLeft()

        let second = app.descendants(matching: .any)["friends.profile.preview-dmytro"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertFalse(first.exists)
        keepScreenshot(app, name: "friends-swipe-next-profile")
    }

    @MainActor
    func testFriendsGuestSeesAuthGateAndCanOpenSafeDemoCatalog() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-friends-gate"]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        XCTAssertTrue(app.buttons["friends.accessGate.signIn"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.alerts.firstMatch.exists)

        let title = app.descendants(matching: .any)["friends.accessGate.title"]
        XCTAssertTrue(title.exists)
        XCTAssertGreaterThanOrEqual(title.frame.minX, 0)
        XCTAssertLessThanOrEqual(title.frame.maxX, app.frame.maxX)

        let signIn = app.buttons["friends.accessGate.signIn"]
        XCTAssertGreaterThanOrEqual(signIn.frame.height, 44)
        XCTAssertTrue(signIn.isHittable)

        let demo = app.buttons["friends.accessGate.demo"]
        XCTAssertTrue(demo.exists)
        demo.tap()

        XCTAssertTrue(app.descendants(matching: .any)["friends.demo.notice"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Anna Keller"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    @MainActor
    private func launchCVBuilder() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-onboarding_completed", "YES",
            "-initial_auth_choice_completed", "YES",
            "-screenshotTab", "1",
            "-screenshotDirectoryWorkspace", "tools",
            "--skip-feature-onboarding",
            // Nobody's own CV, and nothing left over from an earlier run.
            "-userEmail", "", "-cvFresh", "YES", "-selected_locale", "uk",
            "--ui-test-cv-builder"
        ]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func launchCleanApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--reset-ui-test-state",
            "-onboarding_completed", "NO",
            "-initial_auth_choice_completed", "NO",
            "-pending_initial_auth_entry", "NO",
            "-biometricsEnabled", "NO",
            "--skip-feature-onboarding"
        ]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func finishOnboardingAsGuest(_ app: XCUIApplication) {
        let skip = app.buttons["onboarding.skipButton"]
        XCTAssertTrue(skip.waitForExistence(timeout: 15))
        skip.tap()

        let guest = app.buttons["auth.entry.continueAsGuest"]
        XCTAssertTrue(guest.waitForExistence(timeout: 10))
        guest.tap()
        XCTAssertTrue(app.buttons["tab.home"].waitForExistence(timeout: 15))
    }

    @MainActor
    private func assertScreen(_ app: XCUIApplication, tab: String, screen: String) {
        let tabButton = app.buttons[tab]
        XCTAssertTrue(tabButton.waitForExistence(timeout: 10), "Missing tab: \(tab)")
        tabButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)[screen].waitForExistence(timeout: 10), "Missing screen: \(screen)")
    }

    @MainActor
    private func keepScreenshot(_ app: XCUIApplication, name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func waitForFocus(_ element: XCUIElement) {
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [focused], timeout: 8), .completed, "\(element) should be ready for typing")
        // The keyboard takes a moment longer than the cursor.
        Thread.sleep(forTimeInterval: 0.8)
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
