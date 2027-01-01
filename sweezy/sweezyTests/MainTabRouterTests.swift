import XCTest
@testable import sweezy

@MainActor
final class MainTabRouterTests: XCTestCase {
    func testTheDockKeepsAVisitedTabAndALinkStartsItAnew() {
        let router = MainTabRouter()
        router.select(tab: 3, keepsPage: true)
        let market = router.pages[3]
        XCTAssertNotNil(market)
        XCTAssertNil(router.pages[2], "a tab is built on its first visit")

        router.select(tab: 0, keepsPage: true)
        router.select(tab: 3, keepsPage: true)
        XCTAssertEqual(router.pages[3], market)

        router.select(tab: 0, keepsPage: true)
        router.open(SwitchTabPayload(tab: 3))
        XCTAssertNotEqual(router.pages[3], market)
    }

    func testHiddenTabsAreForgottenAndTheOpenOneStays() {
        let router = MainTabRouter()
        router.select(tab: 1, keepsPage: true)
        let open = router.pages[1]
        router.forgetHiddenPages()
        XCTAssertEqual(router.pages, [1: open!])
    }
}
