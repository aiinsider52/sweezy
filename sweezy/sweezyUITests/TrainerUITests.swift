import XCTest

/// The speaking trainer with a scripted microphone, voice and server. Nothing is sent, nothing is recorded.
final class TrainerUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private enum TextSize: String {
        case normal = "UICTContentSizeCategoryL", largest = "UICTContentSizeCategoryAccessibilityXXXL"
    }

    // MARK: Ways into the trainer

    /// The owner could not find the German practice. It must be on the first screen and on the tools page.
    @MainActor
    func testTheTrainerIsOnHomeAndOnTheToolsPage() throws {
        var app = launchApp(["-screenshotTab", "0"])
        let card = app.buttons["home.trainer"]
        XCTAssertTrue(card.waitForExistence(timeout: 25))
        reveal(card, in: app)
        keep(app, "entry-home")
        card.tap()
        XCTAssertTrue(app.buttons["trainer.door.scenes"].waitForExistence(timeout: 8))
        keep(app, "entry-home-trainer")
        // The daily word game lives in the trainer now.
        let game = app.buttons["trainer.row.game"]
        reveal(game, in: app)
        game.tap()
        XCTAssertTrue(app.buttons["trainer.door.scenes"].waitForNonExistence(timeout: 5))
        keep(app, "word-game")
        app.terminate()

        app = launchApp(["-screenshotTab", "1", "-screenshotDirectoryWorkspace", "tools", "-screenshotToolsCountry", "CH"])
        XCTAssertTrue(app.buttons["journey.tool.language"].waitForExistence(timeout: 25))
        pause(3)
        keep(app, "entry-tools")
        XCTAssertTrue(app.buttons["journey.tool.interview"].exists)
        app.buttons["journey.tool.interview"].tap()
        XCTAssertTrue(app.textFields["trainer.interview.job"].waitForExistence(timeout: 8))
    }

    // MARK: A whole conversation

    @MainActor
    func testAConversationFromTheDoorToTheTasks() throws {
        let app = launch("new", script: "talk")
        tap(app.buttons["trainer.door.scenes"])
        tap(app.buttons["trainer.level.A2"])
        tap(app.buttons["trainer.scene.doctor"])
        tap(app.buttons["trainer.brief.start"])

        // Nothing is sent before the person has agreed.
        let question = app.alerts.firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        keep(app, "consent")
        question.buttons.element(boundBy: 0).tap()
        XCTAssertFalse(app.buttons["trainer.main"].waitForExistence(timeout: 2))
        tap(app.buttons["trainer.brief.start"])
        XCTAssertTrue(question.waitForExistence(timeout: 5))
        question.buttons.element(boundBy: 1).tap()

        let main = app.buttons["trainer.main"]
        XCTAssertTrue(main.waitForExistence(timeout: 8))
        pause(1.6)
        keep(app, "talk-1-ready")
        main.tap()
        pause(1.8)
        keep(app, "talk-2-listening")
        pause(2)
        main.tap()
        XCTAssertTrue(app.buttons["trainer.heard"].waitForExistence(timeout: 5))
        pause(0.6)
        keep(app, "talk-3-review")
        // A2 has no timer: the answer waits for the tap.
        pause(4)
        XCTAssertTrue(app.buttons["trainer.heard"].exists)
        main.tap()
        XCTAssertTrue(app.otherElements["trainer.fix"].waitForExistence(timeout: 6))
        pause(1.5)
        keep(app, "talk-4-correction")

        // Say the better sentence again. It costs no conversation.
        tap(app.buttons["trainer.fix.repeat"])
        XCTAssertTrue(app.buttons["trainer.speak.done"].waitForExistence(timeout: 5))
        pause(1.2)
        main.tap()
        pause(1.8)
        main.tap()
        pause(1)
        keep(app, "talk-5-repeat")
        tap(app.buttons["trainer.speak.done"])

        // A hint only fills the field.
        tap(app.buttons["trainer.hint"])
        pause(0.8)
        keep(app, "talk-6-hints")
        app.buttons["Nein, noch nichts."].firstMatch.tap()
        XCTAssertTrue(app.buttons["trainer.send"].waitForExistence(timeout: 5))
        pause(1)
        keep(app, "talk-7-typing")
        tap(app.buttons["trainer.send"])
        XCTAssertTrue(app.otherElements["trainer.good"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.otherElements["trainer.notice"].waitForExistence(timeout: 3))
        pause(1.5)
        keep(app, "talk-8-good")

        tap(app.buttons["trainer.type"])
        let field = app.textViews["trainer.field"].exists ? app.textViews["trainer.field"] : app.textFields["trainer.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Ja, ich brauche ein Krankschreibung.")
        tap(app.buttons["trainer.send"])
        tap(app.buttons["trainer.summary.open"], timeout: 8)

        XCTAssertTrue(app.buttons["trainer.summary.tasks"].waitForExistence(timeout: 8))
        pause(2.5)
        keep(app, "summary-1")
        app.swipeUp()
        pause(0.8)
        keep(app, "summary-2")
        app.swipeUp()
        pause(0.8)
        keep(app, "summary-3")
        tap(app.buttons["trainer.summary.tasks"])
        XCTAssertTrue(app.buttons["trainer.tasks.close"].waitForExistence(timeout: 8))
        tap(app.buttons["trainer.tasks.close"])
        tap(app.buttons["trainer.summary.again"])
        XCTAssertTrue(app.buttons["trainer.brief.start"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLeavingAsksAndTheConversationCanGoOn() throws {
        let app = launch("resume", script: "talk", more: ["--trainer-agreed"])
        XCTAssertTrue(app.buttons["trainer.resume"].waitForExistence(timeout: 20))
        pause(1.2)
        keep(app, "resume")
        app.buttons["trainer.resume"].tap()
        XCTAssertTrue(app.buttons["trainer.main"].waitForExistence(timeout: 8))
        pause(1.2)
        keep(app, "resume-talk")
        tap(app.buttons["trainer.close"])
        pause(0.8)
        keep(app, "leave")
        XCTAssertGreaterThanOrEqual(app.buttons.matching(NSPredicate(format: "label IN %@", ["Показати підсумок", "Вийти без підсумку"])).count, 1)
    }

    // MARK: Tasks and words

    /// One tap on a word of the partner shows the word alone. The conversation waits behind it.
    @MainActor
    func testAWordOfThePartnerCanBeLookedUp() throws {
        let app = launch("talk", script: "talk", more: ["--trainer-agreed"])
        tap(app.buttons["trainer.brief.start"], timeout: 20)
        XCTAssertTrue(app.buttons["trainer.main"].waitForExistence(timeout: 8))
        pause(4)
        let bubble = app.descendants(matching: .any)["trainer.partner"].firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 5))
        bubble.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0)).withOffset(CGVector(dx: 38, dy: 26)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["trainer.word.card"].waitForExistence(timeout: 5))
        pause(1.5)
        keep(app, "word-card")
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(app.buttons["trainer.main"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["trainer.main"].isHittable, "The conversation goes on")
    }

    @MainActor
    func testAllFourTasks() throws {
        let app = launch("tasks", script: "talk")
        XCTAssertTrue(app.buttons["trainer.option.0"].waitForExistence(timeout: 20))
        pause(1)
        keep(app, "task-1-quiz")
        app.buttons["trainer.option.0"].tap()
        XCTAssertTrue(app.buttons["trainer.task.next"].waitForExistence(timeout: 4))
        pause(0.8)
        keep(app, "task-1-quiz-almost")
        app.buttons["trainer.task.next"].tap()

        XCTAssertTrue(app.buttons["Tagen"].waitForExistence(timeout: 5))
        pause(0.8)
        keep(app, "task-2-gap")
        app.buttons["Tagen"].tap()
        XCTAssertTrue(app.buttons["trainer.task.next"].waitForExistence(timeout: 4))
        pause(0.8)
        keep(app, "task-2-gap-right")
        app.buttons["trainer.task.next"].tap()

        XCTAssertTrue(app.buttons["trainer.tile.Ich"].waitForExistence(timeout: 5))
        pause(0.6)
        for (index, word) in ["Ich", "brauche", "eine", "Krankschreibung"].enumerated() {
            app.buttons["trainer.tile.\(word)"].tap()
            if index == 1 {
                pause(0.6)
                keep(app, "task-3-order")
            }
        }
        tap(app.buttons["trainer.task.check"])
        XCTAssertTrue(app.buttons["trainer.task.next"].waitForExistence(timeout: 4))
        pause(0.8)
        keep(app, "task-3-order-right")
        app.buttons["trainer.task.next"].tap()

        XCTAssertTrue(app.buttons["trainer.speak.done"].waitForExistence(timeout: 5))
        pause(1.2)
        keep(app, "task-4-speak")
        app.buttons["trainer.main"].tap()
        pause(1.5)
        app.buttons["trainer.main"].tap()
        pause(1)
        keep(app, "task-4-speak-result")
        app.buttons["trainer.speak.done"].tap()
        XCTAssertTrue(app.buttons["trainer.tasks.done"].waitForExistence(timeout: 5))
        pause(2.5)
        keep(app, "tasks-done")
    }

    // MARK: When something is not as it should be

    /// The server switch is off by default: tasks and words work, and the page says what does not work yet.
    @MainActor
    func testASwitchedOffTrainerStillHasTasks() throws {
        var app = launch("new", script: "closed")
        XCTAssertTrue(app.buttons["trainer.door.scenes"].waitForExistence(timeout: 20))
        pause(1.5)
        keep(app, "closed-home")
        tap(app.buttons["trainer.door.scenes"])
        tap(app.buttons["trainer.scene.shop"])
        pause(1)
        keep(app, "closed-brief")
        tap(app.buttons["trainer.brief.start"])
        XCTAssertTrue(app.buttons["trainer.obstacle.tasks"].waitForExistence(timeout: 5))
        pause(0.8)
        keep(app, "closed-obstacle")
        app.buttons["trainer.obstacle.tasks"].tap()
        XCTAssertTrue(app.buttons["trainer.tasks.close"].waitForExistence(timeout: 8))
        app.terminate()

        // The written interview for a vacancy works as before.
        app = launch("vacancy", script: "closed")
        tap(app.buttons["trainer.interview.written"], timeout: 20)
        XCTAssertTrue(app.staticTexts["Deutsch"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testAGuestIsAskedToSignInOnlyForAConversation() throws {
        let app = launch("brief", script: "guest")
        tap(app.buttons["trainer.brief.start"], timeout: 20)
        XCTAssertTrue(app.sheets.firstMatch.waitForExistence(timeout: 3) || app.buttons["trainer.brief.start"].waitForNonExistence(timeout: 5) || !app.buttons["trainer.brief.start"].isHittable)
        pause(1)
        keep(app, "guest-sign-in")
    }

    @MainActor
    func testWithoutAMicrophoneTheKeyboardIsThere() throws {
        let app = launch("talk", script: "denied", more: ["--trainer-agreed"])
        tap(app.buttons["trainer.brief.start"], timeout: 20)
        XCTAssertTrue(app.buttons["trainer.send"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["trainer.settings"].exists)
        XCTAssertFalse(app.buttons["trainer.speak"].exists)
        pause(1.2)
        keep(app, "microphone-denied")
    }

    @MainActor
    func testAnAnswerThatDidNotGetThroughIsNotLost() throws {
        let app = launch("talk", script: "failing", more: ["--trainer-agreed"])
        tap(app.buttons["trainer.brief.start"], timeout: 20)
        XCTAssertTrue(app.buttons["trainer.main"].waitForExistence(timeout: 8))
        pause(1.2)
        app.buttons["trainer.main"].tap()
        pause(1)
        app.buttons["trainer.main"].tap()
        XCTAssertTrue(app.buttons["trainer.heard"].waitForExistence(timeout: 5))
        app.buttons["trainer.main"].tap()
        XCTAssertTrue(app.buttons["trainer.retry"].waitForExistence(timeout: 6))
        pause(0.8)
        keep(app, "failed")
        app.buttons["trainer.retry"].tap()
        XCTAssertTrue(app.otherElements["trainer.fix"].waitForExistence(timeout: 6))
    }

    @MainActor
    func testNoInternetAndNoFreeConversationsLeaveTasks() throws {
        for (script, isSelling) in [("offline", true), ("week", false), ("week", true), ("day", true)] {
            let app = launch("brief", script: script, more: ["--trainer-agreed"] + (isSelling ? ["--sales-open"] : []))
            if script == "offline" {
                tap(app.buttons["trainer.brief.start"], timeout: 20)
                XCTAssertTrue(app.buttons["trainer.obstacle.tasks"].waitForExistence(timeout: 6))
            } else {
                // Nothing left: the big button leads to something that works.
                XCTAssertTrue(app.buttons["trainer.brief.tasks"].waitForExistence(timeout: 20))
                XCTAssertTrue(app.buttons["trainer.brief.start"].waitForNonExistence(timeout: 6), script)
                XCTAssertEqual(app.buttons["trainer.brief.plus"].exists, script == "week" && isSelling)
            }
            pause(0.8)
            keep(app, "obstacle-\(script)\(isSelling ? "" : "-no-sale")")
            if script == "week", isSelling {
                app.buttons["trainer.brief.plus"].tap()
                pause(2)
                keep(app, "paywall")
            }
            app.terminate()
            guard script == "day" else { continue }
            let again = launch("brief", script: script, more: ["--trainer-agreed"])
            XCTAssertTrue(again.buttons["trainer.brief.start"].waitForNonExistence(timeout: 20))
            tap(again.buttons["trainer.brief.tasks"], timeout: 20)
            XCTAssertTrue(again.buttons["trainer.tasks.close"].waitForExistence(timeout: 8))
        }
    }

    @MainActor
    func testAGuestSeesThatConversationsAreClosedBeforeSigningIn() throws {
        let app = launch("brief", script: "guestclosed")
        XCTAssertTrue(app.buttons["trainer.brief.tasks"].waitForExistence(timeout: 20))
        pause(1)
        keep(app, "guest-closed")
        tap(app.buttons["trainer.brief.start"])
        XCTAssertTrue(app.buttons["trainer.obstacle.tasks"].waitForExistence(timeout: 5))
    }

    // MARK: The stage

    /// Opening, a good answer with the spark, a correction with time to read, and the way of the object to the summary.
    @MainActor
    func testFiveAnswersBringTheObjectToTheSummary() throws {
        let app = launch("stage", script: "long", more: ["--trainer-agreed"])
        let main = app.buttons["trainer.main"]
        XCTAssertTrue(main.waitForExistence(timeout: 20))
        pause(4.4)
        keep(app, "stage-ready")
        for answer in 1...5 {
            main.tap()
            pause(answer <= 2 ? 3.4 : 2)
            if answer == 1 { keep(app, "stage-listening") }
            main.tap()
            XCTAssertTrue(app.buttons["trainer.heard"].waitForExistence(timeout: 5))
            pause(0.9)
            main.tap()
            XCTAssertTrue(app.otherElements.matching(identifier: answer == 2 ? "trainer.fix" : "trainer.good").element(boundBy: answer == 2 ? 0 : answer > 2 ? answer - 2 : 0)
                .waitForExistence(timeout: 6), "\(answer)")
            if answer == 2 {
                // The question waits until the better sentence has been read.
                XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "trainer.partner").count, 2)
                pause(0.9)
                keep(app, "stage-reading")
                pause(3)
                XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "trainer.partner").count, 3)
                keep(app, "stage-after-reading")
            } else {
                pause(1.4)
                if answer == 1 { keep(app, "stage-speaking") }
            }
            pause(2.4)
        }
        keep(app, "stage-finished")
        tap(app.buttons["trainer.summary.open"])
        XCTAssertTrue(app.buttons["trainer.summary.close"].waitForExistence(timeout: 5))
        pause(4)
        keep(app, "stage-summary")
        app.swipeUp()
        pause(0.8)
        keep(app, "stage-summary-scrolled")
    }

    @MainActor
    func testTypingKeepsTheKeyboardAndTheStageStill() throws {
        let app = launch("stage", script: "long", more: ["--trainer-agreed"])
        tap(app.buttons["trainer.type"], timeout: 20)
        let field = app.textViews["trainer.field"].exists ? app.textViews["trainer.field"] : app.textFields["trainer.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 5) && app.keyboards.firstMatch.waitForExistence(timeout: 5))
        for answer in 1...2 {
            field.typeText("Ja, gern.")
            tap(app.buttons["trainer.send"])
            XCTAssertTrue(app.keyboards.firstMatch.exists && field.exists)
            XCTAssertTrue(app.staticTexts.matching(identifier: "trainer.you").element(boundBy: answer - 1).waitForExistence(timeout: 5))
            pause(1.6)
            XCTAssertTrue(app.keyboards.firstMatch.exists && field.exists)
            keep(app, "stage-keyboard-\(answer)")
        }
    }

    @MainActor
    func testTheStageOfEveryScene() throws {
        for scene in ["doctor", "landlord", "office", "work", "shop", "school", "phone", "interview"] {
            let app = launch("stage", script: "talk", theme: scene == "shop" ? "dark" : "light", more: ["--trainer-agreed", "--trainer-scene-\(scene)"])
            XCTAssertTrue(app.buttons["trainer.main"].waitForExistence(timeout: 20), scene)
            pause(2.2)
            keep(app, "scene-\(scene)")
            app.terminate()
        }
    }

    // MARK: Pictures

    @MainActor
    func testPicturesOfEveryPage() throws {
        let looks: [(name: String, language: String, theme: String, size: TextSize)] = [
            ("uk-light", "uk", "light", .normal), ("en-dark", "en", "dark", .normal), ("de-light", "de", "light", .normal),
            ("uk-largest", "uk", "light", .largest), ("de-dark-largest", "de", "dark", .largest)
        ]
        for look in looks {
            for (screen, mark, scrolls) in [("home", "trainer.door.scenes", 1), ("scenes", "trainer.scene.doctor", 1), ("brief", "trainer.brief.start", 1),
                                            ("interview", "trainer.brief.start", 1), ("words", "trainer.words.start", 0), ("last", "trainer.last.delete", 0)] {
                let app = launch(screen, script: "talk", language: look.language, theme: look.theme, size: look.size)
                XCTAssertTrue(app.buttons[mark].waitForExistence(timeout: 20) , "\(look.name) \(screen)")
                pause(1.6)
                keep(app, "\(look.name)-\(screen)")
                for part in 0..<scrolls {
                    app.swipeUp()
                    pause(0.8)
                    keep(app, "\(look.name)-\(screen)-\(part + 2)")
                }
                app.terminate()
            }
        }
    }

    @MainActor
    func testPicturesOfAConversationInEveryLook() throws {
        let looks: [(name: String, language: String, theme: String, size: TextSize)] = [
            ("en-dark", "en", "dark", .normal), ("de-light", "de", "light", .normal), ("uk-largest", "uk", "light", .largest), ("en-dark-largest", "en", "dark", .largest)
        ]
        for look in looks {
            let app = launch("talk", script: "talk", language: look.language, theme: look.theme, size: look.size, more: ["--trainer-agreed"])
            tap(app.buttons["trainer.brief.start"], timeout: 20)
            let main = app.buttons["trainer.main"]
            XCTAssertTrue(main.waitForExistence(timeout: 8))
            pause(1.4)
            keep(app, "\(look.name)-talk-ready")
            main.tap()
            pause(2.4)
            keep(app, "\(look.name)-talk-listening")
            main.tap()
            XCTAssertTrue(app.buttons["trainer.heard"].waitForExistence(timeout: 5))
            pause(0.6)
            keep(app, "\(look.name)-talk-review")
            main.tap()
            pause(3)
            keep(app, "\(look.name)-talk-correction")
            tap(app.buttons["trainer.type"])
            pause(1.4)
            keep(app, "\(look.name)-talk-keyboard")
            app.terminate()

            let tasks = launch("tasks", script: "talk", language: look.language, theme: look.theme, size: look.size)
            XCTAssertTrue(tasks.buttons["trainer.option.0"].waitForExistence(timeout: 20))
            pause(0.8)
            keep(tasks, "\(look.name)-task")
            tasks.buttons["trainer.option.1"].tap()
            pause(1.2)
            keep(tasks, "\(look.name)-task-right")
            tasks.terminate()
        }
    }

    // MARK: Helpers

    @MainActor
    private func launch(_ screen: String, script: String, language: String = "uk", theme: String = "light", size: TextSize = .normal, more: [String] = []) -> XCUIApplication {
        launchApp(["--ui-test-trainer-\(screen)", "--trainer-script-\(script)"] + more, language: language, theme: theme, size: size)
    }

    @MainActor
    private func launchApp(_ arguments: [String], language: String = "uk", theme: String = "light", size: TextSize = .normal) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments + [
            "--skip-feature-onboarding", "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES", "-pending_initial_auth_entry", "NO",
            "-festiveSeason", "on", "-selectedTheme", theme, "-AppleInterfaceStyle", theme == "dark" ? "Dark" : "Light",
            "-selected_locale", language, "-AppleLanguages", "(\(language))", "-AppleLocale", language == "uk" ? "uk_UA" : "\(language)_CH",
            "-UIPreferredContentSizeCategoryName", size.rawValue
        ]
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        return app
    }

    @MainActor
    private func tap(_ element: XCUIElement, timeout: TimeInterval = 6) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), element.description)
        element.tap()
    }

    /// Scrolls until the middle of the element is well inside the screen.
    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 {
            let middle = element.exists ? element.frame.midY : .greatestFiniteMagnitude
            if middle > app.frame.maxY - 150 { app.swipeUp(velocity: .slow) } else if middle < 120 { app.swipeDown(velocity: .slow) } else { return }
        }
    }

    private func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }
}
