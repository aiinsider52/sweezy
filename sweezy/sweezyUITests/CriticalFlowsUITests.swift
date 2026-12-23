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

    @MainActor
    func testSuggestPlaceFormNeedsRequiredFields() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-suggest-place", "-selected_locale", "uk"]
        // Earlier flows can persist a pending auth sheet that would cover this screen.
        app.launchArguments += ["-pending_initial_auth_entry", "NO"]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()

        let name = app.textFields["place.suggest.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["place.suggest.category.legal_aid"].exists)
        let submit = app.buttons["place.suggest.submit"]
        XCTAssertTrue(scrollToElement(submit, in: app))
        XCTAssertFalse(submit.isEnabled)
        keepScreenshot(app, name: "suggest-place-empty")

        app.swipeDown()
        app.swipeDown()
        let keyboardDone = app.buttons["place.suggest.keyboard_done"]
        name.tap()
        name.typeText("Українська суботня школа")
        keyboardDone.tap()
        app.buttons["place.suggest.category.school"].tap()
        for (identifier, value) in [
            ("place.suggest.street", "Bahnhofstrasse 10"),
            ("place.suggest.postal", "8001"),
            ("place.suggest.city", "Zürich")
        ] {
            let field = app.textFields[identifier]
            XCTAssertTrue(scrollToElement(field, in: app))
            field.tap()
            field.typeText(value)
            keyboardDone.tap()
        }
        let note = app.textViews["place.suggest.note"]
        XCTAssertTrue(scrollToElement(note, in: app))
        note.tap()
        note.typeText("Уроки для дітей щосуботи зранку.")
        keyboardDone.tap()
        XCTAssertTrue(scrollToElement(submit, in: app))
        XCTAssertTrue(submit.isEnabled)
        keepScreenshot(app, name: "suggest-place-filled")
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
        let phone = app.textFields["cv.field.Телефон"]
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
        phone.tap()
        phone.typeText("+41791234567")
        XCTAssertTrue(app.buttons["cv.keyboard.done"].waitForExistence(timeout: 5))
        app.buttons["cv.keyboard.done"].tap()

        let next = app.buttons["cv.navigation.next"]
        XCTAssertTrue(next.isHittable)
        next.tap()
        let summary = app.textViews["cv.textarea.Про мене"]
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        summary.tap()
        summary.typeText("Керувала 4 проєктами.")
        app.swipeDown()
        XCTAssertTrue(next.isHittable)

        for _ in 0..<4 {
            next.tap()
        }
        XCTAssertTrue(app.descendants(matching: .any)["cv.preview.card"].waitForExistence(timeout: 10))
        XCTAssertTrue(next.isHittable)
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
        // Ask Sweezy and the daily German game were removed from the toolkit on purpose.
        XCTAssertFalse(app.buttons["journey.tool.ask"].exists)
        XCTAssertFalse(app.buttons["journey.tool.language"].exists)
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
        app.launchArguments = ["--ui-test-friends", "-selectedTheme", "light", "-AppleInterfaceStyle", "Light"]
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
            // Nobody's own CV: the builder saves what is typed under the e-mail of the last person signed in here.
            "-userEmail", "",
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
    private func scrollToElement(_ element: XCUIElement, in app: XCUIApplication, attempts: Int = 8) -> Bool {
        if element.waitForExistence(timeout: 3), element.isHittable { return true }
        for _ in 0..<attempts {
            app.swipeUp()
            if element.exists, element.isHittable { return true }
        }
        return false
    }
}
