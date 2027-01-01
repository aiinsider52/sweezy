import SwiftUI
import Combine

/// The owner's side: the invitation and three steps without a page, five tabs with one.
struct BusinessModeRoot: View {
    @EnvironmentObject private var store: BusinessModeStore
    @EnvironmentObject private var appContainer: AppContainer

    var body: some View {
        GeometryReader { geometry in
            Group {
                switch store.stage {
                case _ where store.isGuest: BusinessGuestPage()
                case .unknown: waiting
                case .none, .draft: BusinessRegistration()
                default: BusinessTabs()
                }
            }
            .environment(\.businessScale, min(geometry.size.width, 480) / 390)
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .alert("Sweezy", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("common.ok".localized, role: .cancel) { store.notice = nil }
        } message: { Text(store.notice ?? "") }
        .onReceive(
            // Someone wrote: the queue at the door grows without pulling anything.
            appContainer.chatStore.$conversations
                .map { $0.compactMap(\.lastMessageAt).max() }
                .removeDuplicates()
                .dropFirst()
                .debounce(for: .seconds(0.7), scheduler: DispatchQueue.main)
        ) { _ in Task { await store.load() } }
        // Without its own element the name of the page would replace the names of everything on it.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("business.mode.root")
    }

    private var waiting: some View {
        VStack(spacing: 18) {
            if store.isLoading || !store.isOffline {
                ProgressView().tint(JourneyVisual.primaryText)
            } else {
                SweezyCompanionPicture(pose: .help).frame(height: 150)
                Text("bm.offline".localized)
                    .font(.system(size: 20, weight: .black))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .multilineTextAlignment(.center)
                BusinessPrimaryButton(title: "bm.retry".localized) { Task { await store.load() } }
                BusinessSecondaryButton(title: "bm.back_personal".localized) { store.leaveQuietly() }
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct BusinessTabs: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            Group {
                switch store.tab {
                case .today: BusinessTodayView()
                case .inbox: BusinessInboxView()
                case .calendar: BusinessCalendarView()
                case .place: BusinessPlaceView()
                case .cabinet: BusinessCabinetView()
                }
            }
            // A task of its own: leaving the tab ends the pull, and a cancelled question would look like no connection.
            .refreshable { await Task { await store.load() }.value }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    if store.isOffline {
                        BusinessSavedNote(date: store.savedAt, isLoading: store.isLoading) { Task { await store.load() } }
                            .background(JourneyVisual.pageBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .padding(.horizontal, 16)
                            .frame(maxWidth: 560)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    BusinessTabBar()
                }
                .animation(.easeOut(duration: 0.25), value: store.isOffline)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $store.openLeadID) { BusinessLeadView(leadID: $0) }
            .navigationDestination(item: $store.openClient) { BusinessClientCard(clientID: $0.id) }
        }
        .onChange(of: scenePhase) { _, phase in
            // The review can end and customers can write while the app is away.
            if phase == .active { Task { await store.load() } }
        }
    }
}

private struct BusinessTabBar: View {
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 4) {
            ForEach(BusinessTab.allCases) { button($0) }
        }
        .padding(6)
        .background(JourneyVisual.primaryText, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(alignment: .bottom) {
            LinearGradient(colors: [JourneyVisual.pageBackground.opacity(0), JourneyVisual.pageBackground], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.55))
                .padding(.top, -20)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.76), value: store.tab)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func button(_ tab: BusinessTab) -> some View {
        let isOn = store.tab == tab, waiting = tab == .inbox ? store.newLeads.count : 0
        return Button {
            store.tab = tab
        } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.icon)
                    .symbolVariant(isOn ? .fill : .none)
                    .font(.system(size: 18, weight: .semibold))
                    .symbolEffect(.bounce, value: isOn)
                    .overlay(alignment: .topTrailing) {
                        if waiting > 0 && !isOn {
                            Text("\(waiting)")
                                .font(.system(size: 11, weight: .black))
                                .foregroundStyle(BusinessInk.ink)
                                .padding(.horizontal, 4)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(JourneyVisual.lime, in: Capsule())
                                .offset(x: 11, y: -8)
                        }
                    }
                if isOn {
                    Text(tab.title)
                        .font(.system(size: 14, weight: .heavy))
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity.combined(with: .scale(scale: 0.6, anchor: .leading)))
                }
            }
            .foregroundStyle(isOn ? BusinessInk.ink : (colorScheme == .dark ? Color(white: 0.3) : Color(white: 0.79)))
            .padding(.horizontal, isOn ? 15 : 0)
            .frame(maxWidth: isOn ? nil : .infinity)
            .frame(height: 50)
            .background {
                if isOn {
                    Capsule()
                        .fill(JourneyVisual.lime)
                        .overlay(alignment: .top) {
                            if festiveDecor && FestiveSeason.isSeasonNow { FestiveSnowCap().frame(height: 13).offset(y: -6) }
                        }
                        .matchedGeometryEffect(id: "business-tab", in: pill)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .accessibilityLabel(waiting > 0 ? "\(tab.title), \(BusinessText.plural("bm.waiting", waiting))" : tab.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("business.tab.\(tab)")
    }
}
