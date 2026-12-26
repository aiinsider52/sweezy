import XCTest

/// Photos and voice messages with invented pictures, a scripted microphone and a generated sound. Nothing is sent.
final class ChatMediaUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(_ screen: String, theme: String = "light", language: String = "uk", large: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-chat-\(screen)", "--skip-feature-onboarding", "-selected_locale", language, "-AppleLanguages", "(\(language))", "-AppleLocale", language == "uk" ? "uk_UA" : "\(language)_CH",
            "-selectedTheme", theme, "-pending_initial_auth_entry", "NO", "-festiveSeason", "on", "-chat.voice.speed", "1",
        ]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String, after pause: TimeInterval = 0.6) {
        Thread.sleep(forTimeInterval: pause)
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    @MainActor
    private func thing(_ app: XCUIApplication, _ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    // MARK: Looking

    @MainActor
    func testConversationWithPhotosAndVoiceInThreeLanguages() throws {
        for (language, theme) in [("uk", "light"), ("uk", "dark"), ("en", "light"), ("de", "dark")] {
            let app = launch("media", theme: theme, language: language)
            XCTAssertTrue(thing(app, "chat.voice.client-m9").waitForExistence(timeout: 20))
            keep(app, "media-\(language)-\(theme)", after: 1.6)
            app.swipeDown()
            keep(app, "media-up-\(language)-\(theme)", after: 1.2)
            app.terminate()
        }
    }

    @MainActor
    func testAPhotoOpensOnTheFullScreen() throws {
        let app = launch("media")
        XCTAssertTrue(thing(app, "chat.voice.client-m9").waitForExistence(timeout: 20))
        for _ in 0..<3 where !thing(app, "chat.photo.client-m2").isHittable { app.swipeDown() }
        let photo = thing(app, "chat.photo.client-m2")
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        photo.tap()
        XCTAssertTrue(app.staticTexts["1 з 4"].waitForExistence(timeout: 5))
        keep(app, "viewer")
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["2 з 4"].waitForExistence(timeout: 3))
        let picture = thing(app, "chat.viewer.photo")
        picture.doubleTap()
        keep(app, "viewer-zoomed")
        picture.doubleTap()
        Thread.sleep(forTimeInterval: 0.6)
        app.buttons["chat.viewer.menu"].tap()
        XCTAssertTrue(app.buttons["Видалити для обох"].waitForExistence(timeout: 3))
        keep(app, "viewer-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        Thread.sleep(forTimeInterval: 0.6)
        // A pull down closes as well as the cross.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        XCTAssertTrue(app.buttons["chat.viewer.close"].waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.buttons["chat.back"].isHittable)
    }

    @MainActor
    func testDeletingAPhotoForBoth() throws {
        let app = launch("media")
        let photo = thing(app, "chat.photo.client-m6")
        XCTAssertTrue(thing(app, "chat.voice.client-m9").waitForExistence(timeout: 20))
        for _ in 0..<3 where !photo.isHittable { app.swipeDown() }
        photo.press(forDuration: 1.2)
        app.buttons["Видалити для обох"].tap()
        keep(app, "delete-question")
        app.buttons["Видалити для обох"].firstMatch.tap()
        XCTAssertTrue(thing(app, "chat.removed").waitForExistence(timeout: 4))
        keep(app, "deleted")
    }

    @MainActor
    func testPhotosOfAStrangerWaitForATap() throws {
        for theme in ["light", "dark"] {
            let app = launch("covered", theme: theme)
            let first = thing(app, "chat.photo.client-n3"), second = thing(app, "chat.photo.client-n4")
            XCTAssertTrue(first.waitForExistence(timeout: 20))
            keep(app, "covered-\(theme)", after: 1.4)
            XCTAssertTrue(first.label.contains("приховано"))
            first.tap()
            // Each one is uncovered by its own tap, and that tap does not open it.
            XCTAssertFalse(first.label.contains("приховано"))
            XCTAssertTrue(second.label.contains("приховано"))
            XCTAssertFalse(app.buttons["chat.viewer.close"].exists)
            keep(app, "covered-one-\(theme)", after: 1)
            second.press(forDuration: 1.2)
            app.buttons["Завжди показувати фото від Марія"].firstMatch.tap()
            XCTAssertTrue(thing(app, "chat.photo.client-n2").waitForExistence(timeout: 3))
            Thread.sleep(forTimeInterval: 0.6)
            XCTAssertFalse(second.label.contains("приховано"))
            app.terminate()
        }
    }

    @MainActor
    func testWithoutMediaTheChatIsAsBefore() throws {
        let app = launch("thread")
        XCTAssertTrue(app.buttons["chat.send"].waitForExistence(timeout: 20))
        XCTAssertFalse(thing(app, "chat.voice").exists)
        app.buttons["chat.tools"].tap()
        XCTAssertTrue(app.buttons["chat.tool.time"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["chat.tool.photo"].exists)
    }

    @MainActor
    func testBeforeTheFirstAnswerThereIsAReason() throws {
        let app = launch("waiting")
        let microphone = thing(app, "chat.voice")
        XCTAssertTrue(microphone.waitForExistence(timeout: 20))
        microphone.tap()
        XCTAssertTrue(thing(app, "chat.composer.note").waitForExistence(timeout: 3))
        keep(app, "waiting")
        app.buttons["chat.tools"].tap()
        app.buttons["chat.tool.photo"].tap()
        keep(app, "waiting-tools")
        XCTAssertFalse(app.buttons["chat.sheet.send"].exists)
        XCTAssertFalse(app.buttons["chat.voice.send"].exists)
    }

    // MARK: Sending photos

    @MainActor
    func testChoosingAndSendingPhotos() throws {
        let app = launch("media")
        XCTAssertTrue(app.buttons["chat.tools"].waitForExistence(timeout: 20))
        app.buttons["chat.tools"].tap()
        XCTAssertTrue(app.buttons["chat.tool.photo"].waitForExistence(timeout: 3))
        keep(app, "tools")
        app.buttons["chat.tool.photo"].tap()
        XCTAssertTrue(app.buttons["chat.sheet.small.2"].waitForExistence(timeout: 15))
        keep(app, "sheet")
        app.buttons["chat.sheet.small.1"].tap()
        app.buttons["chat.sheet.remove"].tap()
        XCTAssertTrue(app.buttons["chat.sheet.small.2"].waitForNonExistence(timeout: 3))
        thing(app, "chat.sheet.caption").tap()
        app.typeText("Приїдемо в суботу")
        keep(app, "sheet-caption")
        app.buttons["chat.sheet.send"].tap()
        XCTAssertTrue(app.buttons["chat.sheet.send"].waitForNonExistence(timeout: 4))
        keep(app, "sending", after: 0.7)
        XCTAssertTrue(app.staticTexts["Приїдемо в суботу"].exists || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Приїдемо в суботу'")).firstMatch.waitForExistence(timeout: 3))
        keep(app, "sent", after: 3)
    }

    // MARK: Recording

    @MainActor
    func testRecordingHandsFreeListeningAndSending() throws {
        for theme in ["light", "dark"] {
            let app = launch("media", theme: theme)
            let microphone = thing(app, "chat.voice")
            XCTAssertTrue(microphone.waitForExistence(timeout: 20))
            microphone.tap()
            XCTAssertTrue(app.buttons["chat.voice.stop"].waitForExistence(timeout: 3))
            keep(app, "recording-\(theme)", after: 3.2)
            app.buttons["chat.voice.stop"].tap()
            XCTAssertTrue(app.buttons["chat.voice.listen"].waitForExistence(timeout: 5))
            app.buttons["chat.voice.listen"].tap()
            keep(app, "preview-\(theme)", after: 1.4)
            app.buttons["chat.voice.discard"].tap()
            XCTAssertTrue(app.buttons["chat.voice.listen"].waitForNonExistence(timeout: 3))
            XCTAssertTrue(microphone.waitForExistence(timeout: 3))

            microphone.tap()
            XCTAssertTrue(app.buttons["chat.voice.send"].waitForExistence(timeout: 3))
            Thread.sleep(forTimeInterval: 1.6)
            app.buttons["chat.voice.send"].tap()
            XCTAssertTrue(app.buttons["chat.voice.send"].waitForNonExistence(timeout: 4))
            keep(app, "voice-sent-\(theme)", after: 2.4)
            app.terminate()
        }
    }

    @MainActor
    func testHoldingSlidingAndLettingGoTooEarly() throws {
        let app = launch("media")
        let microphone = thing(app, "chat.voice")
        XCTAssertTrue(microphone.waitForExistence(timeout: 20))
        let voices = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'chat.voice.' AND label CONTAINS 'Голосове'"))
        let before = voices.count

        microphone.press(forDuration: 0.5)
        XCTAssertTrue(thing(app, "chat.composer.note").waitForExistence(timeout: 2))
        keep(app, "too-short", after: 0.2)
        XCTAssertTrue(thing(app, "chat.composer.note").waitForNonExistence(timeout: 4))
        XCTAssertEqual(voices.count, before)

        // To the left: gone.
        // A fixed place, like a finger that stays there: right after a recording XCTest still reads the frame of the moving row.
        let place = microphone.frame
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: place.midX, dy: place.midY))
        start.press(forDuration: 1.5, thenDragTo: start.withOffset(CGVector(dx: -180, dy: 0)))
        XCTAssertFalse(app.buttons["chat.voice.send"].exists)
        XCTAssertEqual(voices.count, before)

        // Up: locked.
        start.press(forDuration: 0.6, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -110)))
        XCTAssertTrue(app.buttons["chat.voice.send"].waitForExistence(timeout: 3))
        app.buttons["chat.voice.discard"].tap()

        // Let go: sent at once.
        microphone.press(forDuration: 2.2)
        XCTAssertFalse(app.buttons["chat.voice.send"].exists)
        let grown = expectation(for: NSPredicate { _, _ in voices.count == before + 1 }, evaluatedWith: nil)
        wait(for: [grown], timeout: 6)
    }

    // MARK: Listening

    @MainActor
    func testPlayingGoesOnOutsideTheChat() throws {
        for theme in ["light", "dark"] {
            let app = launch("media-inbox", theme: theme)
            let row = app.buttons["chat.row.c1"]
            XCTAssertTrue(row.waitForExistence(timeout: 20))
            keep(app, "list-\(theme)", after: 1)
            row.tap()
            let voice = thing(app, "chat.voice.client-m8")
            XCTAssertTrue(voice.waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.8)
            XCTAssertTrue((voice.value as? String)?.contains("не прослухано") == true)
            voice.coordinate(withNormalizedOffset: CGVector(dx: 0.09, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1.5)
            // The capsule in the bubble: 1, then 1,5.
            voice.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.8)).tap()
            keep(app, "playing-\(theme)", after: 1.2)
            XCTAssertFalse((voice.value as? String)?.contains("не прослухано") == true)
            app.buttons["chat.back"].tap()
            XCTAssertTrue(app.buttons["player.toggle"].waitForExistence(timeout: 4), "the voice message goes on in the list")
            keep(app, "bar-list-\(theme)")
            let speed = app.buttons["chat.voice.speed"]
            XCTAssertTrue(speed.label.contains("1,5"), speed.label)
            speed.tap()
            XCTAssertTrue(speed.label.contains("2"), speed.label)
            // Another conversation shows the bar as well.
            app.buttons["chat.row.c3"].tap()
            XCTAssertTrue(app.buttons["player.toggle"].waitForExistence(timeout: 4))
            keep(app, "bar-other-\(theme)")
            app.buttons["player.open"].tap()
            XCTAssertTrue(voice.waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["player.close"].exists && app.buttons["player.close"].isHittable, "its own conversation needs no bar")
            app.terminate()
        }
    }

    @MainActor
    func testTheBusinessInboxShowsWhatCustomersSend() throws {
        let app = launch("media-business", theme: "dark")
        XCTAssertTrue(thing(app, "chat.voice.client-m9").waitForExistence(timeout: 20))
        keep(app, "business", after: 1.4)
        app.swipeDown()
        keep(app, "business-up", after: 1)
    }

    // MARK: Children

    @MainActor
    func testTheTwoStepsForChildren() throws {
        for (screen, language, theme) in [("guard-received", "uk", "light"), ("guard-own", "de", "dark")] {
            let app = launch(screen, theme: theme, language: language)
            XCTAssertTrue(app.buttons["chat.guard.next"].waitForExistence(timeout: 20))
            keep(app, "\(screen)-1")
            app.buttons["chat.guard.next"].tap()
            XCTAssertTrue(app.buttons["chat.guard.next"].waitForNonExistence(timeout: 3))
            XCTAssertEqual(app.buttons["chat.guard.show"].exists, screen == "guard-received", "an own photo cannot be sent all the same")
            keep(app, "\(screen)-2")
            app.buttons["chat.guard.help"].tap()
            XCTAssertTrue(app.staticTexts["116 111"].waitForExistence(timeout: 3))
            // On a small phone too, without scrolling.
            wait(for: [expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: app.staticTexts["116 111"])], timeout: 4)
            keep(app, "\(screen)-help")
            app.terminate()
        }
    }

    // MARK: Large text

    @MainActor
    func testTheLargestText() throws {
        let app = launch("media", large: true)
        XCTAssertTrue(thing(app, "chat.voice.client-m9").waitForExistence(timeout: 20))
        keep(app, "large-media", after: 1.4)
        app.buttons["chat.tools"].tap()
        app.buttons["chat.tool.photo"].tap()
        XCTAssertTrue(app.buttons["chat.sheet.small.2"].waitForExistence(timeout: 15))
        keep(app, "large-sheet")
        app.buttons["chat.sheet.close"].tap()
        thing(app, "chat.voice").tap()
        keep(app, "large-recording", after: 1.6)
        app.terminate()
        let guardApp = launch("guard-received", large: true)
        XCTAssertTrue(guardApp.buttons["chat.guard.next"].waitForExistence(timeout: 20))
        keep(guardApp, "large-guard")
        guardApp.buttons["chat.guard.help"].tap()
        keep(guardApp, "large-guard-help")
    }
}
