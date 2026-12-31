import Foundation

@MainActor
final class MainTabRouter: ObservableObject {
    @Published private(set) var selectedTab = 0
    @Published private(set) var isBottomBarHidden = false
    @Published private(set) var requestedDirectorySection: DovidnykRouteSection?
    @Published private(set) var requestedDirectoryRouteID = UUID()
    @Published private(set) var activeDeepLink: DeepLink?
    /// The tabs opened so far. A page lives as long as its number stays: a visited tab keeps its place in the list
    /// and the words in its search, and a new number builds it again.
    @Published private(set) var pages: [Int: Int] = [0: 0]
    private var pageCount = 0

    nonisolated static let settingsTab = 5
    /// Tab 4 was the people search. It is switched off, so anything that still asks for it lands on Home.
    nonisolated private static let retiredPeopleTab = 4

    nonisolated static func resolvedTab(_ tab: Int) -> Int {
        tab == retiredPeopleTab ? 0 : min(max(tab, 0), settingsTab)
    }

    /// `keepsPage` is for the dock: going back to a tab shows it as it was left. A link or a button of another page
    /// asks for something of its own, so it starts from the first screen.
    func select(tab: Int, keepsPage: Bool = false) {
        let target = Self.resolvedTab(tab)
        // Tapping the tab you are already on takes it back to its first screen, as in system apps.
        if target == selectedTab {
            NotificationCenter.default.post(name: .journeyTabReselected, object: target)
        }
        move(to: target, keepsPage: keepsPage)
    }

    private func move(to tab: Int, keepsPage: Bool = false) {
        guard tab != selectedTab else { return }
        if pages[tab] == nil || !keepsPage {
            pageCount += 1
            pages[tab] = pageCount
        }
        selectedTab = tab
    }

    /// The tabs out of sight were built for another language, place or person, or the phone is short of memory.
    func forgetHiddenPages() {
        guard pages.count > 1 else { return }
        pages = pages.filter { $0.key == selectedTab }
    }

    func open(_ payload: SwitchTabPayload) {
        move(to: Self.resolvedTab(payload.tab))
        guard payload.tab == 1 else { return }
        requestedDirectorySection = payload.section
        requestedDirectoryRouteID = payload.routeID
    }

    func setBottomBarHidden(_ hidden: Bool) {
        isBottomBarHidden = hidden
    }

    func open(_ deepLink: DeepLink) {
        if let tab = deepLink.rootTabIndex {
            move(to: tab)
        }
        activeDeepLink = deepLink
    }

    func consumeDeepLink() {
        activeDeepLink = nil
    }
}
