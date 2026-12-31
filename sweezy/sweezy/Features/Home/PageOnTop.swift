import SwiftUI
import UIKit

/// Opens the page of a push or a link above whatever covers the tabs. SwiftUI shows one page per place: with a guide or
/// a half-written form open, the page asked for would wait behind it, and the tap on the push would seem to do nothing.
/// Closing the page brings the person back to where they were.
@MainActor
enum PageOnTop {
    /// What the pages find around them in the app. A page presented through UIKit inherits none of it.
    struct Surroundings {
        let appContainer: AppContainer
        let themeManager: ThemeManager
        let lockManager: AppLockManager
        let sessionManager: SessionManager
        var businessMode: BusinessModeStore?
    }

    private weak static var current: UIViewController?
    private static var currentID = ""

    /// - Returns: False when nothing covers the tabs, or when it is a question that has to be answered first. The page
    ///   then opens the usual way.
    static func show(
        _ id: String, fullScreen: Bool, in surroundings: Surroundings, @ViewBuilder page: () -> some View
    ) -> Bool {
        guard let root = rootController, let top = topmost(above: root) else { return false }
        // The second tap on the same push.
        if top === current, currentID == id { return true }
        let host = UIHostingController(rootView: OnTopRoot(surroundings: surroundings, page: page()))
        host.modalPresentationStyle = fullScreen ? .fullScreen : .pageSheet
        if top === current, let below = top.presentingViewController {
            // One page of this kind is enough: five pushes must not leave five pages to close.
            below.dismiss(animated: false) { below.present(host, animated: true) }
        } else {
            top.present(host, animated: true)
        }
        current = host
        currentID = id
        return true
    }

    private static var rootController: UIViewController? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController
    }

    /// Nil when only the tabs are there or the last page is on its way out.
    static func topmost(above root: UIViewController) -> UIViewController? {
        var top = root
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        guard top !== root, !(top is UIAlertController), !(top is UIActivityViewController) else { return nil }
        return top
    }
}

private struct OnTopRoot<Page: View>: View {
    @ObservedObject private var appContainer: AppContainer
    @ObservedObject private var themeManager: ThemeManager
    private let surroundings: PageOnTop.Surroundings
    private let page: Page

    init(surroundings: PageOnTop.Surroundings, page: Page) {
        appContainer = surroundings.appContainer
        themeManager = surroundings.themeManager
        self.surroundings = surroundings
        self.page = page
    }

    var body: some View {
        Group {
            if let businessMode = surroundings.businessMode {
                page.environmentObject(businessMode)
            } else {
                page
            }
        }
        .environmentObject(appContainer)
        .environmentObject(appContainer.accountManager)
        .environmentObject(appContainer.appointmentRepository)
        .environmentObject(themeManager)
        .environmentObject(surroundings.lockManager)
        .environmentObject(surroundings.sessionManager)
        .environment(\.locale, appContainer.currentLocale)
        .preferredColorScheme(themeManager.colorScheme)
    }
}
