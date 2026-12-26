import XCTest

final class BenefitsCalculatorUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    /// Zurich has checked limits: the answer has to follow the ruler, the family and the switch.
    @MainActor
    func testAnswerFollowsIncomeAndFamily() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-debugRoute", "calculator", "--skip-feature-onboarding", "-onboarding_completed", "YES",
            "-initial_auth_choice_completed", "YES", "-pending_initial_auth_entry", "NO", "-paperwork.canton", "ZH",
            "-selected_locale", "uk", "-AppleLanguages", "(uk)"]
        app.launch()
        let ruler = app.descendants(matching: .any)["calculator.income"]
        XCTAssertTrue(ruler.waitForExistence(timeout: 20))

        ruler.swipeRight(velocity: .fast)
        ruler.swipeRight(velocity: .fast)
        XCTAssertTrue(verdict("likely", in: app).waitForExistence(timeout: 5))
        for _ in 0..<4 { ruler.swipeLeft(velocity: .fast) }
        XCTAssertTrue(verdict("unlikely", in: app).waitForExistence(timeout: 5))

        app.buttons["calculator.details"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["kk.subsidy.apply"].waitForExistence(timeout: 5))
        app.swipeDown(velocity: .fast)

        app.swipeUp()
        let social = app.switches["calculator.social"]
        XCTAssertTrue(social.waitForExistence(timeout: 5))
        social.switches.firstMatch.tap()
        app.swipeDown()
        XCTAssertTrue(verdict("socialAssistance", in: app).waitForExistence(timeout: 5))

        app.buttons["calculator.close"].tap()
        XCTAssertTrue(ruler.waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func verdict(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["calculator.verdict.\(name)"]
    }
}
