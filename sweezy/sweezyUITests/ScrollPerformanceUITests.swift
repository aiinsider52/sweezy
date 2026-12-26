import XCTest

/// CPU time and memory of the main screens: standing still, being scrolled, and switching tabs.
/// Run them on their own; the numbers mean something only against another run on the same machine.
final class ScrollPerformanceUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = true }

    @MainActor func testHome() { measureScreen(["-screenshotTab", "0"]) }
    @MainActor func testGuides() { measureScreen(["-screenshotTab", "1"]) }
    @MainActor func testTools() { measureScreen(["-screenshotTab", "1", "-screenshotDirectoryWorkspace", "tools"]) }
    @MainActor func testMarket() { measureScreen(["-screenshotTab", "3"]) }
    @MainActor func testSettings() { measureScreen(["-screenshotTab", "5"]) }
    @MainActor func testDiscovery() { measureScreen(["-screenshotTab", "1", "-screenshotDiscovery", "YES"]) }

    @MainActor
    func testSwitchingTabs() {
        let app = launch(["-screenshotTab", "0"])
        let tabs = ["tab.directory", "tab.map", "tab.marketplace", "tab.settings", "tab.home"].map { app.buttons[$0].firstMatch }
        let spots = tabs.map { $0.frame }
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTCPUMetric(application: app), XCTMemoryMetric(application: app)], options: options) {
            for spot in spots {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: spot.midX, dy: spot.midY)).tap()
                RunLoop.current.run(until: Date().addingTimeInterval(1))
            }
        }
    }

    @MainActor
    private func measureScreen(_ arguments: [String]) {
        let app = launch(arguments)
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTCPUMetric(application: app), XCTMemoryMetric(application: app)], options: options) {
            for (from, to) in [(0.75, 0.2), (0.75, 0.2), (0.25, 0.8), (0.25, 0.8)] {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: from))
                    .press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: to)), withVelocity: 1600, thenHoldForDuration: 0)
            }
        }
    }

    @MainActor
    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--skip-feature-onboarding", "-onboarding_completed", "YES", "-initial_auth_choice_completed", "YES",
            "-pending_initial_auth_entry", "NO", "-festiveSeason", "on", "-selected_locale", "uk", "-AppleLanguages", "(uk)"
        ] + arguments
        app.launchEnvironment["UITESTS"] = "1"
        app.launch()
        RunLoop.current.run(until: Date().addingTimeInterval(6))
        return app
    }
}
