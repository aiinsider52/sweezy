import Combine
import SwiftUI

struct JourneyDirectoryView: View {
    @EnvironmentObject private var appContainer: AppContainer
    let requestedSection: DovidnykRouteSection?
    let routeID: UUID

    @StateObject private var germanGame = DailyGermanGameService()
    @State private var searchText = ""
    @State private var selectedCategory: GuideCategory?

    @State private var selectedGuide: Guide?
    @State private var selectedChecklist: Checklist?
    @State private var selectedWorkspace: JourneyDirectoryWorkspace = .guides
    @State private var selectedTool: JourneyToolRoute?
    @State private var selectedToolCategory: JourneyToolkitCategory = .all
    @State private var isSchedulingReminders = false
    @State private var reminderMessage: String?
    @State private var contentRevision = 0
    @AppStorage(JourneyPlanProgress.versionKey) private var planProgressVersion = 0
    @State private var visibleGuideCount = 12
    @State private var scrollToPlansToken = 0
    @State private var showFestiveClosures = false
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    #if DEBUG
    @State private var didApplyUITestRoute = false
    #endif

    var body: some View {
        NavigationStack {
            ZStack {
                JourneyVisual.pageBackground.ignoresSafeArea()

                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 18) {
                        if isFestive {
                            FestiveGarland(scallops: 4, sag: 14)
                                .padding(.horizontal, -20)
                                .padding(.bottom, -22)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(selectedWorkspace == .guides ? "journey.tab.directory".localized : workspaceTitle)
                                .font(.system(size: 28, weight: .heavy, design: .default))
                                .foregroundColor(JourneyVisual.primaryText)
                                .lineLimit(2)
                                .minimumScaleFactor(0.76)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(headerSubtitle)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(JourneyVisual.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, 16)

                        JourneyWorkspaceSwitcher(
                            items: JourneyDirectoryWorkspace.allCases,
                            selection: $selectedWorkspace,
                            title: \.title,
                            icon: \.icon
                        )

                        workspaceContent
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 128)
                    }
                    .onChange(of: scrollToPlansToken) { _, _ in
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            withAnimation(.easeInOut(duration: 0.3)) {
                                proxy.scrollTo("directory-plans", anchor: .top)
                            }
                        }
                    }
                    #if DEBUG
                    .onAppear {
                        guard UserDefaults.standard.bool(forKey: "screenshotToolsNext") else { return }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                            withAnimation(.none) {
                                proxy.scrollTo("tools-next-actions", anchor: .top)
                            }
                        }
                    }
                    #endif
                }
            }
            // Scrim sits on this root only: on the whole stack it painted a paper band over
            // pushed screens with full-bleed photos (Swiss Discovery place pages).
            .statusBarScrim()
            .navigationBarHidden(true)
            .navigationDestination(item: $selectedGuide) { guide in
                GuideDetailView(guide: guide)
                    .statusBarScrim()
                    .interactiveSwipeBackEnabled()
            }
            .navigationDestination(isPresented: $showFestiveClosures) {
                FestiveClosuresView(country: festiveCountry, canton: festiveCanton)
                    .statusBarScrim()
                    .interactiveSwipeBackEnabled()
            }
            .navigationDestination(item: $selectedChecklist) { checklist in
                ChecklistDetailView(checklist: checklist)
                    .statusBarScrim()
                    .interactiveSwipeBackEnabled()
            }
            .navigationDestination(item: $selectedTool) { route in
                Group {
                    if route == .discoverSwitzerland {
                        // Manages its own status bar; its place pages are full-bleed photos.
                        toolDestination(route)
                    } else {
                        toolDestination(route).statusBarScrim()
                    }
                }
                .interactiveSwipeBackEnabled {
                    selectedTool = nil
                }
            }
            .task {
                if appContainer.contentService.guides.isEmpty || appContainer.contentService.checklists.isEmpty {
                    await appContainer.contentService.refreshContent()
                }
                contentRevision &+= 1
                #if DEBUG
                if UserDefaults.standard.bool(forKey: "screenshotGuideDetail"),
                   let guide = appContainer.contentService.guides.sorted(by: { $0.priority > $1.priority }).first {
                    selectedGuide = guide
                }
                #endif
            }
            // The catalog loads (or reloads after a country change) while this screen is visible.
            .onReceive(catalogChanges) { _ in
                contentRevision &+= 1
            }
            .onAppear {
                applyRequestedSection()
                #if DEBUG
                if let raw = UserDefaults.standard.string(forKey: "screenshotDirectoryWorkspace"),
                   let workspace = JourneyDirectoryWorkspace(rawValue: raw) {
                    selectedWorkspace = workspace
                }
                if !didApplyUITestRoute, UserDefaults.standard.bool(forKey: "screenshotDiscovery") {
                    didApplyUITestRoute = true
                    selectedWorkspace = .tools
                    DispatchQueue.main.async { selectedTool = .discoverSwitzerland }
                }
                if !didApplyUITestRoute,
                   ProcessInfo.processInfo.arguments.contains("--ui-test-cv-builder") {
                    didApplyUITestRoute = true
                    selectedWorkspace = .tools
                    DispatchQueue.main.async {
                        selectedTool = .cv
                    }
                }
                #endif
            }
            .onChange(of: routeID) { _, _ in
                applyRequestedSection()
            }
            .onReceive(NotificationCenter.default.publisher(for: .journeyTabReselected)) { note in
                guard note.object as? Int == 1 else { return }
                selectedGuide = nil
                selectedChecklist = nil
                selectedTool = nil
            }
        }
        .accessibilityIdentifier("directory.screen")
    }

    @ViewBuilder
    private var workspaceContent: some View {
        switch selectedWorkspace {
        case .guides:
            guidesWorkspace
        case .tools:
            toolsWorkspace
        }
    }

    /// 1 December – 7 January, unless the festive look is off in Settings.
    private var isFestive: Bool { festiveDecor && FestiveSeason.isSeasonNow }

    private var festiveCountry: ResidenceCountry {
        appContainer.userProfile?.country
            ?? ResidenceCountry(rawValue: APIClient.countryCode)
            ?? .switzerland
    }

    private var festiveCanton: Canton? {
        festiveCountry == .switzerland ? appContainer.userProfile?.canton : nil
    }

    private var guidesWorkspace: some View {
        let guides = filteredGuides
        let plans = filteredPlans
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let covers = isSearching ? [] : Array(guides.prefix(4))
        let rest = Array(guides.dropFirst(covers.count))

        return VStack(alignment: .leading, spacing: 18) {
            JourneySearchField(text: $searchText, prompt: "journey.directory.search_placeholder".localized)

            if guides.isEmpty, appContainer.contentService.isLoading, localeGuides.isEmpty {
                SkeletonList(rows: 3)
            } else {
                if !isSearching, selectedCategory == nil, isFestive {
                    FestiveDirectorySection(country: festiveCountry, canton: festiveCanton) {
                        showFestiveClosures = true
                    }
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                }

                if !isSearching, selectedCategory == nil, let active = activePlan {
                    JourneyContinuePlanCard(checklist: active.checklist, nextStep: active.step, done: active.done) {
                        selectedChecklist = active.checklist
                    }
                    .transition(.opacity)
                }

                if !covers.isEmpty {
                    guideCovers(covers)
                }

                topicRail

                if !plans.isEmpty {
                    plansSection(plans)
                        .id("directory-plans")
                }

                if guides.isEmpty && plans.isEmpty {
                    MascotEmptyState(
                        title: "journey.directory.no_guides.title".localized,
                        subtitle: "journey.directory.no_guides.subtitle".localized,
                        spot: .noResults
                    )
                } else if !rest.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text(isSearching ? "journey.directory.results".localized : "journey.directory.all_guides".localized)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                        Text("\(rest.count)")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(JourneyVisual.secondaryText)
                        Spacer()
                    }

                    // One quiet list with hairlines instead of a stack of bordered cards.
                    LazyVStack(spacing: 0) {
                        let shown = Array(rest.prefix(visibleGuideCount))
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, guide in
                            Button { selectedGuide = guide } label: {
                                JourneyGuideCompactRow(
                                    guide: guide,
                                    imageName: guide.coverAsset,
                                    hasPlan: planIDs.contains(guide.relatedChecklistId?.lowercased() ?? ""),
                                    isRead: appContainer.userStats.isGuideRead(id: guide.id)
                                )
                            }
                            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
                            if index < shown.count - 1 {
                                Divider().padding(.leading, 80)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))

                    if rest.count > visibleGuideCount {
                        Button {
                            withAnimation(.easeOut(duration: 0.25)) { visibleGuideCount += 12 }
                        } label: {
                            HStack(spacing: 8) {
                                Text("journey.directory.show_more".localized(with: min(12, rest.count - visibleGuideCount)))
                                Image(systemName: "chevron.down")
                            }
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(Theme.Colors.card, in: Capsule())
                            .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
                        }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                    }
                }
            }
        }
        .onChange(of: selectedCategory) { _, _ in visibleGuideCount = 12 }
        .onChange(of: searchText) { _, _ in visibleGuideCount = 12 }
    }

    /// The top guides as swipeable editorial covers; the next one peeks in from the edge.
    private func guideCovers(_ guides: [Guide]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(guides.enumerated()), id: \.element.id) { index, guide in
                    JourneyGuideFeatureCard(guide: guide, isFirst: index == 0) { selectedGuide = guide }
                        .containerRelativeFrame(.horizontal) { width, _ in guides.count > 1 ? width - 28 : width }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollClipDisabled()
    }

    /// Step-by-step plans: what used to be a separate checklist tab, now next to the guides it belongs to.
    private func plansSection(_ plans: [Checklist]) -> some View {
        let _ = planProgressVersion
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text("journey.directory.plans.title".localized)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                    Text("\(plans.count)")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(JourneyVisual.secondaryText)
                    Spacer()
                }
                Text("journey.directory.plans.subtitle".localized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(plans) { plan in
                        JourneyPlanCard(checklist: plan, done: JourneyPlanProgress.completed(plan).count) {
                            selectedChecklist = plan
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }

    private var topicRail: some View {
        let all = localeGuides
        let counts = Dictionary(grouping: all, by: \.category).mapValues(\.count)
        let topics = GuideCategory.allCases.filter { (counts[$0] ?? 0) > 0 }
            .sorted { (counts[$0] ?? 0) > (counts[$1] ?? 0) }

        return VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    JourneyGuideTopicTile(
                        title: "common.all".localized,
                        icon: "square.grid.2x2.fill",
                        swatch: JourneyCategoryPalette.lime,
                        count: all.count,
                        selected: selectedCategory == nil
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) { selectedCategory = nil }
                    }
                    ForEach(topics, id: \.self) { category in
                        JourneyGuideTopicTile(
                            title: category.localizedName,
                            icon: category.iconName,
                            swatch: category.swatch,
                            count: counts[category] ?? 0,
                            selected: selectedCategory == category
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedCategory = selectedCategory == category ? nil : category
                            }
                        }
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var toolsWorkspace: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(JourneyToolkitCategory.availableCases(countryCode: APIClient.countryCode)) { category in
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    selectedToolCategory = category
                                }
                            } label: {
                                Label(category.title, systemImage: category.icon)
                                    .font(.system(size: 13, weight: .semibold, design: .default))
                                    .foregroundColor(selectedToolCategory == category ? .black : JourneyVisual.primaryText)
                                    .padding(.horizontal, 14)
                                    .frame(height: 38)
                                    .background(selectedToolCategory == category ? JourneyVisual.lime : Theme.Colors.card)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule().stroke(
                                            selectedToolCategory == category ? JourneyVisual.lime : JourneyVisual.softBorder,
                                            lineWidth: selectedToolCategory == category ? 1.4 : 1
                                        )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .contentMargins(.horizontal, 0, for: .scrollContent)
            }

            if selectedToolCategory == .all {
                // Headline tools as a swipeable row of illustrated cards, everything else in one even grid.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(JourneyToolRoute.featured(countryCode: APIClient.countryCode)) { route in
                            JourneyToolHeroCard(route: route) {
                                selectedTool = route
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollClipDisabled()

                VStack(alignment: .leading, spacing: 12) {
                    Text("journey.directory.toolkit.current.title".localized)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .id("tools-next-actions")

                    toolGrid(JourneyToolRoute.everyday)
                }
            } else {
                toolGrid(selectedToolCategory.routes)
            }
        }
    }

    /// Plain (non-lazy) grid: ten tiles at most, and every tile stays in the accessibility tree.
    private func toolGrid(_ routes: [JourneyToolRoute]) -> some View {
        let available = routes.filter { $0.isAvailable(countryCode: APIClient.countryCode) }
        let rows = stride(from: 0, to: available.count, by: 2).map { Array(available[$0..<min($0 + 2, available.count)]) }
        return Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(rows, id: \.first) { row in
                GridRow {
                    ForEach(row) { route in
                        JourneyToolTile(route: route) {
                            selectedTool = route
                        }
                    }
                    if row.count == 1 {
                        Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    }
                }
            }
        }
    }

    private var totalPlanTaskCount: Int {
        appContainer.firstWeekService.tasks.count
    }

    private var completedPlanTaskCount: Int {
        appContainer.firstWeekService.tasks.filter(\.isDone).count
    }

    private var nextPlanAction: String {
        appContainer.firstWeekService.tasks.first(where: { !$0.isDone })?.title
            ?? "journey.directory.pick_next_step".localized
    }

    private var planProgressLabel: String {
        guard totalPlanTaskCount > 0 else { return "journey.directory.toolkit.plan.ready".localized }
        return "\(completedPlanTaskCount)/\(totalPlanTaskCount)"
    }

    private var workspaceTitle: String {
        switch selectedWorkspace {
        case .guides: return "journey.directory.workspace_title.guides".localized
        case .tools: return "journey.directory.workspace_title.tools".localized
        }
    }

    private var activationStages: [JourneyActivationStage] {
        let tasks = appContainer.firstWeekService.tasks
        let completedCount = tasks.filter(\.isDone).count
        let remindersScheduled = tasks.contains { !$0.notificationIds.isEmpty }
        return [
            JourneyActivationStage(id: "profile", title: "journey.directory.activation.profile".localized, icon: "person.crop.circle", isComplete: appContainer.userProfile != nil),
            JourneyActivationStage(id: "next", title: "journey.directory.activation.next_step".localized, icon: "arrow.right.circle", isComplete: !tasks.isEmpty),
            JourneyActivationStage(id: "action", title: "journey.directory.activation.first_action".localized, icon: "checkmark.circle", isComplete: completedCount > 0),
            JourneyActivationStage(id: "reminder", title: "journey.directory.activation.reminder".localized, icon: "bell", isComplete: remindersScheduled),
            JourneyActivationStage(id: "result", title: "journey.directory.activation.result".localized, icon: "chart.line.uptrend.xyaxis", isComplete: completedCount > 0 || !appContainer.roadmapProgress.completedStageIds.isEmpty)
        ]
    }

    private var activationPercent: Int {
        let completed = activationStages.filter(\.isComplete).count
        return Int((Double(completed) / Double(activationStages.count) * 100).rounded())
    }

    private func applyRequestedSection() {
        switch requestedSection {
        case .checklists:
            selectedWorkspace = .guides
            scrollToPlansToken &+= 1
        case .tools:
            selectedWorkspace = .tools
        case .guides, .none:
            selectedWorkspace = .guides
        }
    }

    private func scheduleTaskReminders() {
        isSchedulingReminders = true
        Task { @MainActor in
            let scheduled = await appContainer.firstWeekService.scheduleReminders(
                using: appContainer.notificationService
            )
            reminderMessage = scheduled ? "journey.directory.reminders_enabled".localized : "journey.directory.check_notification_settings".localized
            isSchedulingReminders = false
            appContainer.telemetry.retention(
                .firstWeekReminderScheduled,
                source: "journey_tasks",
                meta: ["scheduled": String(scheduled)]
            )
        }
    }

    @ViewBuilder
    private func toolDestination(_ route: JourneyToolRoute) -> some View {
        switch route {
        case .myPlan: MyPlanView()
        case .letters: LetterExplainerView()
        case .officeVisit: OfficeVisitView(country: ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland)
        case .usefulServices: UsefulServicesView(country: ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland)
        case .documents: DocumentReadinessView()
        case .ask: AskSweezyView()
        case .deadlines: DeadlineEngineView()
        case .appointments: AppointmentsView()
        case .digest: WeeklyDigestView()
        case .careerHub: JobsView()
        case .cv: CVBuilderView {
            selectedTool = nil
        }
        case .templates: TemplatesView()
        case .cityHub: CityHubView(hub: CityHubData.zurich)
        case .experts: ExpertsDirectoryView()
        case .moments: JourneyMomentsView(profile: appContainer.userProfile)
        case .language: DailyGermanGameView(service: germanGame)
        case .roadmap: MountainRoadmapView()
        case .discoverSwitzerland: SwissDiscoveryView()
        case .holidays: HolidaysView()
        case .glossary: GlossaryView()
        case .taxes: TaxHelperView()
        case .healthInsurance: HealthInsuranceView()
        }
    }

    private var catalogChanges: AnyPublisher<Void, Never> {
        guard let service = appContainer.contentService as? ContentService else {
            return Empty().eraseToAnyPublisher()
        }
        // dropFirst: @Published replays its current value on subscribe, which would loop renders.
        return service.$guides.dropFirst().map { _ in () }
            .merge(with: service.$checklists.dropFirst().map { _ in () })
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    /// Every guide in the reader's language, before topic and search filters.
    private var localeGuides: [Guide] {
        let _ = contentRevision
        return appContainer.contentService.getGuidesForLocale(appContainer.currentLocale.identifier)
    }

    private var headerSubtitle: String {
        switch selectedWorkspace {
        case .guides: return "journey.directory.subtitle.guides_plans".localized(with: localeGuides.count, localizedChecklists.count)
        case .tools: return "journey.directory.toolkit.hero.subtitle".localized
        }
    }

    private var filteredGuides: [Guide] {
        localeGuides
            .filter { guide in
                let matchesCategory = selectedCategory == nil || guide.category == selectedCategory
                let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
                let matchesSearch = query.isEmpty || guide.searchRelevance(for: query) > 0
                return matchesCategory && matchesSearch
            }
            .sorted { $0.priority > $1.priority }
    }

    private var localizedChecklists: [Checklist] {
        let _ = contentRevision
        return appContainer.contentService.getChecklistsForLocale(appContainer.currentLocale.identifier)
            .sorted { $0.priority > $1.priority }
    }

    /// Plans under the same topic and search as the guides: the ones in progress first, finished ones last.
    private var filteredPlans: [Checklist] {
        let _ = planProgressVersion
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return localizedChecklists
            .filter { plan in
                let matchesCategory = selectedCategory == nil || plan.guideTopic == selectedCategory
                let matchesSearch = query.isEmpty
                    || plan.title.lowercased().contains(query)
                    || plan.description.lowercased().contains(query)
                    || plan.steps.contains { $0.title.lowercased().contains(query) }
                return matchesCategory && matchesSearch
            }
            .map { plan -> (Checklist, Int) in (plan, JourneyPlanProgress.completed(plan).count) }
            .sorted { lhs, rhs in
                let rank: (Checklist, Int) -> Int = { plan, done in
                    if done > 0 && done < plan.steps.count { return 0 }
                    return done >= plan.steps.count && !plan.steps.isEmpty ? 2 : 1
                }
                return rank(lhs.0, lhs.1) < rank(rhs.0, rhs.1)
            }
            .map(\.0)
    }

    /// The plan started but not finished, with its next step.
    private var activePlan: (checklist: Checklist, step: ChecklistStep, done: Int)? {
        let _ = planProgressVersion
        for plan in localizedChecklists {
            let completed = JourneyPlanProgress.completed(plan)
            guard !completed.isEmpty, completed.count < plan.steps.count,
                  let step = JourneyPlanProgress.nextStep(in: plan, completed: completed) else { continue }
            return (plan, step, completed.count)
        }
        return nil
    }

    private var planIDs: Set<String> {
        Set(localizedChecklists.map { $0.id.uuidString.lowercased() })
    }

}

private enum JourneyDirectoryWorkspace: String, CaseIterable, Identifiable {
    case guides
    case tools

    var id: String { rawValue }

    var title: String {
        switch self {
        case .guides: return "journey.directory.workspace.guides".localized
        case .tools: return "journey.directory.workspace.tools".localized
        }
    }

    var icon: String {
        switch self {
        case .guides: return "book.closed"
        case .tools: return "wrench.and.screwdriver"
        }
    }
}

private enum JourneyToolkitCategory: String, CaseIterable, Identifiable {
    case all
    case career
    case everyday
    case switzerland
    case community

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "journey.directory.toolkit.category.all".localized
        case .career: return "journey.directory.toolkit.category.career".localized
        case .everyday: return "journey.directory.toolkit.category.everyday".localized
        case .switzerland: return "journey.directory.toolkit.category.switzerland".localized
        case .community: return "journey.directory.toolkit.category.community".localized
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .career: return "briefcase.fill"
        case .everyday: return "checklist.checked"
        case .switzerland: return "mountain.2"
        case .community: return "person.2.fill"
        }
    }

    var routes: [JourneyToolRoute] {
        switch self {
        case .all: return JourneyToolRoute.everyday
        case .career: return [.careerHub]
        case .everyday: return [.myPlan, .officeVisit, .taxes, .healthInsurance, .documents, .usefulServices, .deadlines, .appointments, .digest, .templates, .glossary, .holidays]
        case .switzerland: return [.discoverSwitzerland, .cityHub, .roadmap]
        case .community: return [.experts, .moments]
        }
    }

    static func availableCases(countryCode: String) -> [JourneyToolkitCategory] {
        countryCode == "CH" ? allCases : allCases.filter { $0 != .switzerland }
    }
}

private enum JourneyToolRoute: String, Identifiable, CaseIterable {
    case myPlan
    case letters
    case officeVisit
    case usefulServices
    case documents
    case ask
    case deadlines
    case appointments
    case digest
    case careerHub
    case cv
    case templates
    case cityHub
    case experts
    case moments
    case language
    case roadmap
    case discoverSwitzerland
    case holidays
    case glossary
    case taxes
    case healthInsurance

    var id: String { rawValue }

    /// Headline tools shown as illustrated cards on "All".
    static func featured(countryCode: String) -> [JourneyToolRoute] {
        countryCode == "CH" ? [.letters, .careerHub, .discoverSwitzerland] : [.letters, .careerHub, .cv]
    }

    /// Everything else, once each. Ask Sweezy and the German word game live elsewhere now.
    static let everyday: [JourneyToolRoute] = [.myPlan, .taxes, .healthInsurance, .documents, .deadlines, .appointments, .templates, .glossary, .holidays, .digest, .experts, .cityHub, .moments, .roadmap]

    var swatch: JourneyCategorySwatch {
        switch self {
        case .myPlan, .roadmap, .letters: return JourneyCategoryPalette.lime
        case .officeVisit: return JourneyCategoryPalette.sky
        case .taxes: return JourneyCategoryPalette.sand
        case .healthInsurance: return JourneyCategoryPalette.coral
        case .usefulServices: return JourneyCategoryPalette.teal
        case .documents, .cityHub: return JourneyCategoryPalette.sky
        case .deadlines, .moments: return JourneyCategoryPalette.coral
        case .appointments, .experts: return JourneyCategoryPalette.teal
        case .digest, .cv, .careerHub: return JourneyCategoryPalette.sand
        case .templates, .ask, .language, .glossary: return JourneyCategoryPalette.lilac
        case .discoverSwitzerland: return JourneyCategoryPalette.lime
        case .holidays: return JourneyCategoryPalette.coral
        }
    }

    /// Illustrated backdrop for the headline cards.
    var heroImage: String {
        switch self {
        case .careerHub, .cv: return "story-jobs"
        case .letters, .officeVisit, .usefulServices: return "journey-tool-documents"
        case .discoverSwitzerland: return "swiss-discovery-aletsch"
        default: return imageName
        }
    }

    func isAvailable(countryCode: String) -> Bool {
        if countryCode == "CH" { return true }
        return ![.discoverSwitzerland, .cityHub, .moments, .roadmap, .taxes, .healthInsurance].contains(self)
    }

    var title: String {
        switch self {
        case .myPlan: return "journey.tool.my_plan.title".localized
        case .letters: return "letters.title".localized
        case .officeVisit: return "office.title".localized
        case .usefulServices: return "services.title".localized
        case .documents: return "journey.tool.documents.title".localized
        case .ask: return "journey.tool.ask.title".localized
        case .deadlines: return "journey.tool.deadlines.title".localized
        case .appointments: return "journey.tool.appointments.title".localized
        case .digest: return "journey.tool.digest.title".localized
        case .careerHub: return "journey.tool.jobs.title".localized
        case .cv: return "journey.tool.cv.title".localized
        case .templates: return "journey.tool.templates.title".localized
        case .cityHub: return "journey.tool.city_hub.title".localized
        case .experts: return "journey.tool.experts.title".localized
        case .moments: return "journey.tool.moments.title".localized
        case .language: return "journey.tool.language.title".localized
        case .roadmap: return "journey.tool.roadmap.title".localized
        case .discoverSwitzerland: return "journey.tool.discover_switzerland.title".localized
        case .holidays: return "holidays.title".localized
        case .glossary: return "glossary.title".localized
        case .taxes: return "tax.home.title".localized
        case .healthInsurance: return "Krankenkasse"
        }
    }

    var subtitle: String {
        switch self {
        case .myPlan: return "journey.tool.my_plan.subtitle".localized
        case .letters: return "letters.tool_subtitle".localized
        case .officeVisit: return "office.home.subtitle".localized
        case .usefulServices: return "services.tool_subtitle".localized
        case .documents: return "journey.tool.documents.subtitle".localized
        case .ask: return "journey.tool.ask.subtitle".localized
        case .deadlines: return "journey.tool.deadlines.subtitle".localized
        case .appointments: return "journey.tool.appointments.subtitle".localized
        case .digest: return "journey.tool.digest.subtitle".localized
        case .careerHub: return "journey.tool.jobs.subtitle".localized
        case .cv: return "journey.tool.cv.subtitle".localized
        case .templates: return "journey.tool.templates.subtitle".localized
        case .cityHub: return "journey.tool.city_hub.subtitle".localized
        case .experts: return "journey.tool.experts.subtitle".localized
        case .moments: return "journey.tool.moments.subtitle".localized
        case .language: return "journey.tool.language.subtitle".localized
        case .roadmap: return "journey.tool.roadmap.subtitle".localized
        case .discoverSwitzerland: return "journey.tool.discover_switzerland.subtitle".localized
        case .holidays: return "home.tool.holidays.subtitle".localized
        case .glossary: return "glossary.tool_subtitle".localized
        case .taxes: return "tax.home.subtitle".localized
        case .healthInsurance: return "kk.home.subtitle".localized
        }
    }

    var icon: String {
        switch self {
        case .myPlan: return "checklist.checked"
        case .letters: return "envelope.open.badge.clock"
        case .officeVisit: return "building.columns.fill"
        case .usefulServices: return "star.circle.fill"
        case .documents: return "doc.text.fill"
        case .ask: return "sparkles"
        case .deadlines: return "calendar.badge.exclamationmark"
        case .appointments: return "calendar.badge.plus"
        case .digest: return "newspaper.fill"
        case .careerHub: return "briefcase.fill"
        case .cv: return "person.text.rectangle.fill"
        case .templates: return "doc.on.doc.fill"
        case .cityHub: return "building.2.fill"
        case .experts: return "person.2.fill"
        case .moments: return "calendar.badge.clock"
        case .language: return "character.book.closed.fill"
        case .roadmap: return "point.topleft.down.to.point.bottomright.curvepath"
        case .discoverSwitzerland: return "binoculars.fill"
        case .holidays: return "calendar"
        case .glossary: return "character.book.closed.fill"
        case .taxes: return "percent"
        case .healthInsurance: return "cross.case.fill"
        }
    }

    var imageName: String {
        switch self {
        case .myPlan: return "journey-tool-my-plan"
        case .letters, .officeVisit, .usefulServices: return "journey-tool-documents"
        case .documents: return "journey-tool-documents"
        case .ask: return "journey-tool-ask"
        case .deadlines: return "journey-tool-deadlines"
        case .appointments: return "cityhub-zurich-fraumuenster"
        case .digest: return "cityhub-zurich-lake"
        case .careerHub: return "journey-tool-jobs"
        case .cv: return "journey-tool-cv"
        case .templates: return "cityhub-zurich-landesmuseum"
        case .cityHub: return "cityhub-zurich-lake"
        case .experts: return "journey-market-consultant"
        case .moments: return "swiss-moment-luzern"
        case .language: return "swiss-moment-grindelwald"
        case .roadmap: return "swiss-moment-grindelwald"
        case .discoverSwitzerland: return "swiss-discovery-aletsch"
        case .holidays: return "cityhub-zurich-fraumuenster"
        case .glossary, .taxes, .healthInsurance: return "journey-tool-documents"
        }
    }
}

private struct JourneyActivationStage: Identifiable {
    let id: String
    let title: String
    let icon: String
    let isComplete: Bool
}

private struct JourneyToolkitStatusBoard: View {
    let completedCount: Int
    let totalCount: Int
    let nextAction: String
    let planAction: () -> Void
    let askAction: () -> Void

    private var progress: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("journey.directory.toolkit.board.eyebrow".localized)
                        .font(.system(size: 10, weight: .black, design: .default))
                        .tracking(2.1)
                        .foregroundColor(Theme.Colors.textPrimary)

                    Text("journey.directory.toolkit.board.title".localized)
                        .font(.system(size: 28, weight: .black, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                }

                Spacer(minLength: 8)

                ZStack {
                    Circle()
                        .stroke(JourneyVisual.softBorder, lineWidth: 5)
                    Circle()
                        .trim(from: 0, to: max(progress, 0.08))
                        .stroke(JourneyVisual.lime, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(totalCount > 0 ? "\(completedCount)/\(totalCount)" : "—")
                        .font(.system(size: 11, weight: .black, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                }
                .frame(width: 52, height: 52)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("journey.directory.toolkit.board.next".localized)
                    .font(.system(size: 10, weight: .bold, design: .default))
                    .tracking(1.3)
                    .foregroundColor(JourneyVisual.secondaryText)
                Text(nextAction)
                    .font(.system(size: 17, weight: .bold, design: .default))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(2)
            }

            HStack(spacing: 9) {
                Button(action: planAction) {
                    Label("journey.directory.toolkit.board.open_plan".localized, systemImage: "checklist.checked")
                        .font(.system(size: 13, weight: .bold, design: .default))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(JourneyVisual.lime)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button(action: askAction) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Theme.Colors.textPrimary)
                        .frame(width: 48, height: 46)
                        .background(Theme.Colors.card)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(JourneyVisual.softBorder))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("journey.tool.ask.title".localized)
            }
        }
        .padding(20)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Theme.Colors.card)
                LinearGradient(
                    colors: [JourneyVisual.lime.opacity(0.12), Color.clear, Color.white.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(JourneyVisual.lime.opacity(0.38), lineWidth: 1)
        )
        .shadow(color: JourneyVisual.lime.opacity(0.12), radius: 24, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journey.toolkit.status")
    }
}

private struct JourneyEditorialPlanCard: View {
    let completedCount: Int
    let totalCount: Int
    let nextAction: String
    let action: () -> Void

    private var progress: Double {
        guard totalCount > 0 else { return 0 }
        return Double(completedCount) / Double(totalCount)
    }

    var body: some View {
        Button(action: action) {
            GeometryReader { geometry in
                ZStack(alignment: .bottomLeading) {
                    Theme.Colors.card

                    VStack(alignment: .leading, spacing: 10) {
                        Text("journey.directory.toolkit.recommended".localized)
                            .font(.system(size: 9, weight: .black, design: .default))
                            .tracking(1.8)
                            .foregroundColor(Theme.Colors.textPrimary)

                        Text("journey.tool.my_plan.title".localized)
                            .font(.system(size: 27, weight: .black, design: .default))
                            .foregroundColor(JourneyVisual.primaryText)

                        Text(nextAction)
                            .font(.system(size: 13, weight: .medium, design: .default))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .lineLimit(2)
                            .frame(maxWidth: min(230, geometry.size.width * 0.7), alignment: .leading)

                        HStack(alignment: .bottom, spacing: 12) {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(totalCount > 0 ? "\(completedCount) / \(totalCount)" : "journey.directory.toolkit.plan.ready".localized)
                                    .font(.system(size: 13, weight: .black, design: .default))
                                    .foregroundColor(Theme.Colors.textPrimary)

                                ProgressView(value: progress)
                                    .tint(JourneyVisual.lime)
                                    .frame(maxWidth: 180)
                            }

                            Spacer(minLength: 10)

                            Image(systemName: "arrow.right")
                                .font(.system(size: 18, weight: .black))
                                .foregroundColor(.black)
                                .frame(width: 48, height: 48)
                                .background(JourneyVisual.lime)
                                .clipShape(Circle())
                        }
                    }
                    .padding(20)
                }
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(JourneyVisual.softBorder, lineWidth: 1)
                )
            }
        }
        .frame(height: 200)
        .buttonStyle(.plain)
        .accessibilityLabel("journey.directory.plan_hero.accessibility".localized(with: completedCount, totalCount, nextAction))
        .accessibilityIdentifier("journey.tool.myPlan")
    }
}

/// Big illustrated tool card: artwork, title and subtitle on a soft dark fade, lime arrow.
private struct JourneyToolHeroCard: View {
    let route: JourneyToolRoute
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                FocusedSceneImage(name: route.heroImage, focusY: 0.12)
                    .allowsHitTesting(false)

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.3),
                        .init(color: .black.opacity(0.4), location: 0.62),
                        .init(color: .black.opacity(0.82), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 4) {
                    Label(route.title, systemImage: route.icon)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(route.subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.86))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .shadow(color: .black.opacity(0.3), radius: 6, y: 1)
                .padding(14)
            }
            .frame(width: 250, height: 156)
            .clipShape(shape)
            .overlay(shape.stroke(Color.white.opacity(0.3), lineWidth: 1))
            .contentShape(shape)
            .shadow(color: JourneyVisual.black.opacity(0.1), radius: 14, y: 6)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(route.title). \(route.subtitle)")
        .accessibilityIdentifier("journey.tool.\(route.rawValue)")
    }
}

/// Even two-column tile: sticker icon, title, one-line purpose.
private struct JourneyToolTile: View {
    let route: JourneyToolRoute
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                JourneyCategoryIcon(symbol: route.icon, swatch: route.swatch, size: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(route.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(route.subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
            .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(route.title). \(route.subtitle)")
        .accessibilityIdentifier("journey.tool.\(route.rawValue)")
    }
}

private struct JourneyToolActionRow: View {
    let route: JourneyToolRoute
    var badge: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                Image(systemName: route.icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Theme.Colors.textPrimary)
                    .frame(width: 42, height: 42)
                    .background(JourneyVisual.lime.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(route.title)
                        .font(.system(size: 15, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                    Text(route.subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .black, design: .default))
                        .foregroundColor(Theme.Colors.textPrimary)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(JourneyVisual.lime.opacity(0.1))
                        .clipShape(Capsule())
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
            }
            .padding(.horizontal, 13)
            .frame(minHeight: 68)
            .background(Theme.Colors.card)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(JourneyVisual.softBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(route.title). \(route.subtitle)")
        .accessibilityIdentifier("journey.tool.\(route.rawValue)")
    }
}

private struct JourneyPlanHeroCard: View {
    let completedCount: Int
    let totalCount: Int
    let nextAction: String
    let action: () -> Void

    private var normalizedTotal: Int { max(totalCount, 1) }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                Theme.Colors.card

                VStack(alignment: .leading, spacing: 9) {
                    Label("journey.tool.my_plan.title".localized, systemImage: "checklist.checked")
                        .font(.system(size: 25, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                        .symbolRenderingMode(.monochrome)

                    Text(totalCount > 0 ? "journey.directory.plan_hero.progress".localized(with: completedCount, totalCount) : "journey.directory.plan_hero.ready_to_setup".localized)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)

                    ProgressView(value: Double(completedCount), total: Double(normalizedTotal))
                        .tint(JourneyVisual.lime)
                        .frame(maxWidth: 170)

                    HStack(spacing: 12) {
                        Text("journey.directory.plan_hero.next_step".localized(with: nextAction))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        HStack(spacing: 8) {
                            Text(totalCount > 0 ? "common.continue".localized : "journey.directory.plan_hero.setup".localized)
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 12, weight: .bold, design: .default))
                        .foregroundColor(.black)
                        .padding(.horizontal, 14)
                        .frame(height: 38)
                        .background(JourneyVisual.lime)
                        .clipShape(Capsule())
                    }
                }
                .padding(16)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(JourneyVisual.softBorder, lineWidth: 1)
            )
            .shadow(color: JourneyVisual.lime.opacity(0.08), radius: 20, y: 8)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("journey.directory.plan_hero.accessibility".localized(with: completedCount, totalCount, nextAction))
    }
}

private struct JourneyToolCard: View {
    let route: JourneyToolRoute
    let width: CGFloat?
    let height: CGFloat
    let titleSize: CGFloat
    let action: () -> Void

    init(
        route: JourneyToolRoute,
        width: CGFloat? = nil,
        height: CGFloat = 168,
        titleSize: CGFloat = 16,
        action: @escaping () -> Void
    ) {
        self.route = route
        self.width = width
        self.height = height
        self.titleSize = titleSize
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                Theme.Colors.card

                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: route.icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Theme.Colors.textPrimary)
                    Text(route.title)
                        .font(.system(size: titleSize, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.86)
                    Text(route.subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(2)
                }
                .padding(13)
            }
            .frame(width: width)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(JourneyVisual.softBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(route.title). \(route.subtitle)")
        .accessibilityIdentifier("journey.tool.\(route.rawValue)")
    }
}

private struct JourneyNextActionCarousel: View {
    @Binding var selectedID: String?
    let routes: [JourneyToolRoute]
    let action: (JourneyToolRoute) -> Void

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(routes) { route in
                                JourneyNextActionCard(route: route) {
                                    action(route)
                                }
                                .frame(width: max(236, geometry.size.width - 86))
                                .id(route.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, 43, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                    .scrollPosition(id: $selectedID, anchor: .center)
                    .onAppear {
                        DispatchQueue.main.async {
                            selectedID = JourneyToolRoute.experts.id
                            proxy.scrollTo(JourneyToolRoute.experts.id, anchor: .center)
                        }
                    }
                }
            }
            .frame(height: 168)

            HStack(spacing: 6) {
                ForEach(routes) { route in
                    Capsule()
                        .fill(selectedID == route.id ? JourneyVisual.lime : Color.white.opacity(0.34))
                        .frame(width: selectedID == route.id ? 22 : 8, height: 5)
                        .animation(.easeInOut(duration: 0.2), value: selectedID)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

private struct JourneyNextActionCard: View {
    let route: JourneyToolRoute
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .bottomLeading) {
                Theme.Colors.card

                VStack(alignment: .leading, spacing: 7) {
                    Image(systemName: route.icon)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Theme.Colors.textPrimary)

                    Text(cardTitle)
                        .font(.system(size: 21, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)

                    Label(statusText, systemImage: statusIcon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(JourneyVisual.secondaryText)

                    HStack {
                        Text(buttonTitle)
                            .font(.system(size: 13, weight: .bold, design: .default))
                        Spacer()
                        Image(systemName: "arrow.right")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .background(JourneyVisual.lime)
                    .clipShape(Capsule())
                    .padding(.top, 2)
                }
                .padding(15)
            }
            .frame(height: 168)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(JourneyVisual.softBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(cardTitle). \(statusText). \(buttonTitle)")
    }

    private var cardTitle: String {
        switch route {
        case .experts: return "journey.directory.next_action.experts.title".localized
        case .appointments: return "journey.tool.appointments.title".localized
        case .moments: return "journey.tool.moments.title".localized
        default: return route.title
        }
    }

    private var statusText: String {
        switch route {
        case .experts: return "journey.directory.next_action.experts.status".localized
        case .appointments: return "journey.directory.next_action.appointments.status".localized
        case .moments: return "journey.directory.next_action.moments.status".localized
        default: return route.subtitle
        }
    }

    private var statusIcon: String {
        switch route {
        case .experts: return "checkmark.seal.fill"
        case .appointments: return "calendar"
        case .moments: return "bolt.fill"
        default: return route.icon
        }
    }

    private var buttonTitle: String {
        switch route {
        case .experts: return "journey.directory.next_action.experts.button".localized
        case .appointments: return "common.open".localized
        case .moments: return "journey.directory.next_action.moments.button".localized
        default: return "common.open".localized
        }
    }
}

private struct JourneyDigestStrip: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(Theme.Colors.textPrimary)

                VStack(alignment: .leading, spacing: 2) {
                    Text("journey.tool.digest.title".localized)
                        .font(.system(size: 14, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                    Text("journey.directory.digest.new_issue".localized)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Theme.Colors.textPrimary)
            }
            .padding(.horizontal, 16)
            .frame(height: 58)
            .background(Theme.Colors.card)
            .background(.ultraThinMaterial.opacity(0.42))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("journey.directory.digest.accessibility".localized)
    }
}

private struct JourneyWideToolCard: View {
    let route: JourneyToolRoute
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            JourneyGlassPanel(cornerRadius: 21) {
                HStack(spacing: 13) {
                    Image(systemName: route.icon)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(JourneyVisual.accentStrong)
                        .frame(width: 56, height: 56)
                        .background(JourneyVisual.softSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    VStack(alignment: .leading, spacing: 5) {
                        Text(route.title)
                            .font(.system(size: 16, weight: .bold, design: .default))
                            .foregroundColor(JourneyVisual.primaryText)
                        Text(route.subtitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                    }

                    Spacer()

                    Image(systemName: "arrow.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(Theme.Colors.textPrimary)
                }
                .padding(11)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct JourneyTaskRow: View {
    let task: FirstWeekChecklistService.TaskItem
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(task.isDone ? JourneyVisual.lime : .white.opacity(0.72))

                VStack(alignment: .leading, spacing: 4) {
                    Text(task.displayTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .strikethrough(task.isDone, color: .white.opacity(0.55))
                    Text(task.dueDate, style: .date)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(14)
            .background(.ultraThinMaterial.opacity(0.72))
            .background(Theme.Colors.card)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(JourneyVisual.softBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct JourneyMomentsView: View {
    let profile: UserProfile?

    var body: some View {
        ZStack {
            JourneyPhotoBackground(imageName: "swiss-moment-luzern", blurRadius: 3, darkness: 0.58)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    Text("journey.directory.moments.title".localized)
                        .font(.system(size: 28, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)

                    JourneyGlassPanel(cornerRadius: 28) {
                        MomentsHomeSection(profile: profile)
                            .padding(.vertical, 18)
                    }
                }
                .padding(20)
                .padding(.bottom, 40)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}
