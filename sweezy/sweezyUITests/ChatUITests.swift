import XCTest

/// The chat with invented conversations; nothing is sent.
final class ChatUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(_ screen: String, theme: String = "light", language: String = "uk") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--ui-test-chat-\(screen)", "--skip-feature-onboarding", "-selected_locale", language, "-AppleLanguages", "(\(language))", "-AppleLocale", language == "uk" ? "uk_UA" : "\(language)_CH",
            "-selectedTheme", theme, "-pending_initial_auth_entry", "NO", "-festiveSeason", "on",
        ]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    @MainActor
    func testListOpensAConversationAndFiltersWork() throws {
        for theme in ["light", "dark"] {
            let app = launch("inbox", theme: theme)
            let first = app.buttons["chat.row.c1"]
            XCTAssertTrue(first.waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 1)
            keep(app, "chat-list-\(theme)")
            if theme == "light" {
                app.buttons["chat.filter.unread"].tap()
                XCTAssertTrue(app.buttons["chat.row.c3"].waitForNonExistence(timeout: 3))
                app.buttons["chat.filter.all"].tap()
                app.buttons["chat.row.c3"].swipeLeft()
                keep(app, "chat-list-swipe")
                app.buttons["До архіву"].firstMatch.tap()
                XCTAssertTrue(app.buttons["chat.row.c3"].waitForNonExistence(timeout: 3))
            }
            first.tap()
            XCTAssertTrue(app.textFields["chat.field"].waitForExistence(timeout: 5) || app.textViews["chat.field"].exists)
            app.buttons["chat.back"].tap()
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    @MainActor
    func testAnswerArrivesWithoutATouch() throws {
        for theme in ["light", "dark"] {
            let app = launch("thread", theme: theme)
            XCTAssertTrue(app.buttons["chat.send"].waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 1.4)
            keep(app, "chat-thread-\(theme)")
            XCTAssertTrue(app.staticTexts["друкує…"].waitForExistence(timeout: 8))
            Thread.sleep(forTimeInterval: 1)
            keep(app, "chat-typing-\(theme)")
            XCTAssertTrue(app.staticTexts["Чекатиму біля входу"].waitForExistence(timeout: 12), "a new message shows up by itself")
            Thread.sleep(forTimeInterval: 0.6)
            keep(app, "chat-arrived-\(theme)")
            app.swipeDown()
            XCTAssertTrue(app.descendants(matching: .any)["chat.ticket"].waitForExistence(timeout: 3))
            keep(app, "chat-ticket-\(theme)")
            app.terminate()
        }
    }

    @MainActor
    func testALongConversationOpensAtItsEndAndScrolls() throws {
        let app = launch("inbox")
        let row = app.buttons["chat.row.c2"]
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertTrue(app.buttons["chat.meeting.agree"].waitForExistence(timeout: 5), "it opens at the last message")
        XCTAssertTrue(app.buttons["chat.meeting.agree"].isHittable)
        let field = app.descendants(matching: .any)["chat.field"]
        field.tap()
        app.typeText("Passt")
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(app.buttons["chat.meeting.agree"].isHittable, "the keyboard does not cover the last message")
        keep(app, "chat-long")
        for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        let toEnd = app.buttons["chat.to_end"]
        XCTAssertTrue(toEnd.waitForExistence(timeout: 3))
        keep(app, "chat-long-up")
        toEnd.tap()
        XCTAssertTrue(toEnd.waitForNonExistence(timeout: 4))
        app.buttons["chat.meeting.agree"].tap()
        XCTAssertTrue(app.buttons["chat.meeting.agree"].waitForNonExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 0.6)
        keep(app, "chat-agreed")
    }

    @MainActor
    func testReadingOlderMessagesIsNotDisturbed() throws {
        func words(_ app: XCUIApplication, _ start: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
        }
        // Older messages come in above while somebody reads.
        var app = launch("inbox")
        XCTAssertTrue(app.buttons["chat.row.c2"].waitForExistence(timeout: 20))
        app.buttons["chat.row.c2"].tap()
        XCTAssertTrue(app.buttons["chat.meeting.agree"].waitForExistence(timeout: 5))
        let first = words(app, "Nachricht 152.")
        for _ in 0..<12 where first.frame.minY < 230 { app.swipeDown() }
        let before = first.frame.minY
        XCTAssertGreaterThan(before, 200, "the oldest message of the first page is in sight")
        XCTAssertFalse(words(app, "Nachricht 120.").exists)
        keep(app, "chat-older-before")
        XCTAssertTrue(words(app, "Nachricht 120.").waitForExistence(timeout: 14))
        Thread.sleep(forTimeInterval: 0.6)
        keep(app, "chat-older-after")
        XCTAssertEqual(first.frame.minY, before, accuracy: 30, "the text stays where it was read")
        app.buttons["chat.to_end"].tap()
        XCTAssertTrue(app.buttons["chat.to_end"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chat.meeting.agree"].isHittable)
        app.terminate()

        // A new one arrives below.
        app = launch("thread")
        let hello = words(app, "Вітаю! Велосипед ще актуальний?")
        XCTAssertTrue(app.buttons["chat.tools"].waitForExistence(timeout: 20))
        app.swipeDown(velocity: .fast)
        let place = hello.frame.minY
        XCTAssertTrue(words(app, "Чекатиму біля входу").waitForExistence(timeout: 12))
        Thread.sleep(forTimeInterval: 0.6)
        keep(app, "chat-missed")
        XCTAssertEqual(hello.frame.minY, place, accuracy: 30, "a new message does not pull the reader away")
        XCTAssertTrue(app.buttons["chat.to_end"].exists)
    }

    @MainActor
    func testWritingAndProposingATime() throws {
        let app = launch("thread")
        let field = app.descendants(matching: .any)["chat.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["chat.send"].isEnabled)
        field.tap()
        app.typeText("Візьму шолом\nі замок")
        Thread.sleep(forTimeInterval: 0.8)
        keep(app, "chat-writing")
        XCTAssertFalse(app.buttons["chat.to_end"].exists, "the keyboard does not push the last message out of sight")
        app.buttons["chat.send"].tap()
        XCTAssertTrue(app.staticTexts["Візьму шолом\nі замок"].waitForExistence(timeout: 3))

        app.buttons["chat.tools"].tap()
        XCTAssertTrue(app.buttons["chat.tool.time"].waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.6)
        keep(app, "chat-tools")
        app.buttons["chat.tool.time"].tap()
        let send = app.buttons["chat.tool.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 0.6)
        keep(app, "chat-tool-time")
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["Чекаємо на відповідь"].waitForExistence(timeout: 4))
        keep(app, "chat-proposed")

        app.buttons["chat.tools"].tap()
        app.buttons["chat.tool.place"].tap()
        XCTAssertTrue(send.waitForExistence(timeout: 4))
        XCTAssertFalse(send.isEnabled)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1)
        keep(app, "chat-tool-place")
        app.buttons["chat.tool.close"].tap()
        XCTAssertTrue(send.waitForNonExistence(timeout: 4))
        // After closing, the other cards are still at hand.
        app.buttons["chat.tool.phone"].tap()
        XCTAssertTrue(send.waitForExistence(timeout: 4))
        app.textFields["chat.phone.number"].tap()
        app.typeText("791234567")
        keep(app, "chat-tool-phone")
        send.tap()
        XCTAssertTrue(app.staticTexts["+41 79 123 45 67"].waitForExistence(timeout: 4))
        keep(app, "chat-phone")
    }

    @MainActor
    func testFirstWordsAreOffered() throws {
        for theme in ["light", "dark"] {
            let app = launch("new", theme: theme)
            let words = app.buttons["chat.opener.0"]
            XCTAssertTrue(words.waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 1.2)
            keep(app, "chat-new-\(theme)")
            words.tap()
            XCTAssertTrue(app.buttons["chat.send"].waitForExistence(timeout: 3))
            XCTAssertTrue(app.buttons["chat.send"].isEnabled)
            Thread.sleep(forTimeInterval: 0.8)
            keep(app, "chat-new-chosen-\(theme)")
            app.terminate()
        }
    }

    @MainActor
    func testAnEmptyListLeadsSomewhere() throws {
        for theme in ["light", "dark"] {
            let app = launch("empty", theme: theme)
            XCTAssertTrue(app.buttons["chat.inbox.browse"].waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 2.5)
            keep(app, "chat-empty-\(theme)")
            app.terminate()
        }
    }

    /// German is the longest of the three; the frames are for a look.
    @MainActor
    func testGermanWordsAndLongNamesFit() throws {
        for screen in ["inbox", "empty", "new", "long"] {
            let app = launch(screen, language: "de")
            Thread.sleep(forTimeInterval: 4)
            XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'chat.'")).count, 0, "a text is missing")
            keep(app, "chat-de-\(screen)")
            app.terminate()
        }
        let app = launch("thread", language: "de")
        XCTAssertTrue(app.buttons["chat.tools"].waitForExistence(timeout: 20))
        app.buttons["chat.tools"].tap()
        app.buttons["chat.tool.time"].tap()
        XCTAssertTrue(app.buttons["chat.tool.send"].waitForExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 0.8)
        keep(app, "chat-de-time")
    }

    @MainActor
    func testABusinessSeesTheSameMessages() throws {
        for theme in ["light", "dark"] {
            let app = launch("business", theme: theme)
            XCTAssertTrue(app.staticTexts["Чудово, тоді до суботи"].waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 1.5)
            keep(app, "chat-business-\(theme)")
            app.terminate()
        }
    }

    @MainActor
    func testTheMarketShowsTheSignOfTheChats() throws {
        for theme in ["light", "dark"] {
            let app = launch("market", theme: theme)
            let sign = app.buttons["marketplace.chats"]
            XCTAssertTrue(sign.waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 1.5)
            keep(app, "chat-market-\(theme)")
            sign.tap()
            // Signed in: the list. Signed out: the way to sign in. Never nothing.
            let list = app.buttons["chat.row.c1"], close = app.buttons["Закрити"].firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 6) || close.exists)
            app.terminate()
        }
    }
}
