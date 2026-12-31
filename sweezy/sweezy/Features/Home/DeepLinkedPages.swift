import SwiftUI

/// Pages that a push or a link opens on top of the tabs, wherever the person was before.
enum DeepLinkedPage: Identifiable, Equatable {
    case event(String), chats, plan, digest, letters, businessPage(String), workspace(String), bookings, myListings

    init?(_ link: DeepLink) {
        switch link {
        case .event(let id): self = .event(id)
        case .chats: self = .chats
        case .plan: self = .plan
        case .digest: self = .digest
        case .letters: self = .letters
        case .businessPage(let id): self = .businessPage(id)
        case .workspace(let ownerID): self = .workspace(ownerID)
        case .bookings: self = .bookings
        case .myListings: self = .myListings
        default: return nil
        }
    }

    var id: String { "\(self)" }

    /// Nothing can be half written here, so the page may make room for the next link.
    var isForReading: Bool {
        switch self {
        case .event, .chats, .plan, .digest, .businessPage, .bookings: return true
        case .letters, .workspace, .myListings: return false
        }
    }

    /// These are made to fill the screen and have a close button of their own.
    var isFullScreen: Bool {
        switch self {
        case .chats, .businessPage, .workspace, .bookings: return true
        default: return false
        }
    }
}

extension DeepLink {
    /// Behind an event the market shows its list of events, so closing the page leaves the person among them.
    var opensEvents: Bool {
        switch self {
        case .events, .event: return true
        default: return false
        }
    }
}

struct DeepLinkedPages: ViewModifier {
    @Binding var page: DeepLinkedPage?

    func body(content: Content) -> some View {
        content
            .sheet(item: part(fullScreen: false)) { DeepLinkedPageView(page: $0) }
            .fullScreenCover(item: part(fullScreen: true)) { DeepLinkedPageView(page: $0) }
    }

    private func part(fullScreen: Bool) -> Binding<DeepLinkedPage?> {
        Binding(
            get: { page?.isFullScreen == fullScreen ? page : nil },
            // The sheet that goes away must not close the page that takes its place.
            set: { if $0 != nil || page?.isFullScreen == fullScreen { page = $0 } }
        )
    }
}

struct DeepLinkedPageView: View {
    let page: DeepLinkedPage
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content
            .environmentObject(appContainer)
            .environmentObject(lockManager)
            .environmentObject(sessionManager)
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .event(let id): EventDetailView(eventId: id)
        case .chats: ChatInboxView()
        case .plan: closable { MyPlanView() }
        case .digest: closable { WeeklyDigestView() }
        case .letters: closable { LetterExplainerView() }
        case .businessPage(let id): BusinessPageView(businessID: id)
        case .workspace(let ownerID): WorkspaceLinkView(ownerID: ownerID)
        case .bookings: MyBusinessBookingsView()
        case .myListings: MyListingsView()
        }
    }

    /// Pages that are usually pushed and have only a back button.
    private func closable<Page: View>(@ViewBuilder _ page: () -> Page) -> some View {
        NavigationStack {
            page().toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("common.close".localized) { dismiss() } }
            }
        }
    }
}

/// The team somebody has just been added to. The push only knows whose business it is.
private struct WorkspaceLinkView: View {
    let ownerID: String
    @Environment(\.dismiss) private var dismiss
    @State private var workspace: BusinessWorkspace?
    @State private var problem: Problem?

    private enum Problem { case offline, gone }

    var body: some View {
        if let workspace {
            MarketplaceProDashboardView(dashboard: nil, listings: [], workspace: workspace) { _ in }
        } else {
            NavigationStack {
                ZStack {
                    JourneyPageBackground()
                    switch problem {
                    case nil:
                        ProgressView().tint(JourneyVisual.accentText)
                    case .offline:
                        MascotEmptyState(
                            title: "business.directory.error_title".localized, subtitle: "business.directory.error_subtitle".localized,
                            actionTitle: "bm.retry".localized, spot: .offline
                        ) { Task { await load() } }
                            .padding(24)
                    case .gone:
                        MascotEmptyState(
                            title: "push.team.gone.title".localized, subtitle: "push.team.gone.text".localized,
                            actionTitle: "common.close".localized, spot: .noResults
                        ) { dismiss() }
                            .padding(24)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("common.close".localized) { dismiss() } }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        problem = nil
        do {
            workspace = try await BusinessProAPI.workspaces().first { $0.ownerUserID == ownerID }
            if workspace == nil { problem = .gone }
        } catch is CancellationError {
            return
        } catch {
            problem = .offline
        }
    }
}
