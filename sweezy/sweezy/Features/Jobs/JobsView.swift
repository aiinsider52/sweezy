import SwiftUI

/// The job search: vacancies on one side, the ones a person keeps or has applied for on the other.
struct JobsView: View {
    enum Tab: String, CaseIterable { case search, mine }

    /// Everything that opens above the list.
    enum Route: Identifiable {
        case job(APIClient.JobItem), filters, alerts, signIn, report, page(URL), question
        case cv, employer, apply(APIClient.JobItem), practise(APIClient.JobItem), letter(APIClient.JobApplication)
        case followUp(APIClient.JobApplication)

        var id: String {
            switch self {
            case .job(let job): return "job.\(job.id)"
            case .apply(let job): return "apply.\(job.id)"
            case .practise(let job): return "practise.\(job.id)"
            case .letter(let row): return "letter.\(row.id)"
            case .followUp(let row): return "followUp.\(row.id)"
            case .page(let url): return "page.\(url.absoluteString)"
            default: return "\(self)"
            }
        }

        fileprivate var isCover: Bool {
            switch self {
            case .cv, .employer, .apply: return true
            default: return false
            }
        }
    }

    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var sessionManager: SessionManager
    @EnvironmentObject private var lockManager: AppLockManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var store: JobsStore
    @State private var tab: Tab
    @State private var sheet: Route?
    @State private var cover: Route?
    @Namespace private var tabShape

    init() { self.init(store: Self.freshStore()) }

    init(store: @autoclosure @escaping () -> JobsStore, tab: Tab = .search) {
        _store = StateObject(wrappedValue: store())
        _tab = State(initialValue: tab)
    }

    private static func freshStore() -> JobsStore {
        #if DEBUG
        if JobsUITestHost.isHub { return JobSamples.store(JobSamples.service()) }
        if JobsUITestHost.isGate { return JobSamples.store(JobSamples.service(), hasCV: false, isSignedIn: false) }
        #endif
        return JobsStore(book: .shared)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            // Both stay alive, so that the list is where it was after a look at the own vacancies.
            ZStack {
                JobsSearchScreen(store: store, go: go)
                    .opacity(tab == .search ? 1 : 0)
                    .allowsHitTesting(tab == .search)
                    .accessibilityHidden(tab != .search)
                if tab == .mine {
                    MyJobsScreen(store: store, go: go) { select(.search) }
                        .transition(.opacity)
                }
            }
            .jobNotices(store, isShown: sheet == nil && cover == nil)
        }
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .interactiveSwipeBackEnabled()
        .sheet(item: $sheet, onDismiss: afterCover) { route in content(of: route) }
        .fullScreenCover(item: $cover, onDismiss: afterCover) { route in content(of: route) }
        .onAppear {
            hideBottomBar(true)
            appContainer.telemetry.info("view_open", source: "jobs", message: "JobsView opened")
        }
        .onDisappear { hideBottomBar(false) }
        .onChange(of: store.opensMine) { _, opens in
            guard opens else { return }
            store.opensMine = false
            sheet = nil
            cover = nil
            select(.mine)
        }
        .task { await start() }
        .onChange(of: sessionManager.isAuthenticated) { _, isSignedIn in
            if isSignedIn, sheet?.id == Route.signIn.id { sheet = nil }
            Task { await accountChanged() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .accountScopeDidChange)) { _ in
            Task { await accountChanged() }
        }
        .onChange(of: store.phase) { _, phase in
            guard phase == .ready || phase == .empty else { return }
            appContainer.telemetry.retention(.jobSearchPerformed, source: "jobs", meta: [
                "has_text": String(!store.searchedText.isEmpty), "filters": String(store.filters.activeCount), "results": String(store.jobs.count)
            ])
        }
    }

    // MARK: Top

    private var topBar: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        back
                        Spacer(minLength: 0)
                        bell
                        menu
                    }
                    tabs
                }
            } else {
                HStack(spacing: 8) {
                    back
                    tabs
                    bell
                    menu
                }
            }
        }
        .padding(.horizontal, 16)
        // Clear of the festive lights that hang below the status bar.
        .padding(.top, 9)
        .padding(.bottom, 6)
    }

    private var back: some View {
        JobRoundButton(icon: "chevron.left", label: "Назад".localized) { dismiss() }.accessibilityIdentifier("jobs.back")
    }

    private var bell: some View {
        JobRoundButton(icon: store.alerts?.contains(where: \.enabled) == true ? "bell.badge.fill" : "bell", label: "jobs.alert.title".localized) {
            go(store.isSignedIn ? .alerts : .signIn)
        }
        .accessibilityIdentifier("jobs.alerts")
    }

    private var menu: some View {
        Menu {
            Button { go(store.isSignedIn ? .report : .signIn) } label: { Label("career.report.title".localized, systemImage: "list.clipboard") }
            Button { go(store.isSignedIn ? .employer : .signIn) } label: { Label("jobs.employer.title".localized, systemImage: "building.2") }
        } label: {
            JobRoundLabel(icon: "ellipsis")
        }
        .accessibilityLabel("jobs.menu".localized)
        .accessibilityIdentifier("jobs.menu")
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.self) { item in
                let isOn = item == tab
                Button { select(item) } label: {
                    HStack(spacing: 6) {
                        Text("jobs.tab.\(item.rawValue)".localized).lineLimit(1).minimumScaleFactor(0.7)
                        if item == .mine, activeCount > 0 {
                            Text(verbatim: "\(activeCount)")
                                .jobsFont(12, .black, relativeTo: .caption, digits: true)
                                .foregroundColor(.black)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 20, minHeight: 20)
                                .background(JourneyVisual.lime, in: Capsule())
                        }
                    }
                    .jobsFont(15, .heavy, relativeTo: .subheadline)
                    .foregroundColor(isOn ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background {
                        if isOn { Capsule().fill(JourneyVisual.primaryText).matchedGeometryEffect(id: "tab", in: tabShape) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("jobs.tab.\(item.rawValue)")
            }
        }
        .padding(3)
        .background(JourneyVisual.softSurface, in: Capsule())
        .overlay { Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1) }
        .sensoryFeedback(.selection, trigger: tab)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private var activeCount: Int { store.applications.filter { !["rejected", "withdrawn"].contains($0.status) }.count }

    private func select(_ item: Tab) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : JobsMotion.spring) { tab = item }
    }

    // MARK: Data

    private func start() async {
        openStore()
        if let region = JobsSearchPreset.pendingCanton { store.filters.region = region; store.filters.place = "" }
        if let city = JobsSearchPreset.pendingCity { store.filters.place = city; store.filters.region = nil }
        let isPreset = JobsSearchPreset.pendingCanton != nil || JobsSearchPreset.pendingCity != nil
        JobsSearchPreset.pendingCanton = nil
        JobsSearchPreset.pendingCity = nil
        askAboutPending()
        async let catalog: Void = store.refreshCatalog()
        async let rows: Void = store.reloadApplications()
        async let alerts: Void = store.reloadAlerts()
        if store.phase == .idle || isPreset { await store.search() }
        _ = await (catalog, rows, alerts)
        await PaperworkMascot.prepare([.documents, .celebrate, .welcome], size: 120)
    }

    private func openStore() {
        store.hasList = true
        store.open(email: lockManager.userEmail, name: lockManager.userName, isSignedIn: sessionManager.isAuthenticated,
                   residence: appContainer.userProfile?.residenceStatusCode)
    }

    private func accountChanged() async {
        openStore()
        async let rows: Void = store.reloadApplications()
        async let alerts: Void = store.reloadAlerts()
        await store.search()
        _ = await (rows, alerts)
    }

    // MARK: Routes

    private func go(_ route: Route) {
        if route.isCover { cover = route } else { sheet = route }
    }

    private func afterCover() {
        hideBottomBar(true)
        openStore()
        askAboutPending()
    }

    /// Only the person knows what happened on the page of the employer, so the app asks, also after a restart.
    private func askAboutPending() {
        guard sheet == nil, cover == nil, store.shouldAskAboutPending() else { return }
        sheet = .question
    }

    private func hideBottomBar(_ isHidden: Bool) {
        NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: isHidden)
    }

    @ViewBuilder
    private func content(of route: Route) -> some View {
        switch route {
        case .job(let job): JobDetailView(store: store, job: job)
        case .filters: JobFiltersSheet(store: store)
        case .alerts: JobAlertsSheet(store: store)
        case .signIn: AuthEntryView(showsCloseButton: true) { sheet = nil }
        case .report: JobSearchReportView(applications: store.applications, applicantName: store.resume?.personal.fullName ?? lockManager.userName)
        case .page(let url): JobSafariView(url: url).ignoresSafeArea()
        case .question: JobReturnSheet(store: store)
        case .letter(let row): MyJobLetterSheet(store: store, application: row)
        case .followUp(let row): JobFollowUpSheet(store: store, application: row)
        case .practise(let job):
            VacancyInterviewView(vacancy: .init(item: job, cvSummary: store.resume?.personal.summary ?? "", language: CareerAPI.defaultLetterLanguage(for: job)))
        case .cv: CVBuilderView(onClose: { cover = nil })
        case .employer: JobEmployerHubView()
        case .apply(let job): JobApplyFlow(store: store, job: job)
        }
    }
}

/// A vacancy opened from a push or a link, without the list behind it.
struct JobLinkView: View {
    let id: String
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var sessionManager: SessionManager
    @EnvironmentObject private var lockManager: AppLockManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var store = JobsStore(book: .shared)
    @State private var job: APIClient.JobItem?
    @State private var problem: String?

    var body: some View {
        Group {
            if let job {
                JobDetailView(store: store, job: job)
            } else {
                VStack(spacing: 24) {
                    HStack {
                        Spacer()
                        JobRoundButton(icon: "xmark", label: "common.close".localized) { dismiss() }
                    }
                    if let problem {
                        MascotEmptyState(title: "jobs.link.failed".localized, subtitle: problem, actionTitle: "jobs.state.retry".localized, spot: .noResults) {
                            Task { await load() }
                        }
                    } else {
                        JobCardSkeleton().shimmering()
                    }
                    Spacer()
                }
                .padding(16)
                .background(JourneyPageBackground(isCalm: true))
            }
        }
        .presentationDragIndicator(.visible)
        .task { await load() }
    }

    private func load() async {
        problem = nil
        store.open(email: lockManager.userEmail, name: lockManager.userName, isSignedIn: sessionManager.isAuthenticated,
                   residence: appContainer.userProfile?.residenceStatusCode)
        async let rows: Void = store.reloadApplications()
        async let catalog: Void = store.refreshCatalog()
        do {
            job = try await store.service.job(id)
        } catch {
            job = store.storedVacancy(id)
            if job == nil { problem = JobsStore.text(of: error) }
        }
        _ = await (rows, catalog)
    }
}
