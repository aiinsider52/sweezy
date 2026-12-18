import Combine
import SwiftUI

/// Light editorial home: wordmark, a small city picture, one bold headline, the next step,
/// then tools, fresh guides and the community as plain lists.
struct JourneyHomeView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @State private var showRoadmap = false
    @State private var showMyPlan = false
    @State private var showSubscription = false
    @State private var showCareerHub = false
    @State private var showDeadlines = false
    @State private var showPeople = false
    @State private var showTemplates = false
    @State private var showHolidays = false
    @State private var showCalculator = false
    @State private var showLetterExplainer = false
    @State private var showOfficeVisit = false
    @State private var selectedGuide: Guide?
    /// Bumped when guides or templates finish loading, so counts and lists refresh.
    @State private var contentRevision = 0

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    topBar
                        .journeyEntrance(delay: 0.02, distance: 8)
                    heroPicture
                        .padding(.top, 14)
                        .journeyEntrance(delay: 0.05)
                    headline
                        .padding(.top, 18)
                        .journeyEntrance(delay: 0.08)
                    progressRow
                        .padding(.top, 12)
                    nextStepCard
                        .padding(.top, 18)
                        .journeyEntrance(delay: 0.12)

                    EditorialSectionHeader(
                        title: "home.section.tools".localized,
                        actionTitle: "common.all".localized
                    ) {
                        NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: 1, section: .tools))
                    }
                    .padding(.top, 26)
                    toolsList
                        .journeyEntrance(delay: 0.16)

                    if !freshGuides.isEmpty {
                        EditorialSectionHeader(
                            title: "home.section.guides".localized,
                            actionTitle: "common.all".localized
                        ) {
                            NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: 1, section: .guides))
                        }
                        .padding(.top, 26)
                        guidesList
                    }

                    EditorialSectionHeader(title: "home.section.community".localized)
                        .padding(.top, 26)
                    communityList

                    if !subscriptionManager.isPremium {
                        SweezyPlusHomeCard(country: selectedCountry) {
                            showSubscription = true
                            APIClient.logPaywall(eventType: "cta_click", context: SubscriptionSource.home.rawValue)
                        }
                        .padding(.top, 28)
                    }
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.bottom, 126)
            }
            .background(JourneyVisual.pageBackground.ignoresSafeArea())
            .statusBarScrim()
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $showRoadmap) {
                MountainRoadmapView()
                    .environmentObject(appContainer)
            }
            .navigationDestination(isPresented: $showMyPlan) {
                MyPlanView()
                    .environmentObject(appContainer)
            }
            .navigationDestination(isPresented: $showDeadlines) {
                DeadlinesView()
                    .environmentObject(appContainer)
            }
            .navigationDestination(isPresented: $showCareerHub) {
                JobsView()
                    .environmentObject(appContainer)
            }
            .navigationDestination(isPresented: $showTemplates) {
                TemplatesView()
                    .environmentObject(appContainer)
            }
            .navigationDestination(isPresented: $showHolidays) {
                HolidaysView()
                    .environmentObject(appContainer)
            }
            .navigationDestination(isPresented: $showLetterExplainer) {
                LetterExplainerView()
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .navigationDestination(isPresented: $showOfficeVisit) {
                OfficeVisitView(country: selectedCountry)
                    .environmentObject(appContainer)
            }
            .navigationDestination(item: $selectedGuide) { guide in
                GuideDetailView(guide: guide)
                    .environmentObject(appContainer)
            }
            .sheet(isPresented: $showCalculator) {
                NavigationStack { BenefitsCalculatorView() }
                    .environmentObject(appContainer)
            }
            .fullScreenCover(isPresented: $showSubscription) {
                SubscriptionView(source: .home)
            }
            .fullScreenCover(isPresented: $showPeople) {
                FriendNetworkView(showsDismissButton: true)
                    .featureOnboarding(.people)
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .onAppear {
                appContainer.telemetry.retention(
                    .nextActionViewed,
                    source: "journey_home",
                    meta: ["title": nextStepTitle]
                )
                #if DEBUG
                if UserDefaults.standard.bool(forKey: "screenshotRoadmap") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        showRoadmap = true
                    }
                }
                #endif
            }
            .task {
                await subscriptionManager.load()
            }
            .onReceive(catalogChanges) { contentRevision += 1 }
            .onReceive(NotificationCenter.default.publisher(for: .journeyTabReselected)) { note in
                guard note.object as? Int == 0 else { return }
                showMyPlan = false
                showRoadmap = false
                showDeadlines = false
                showCareerHub = false
                showTemplates = false
                showHolidays = false
                showLetterExplainer = false
                showOfficeVisit = false
                selectedGuide = nil
            }
        }
        .accessibilityIdentifier("home.screen")
    }

    // MARK: - Header

    private var topBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Text("Sweezy")
                    .font(.system(size: 23, weight: .heavy))
                    .tracking(-0.6)
                    .foregroundColor(JourneyVisual.primaryText)
                Text(".")
                    .font(.system(size: 23, weight: .heavy))
                    .foregroundColor(.black)
                    .padding(.horizontal, 3)
                    .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Sweezy")
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            Button {
                NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: MainTabRouter.settingsTab))
            } label: {
                HStack(spacing: 6) {
                    Text(selectedCountry.flag)
                    Text(regionName)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundColor(JourneyVisual.primaryText)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
            }
            .buttonStyle(CardPressStyle())
            .accessibilityLabel("home.region.a11y".localized(with: regionName))
            .accessibilityIdentifier("home.region")

            Button {
                NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: MainTabRouter.settingsTab))
            } label: {
                Text(initials)
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundColor(.black)
                    .frame(width: 36, height: 36)
                    .background(JourneyVisual.lime, in: Circle())
            }
            .buttonStyle(CardPressStyle())
            .accessibilityLabel("home.profile.a11y".localized)
            .accessibilityIdentifier("home.profile")
        }
        .padding(.top, 6)
    }

    private var heroPicture: some View {
        Color.clear
            .frame(height: 168)
            .overlay {
                Image(CityArtwork.name("home"))
                    .resizable()
                    .scaledToFill()
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityHidden(true)
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\("journey.home.hero.line1".localized) \("journey.home.hero.line2".localized)".uppercased())
            LimeMark(text: selectedCountry.homeHeroName(languageIdentifier: appContainer.currentLocale.identifier).uppercased())
        }
        .font(Editorial.display(32))
        .tracking(-0.8)
        .foregroundColor(JourneyVisual.primaryText)
        .minimumScaleFactor(0.7)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var progressRow: some View {
        let total = max(7, appContainer.firstWeekService.tasks.count)
        let done = min(completedTasks, total)
        return HStack(spacing: 12) {
            Text("home.progress".localized(with: done, total))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize()
            EditorialProgressBar(value: Double(done) / Double(total))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("home.progress".localized(with: done, total))
    }

    // MARK: - Next step

    private var nextStepCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("home.next_step".localized.uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundColor(JourneyVisual.secondaryText)
                Text(nextStepTitle)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Circle()
                        .fill(urgentDeadlineCount > 0 ? JourneyVisual.coral : JourneyVisual.accentStrong)
                        .frame(width: 7, height: 7)
                    Text(planPulseSubtitle)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 10) {
                Button(action: continueNextStep) {
                    HStack(spacing: 8) {
                        Text("common.continue".localized)
                        Image(systemName: "arrow.right")
                    }
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Theme.Colors.card)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(JourneyVisual.primaryText, in: Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .accessibilityIdentifier("home.nextStep")

                Button { showMyPlan = true } label: {
                    Text("journey.home.whole_plan".localized)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(1)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 46)
                        .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityIdentifier("home.myPlan")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
    }

    private func continueNextStep() {
        if appContainer.firstWeekService.nextDueTask == nil {
            showRoadmap = true
        } else {
            NotificationCenter.default.post(
                name: .switchTab,
                object: SwitchTabPayload(tab: 1, section: .checklists)
            )
        }
        appContainer.telemetry.retention(
            .nextActionTapped,
            source: "journey_home",
            meta: ["destination": appContainer.firstWeekService.nextDueTask == nil ? "roadmap" : "tasks"]
        )
    }

    // MARK: - Tools

    private var toolsList: some View {
        VStack(spacing: 0) {
            Button { showLetterExplainer = true } label: {
                EditorialRow(
                    icon: "camera.viewfinder",
                    title: "home.letter.title".localized,
                    subtitle: "home.letter.subtitle".localized,
                    badge: letterUsesLeft.map { "home.letter.free_left".localized(with: $0).uppercased() }
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.letter")

            Button { showOfficeVisit = true } label: {
                EditorialRow(
                    icon: "building.columns.fill",
                    title: "office.home.title".localized,
                    subtitle: "office.home.subtitle".localized
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.officeVisit")

            Button { showTemplates = true } label: {
                EditorialRow(
                    icon: "envelope.fill",
                    title: "home.tool.letters".localized,
                    subtitle: "home.tool.letters.subtitle".localized(with: letterTemplateCount)
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.tool.letters")

            Button { showHolidays = true } label: {
                EditorialRow(
                    icon: "calendar",
                    title: "home.tool.holidays".localized(with: regionName),
                    subtitle: nextHolidaySubtitle
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.tool.holidays")

            if selectedCountry == .switzerland {
                Button { showCalculator = true } label: {
                    EditorialRow(
                        icon: "function",
                        title: "home.tool.calculator".localized,
                        subtitle: "home.tool.calculator.subtitle".localized
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.tool.calculator")
            }

            Button { showDeadlines = true } label: {
                EditorialRow(
                    icon: "clock.badge.exclamationmark",
                    title: "deadline.title".localized,
                    subtitle: deadlineSubtitle,
                    showsDivider: false
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.deadlines")
        }
    }

    // MARK: - Guides

    private var guidesList: some View {
        VStack(spacing: 0) {
            ForEach(Array(freshGuides.enumerated()), id: \.element.id) { index, guide in
                Button { selectedGuide = guide } label: {
                    guideRow(guide, showsDivider: index < freshGuides.count - 1)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.guide.\(index)")
            }
        }
    }

    private func guideRow(_ guide: Guide, showsDivider: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    EditorialKicker(text: guide.category.localizedName)
                    Text(guide.title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("home.guide.updated".localized(with: guide.lastUpdated.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: AppLanguage.current.rawValue)))))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
                Spacer(minLength: 8)
                Color.clear
                    .frame(width: 68, height: 68)
                    .overlay {
                        Image(guide.coverAsset)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
            if showsDivider {
                Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Community

    private var communityList: some View {
        VStack(spacing: 0) {
            Button {
                NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: 3))
            } label: {
                EditorialRow(icon: "ticket.fill", title: "home.community.events".localized, subtitle: "home.community.events.subtitle".localized)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.explore.market")

            Button {
                NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: 2))
            } label: {
                EditorialRow(icon: "map.fill", title: "journey.tab.map".localized, subtitle: "journey.home.explore.map".localized)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.explore.map")

            Button { showCareerHub = true } label: {
                EditorialRow(icon: "briefcase.fill", title: "journey.home.action.career".localized, subtitle: "home.community.jobs.subtitle".localized)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.quickAction.jobs")

            Button {
                NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: 1))
            } label: {
                EditorialRow(icon: "book.fill", title: "journey.tab.directory".localized, subtitle: "journey.home.explore.directory".localized)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.explore.directory")

            Button { showPeople = true } label: {
                EditorialRow(icon: "person.2.fill", title: "journey.tab.people".localized, subtitle: "journey.home.explore.people".localized, showsDivider: false)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.explore.people")
        }
    }

    // MARK: - Data

    /// Free letter explanations left, shown until the person has Plus.
    private var letterUsesLeft: Int? {
        guard !subscriptionManager.isPremium else { return nil }
        let left = subscriptionManager.freeUsesRemaining["letter_explain"] ?? 0
        return left > 0 ? left : nil
    }

    private var selectedCountry: ResidenceCountry {
        appContainer.userProfile?.country
            ?? ResidenceCountry(rawValue: APIClient.countryCode)
            ?? .switzerland
    }

    private var regionCode: String {
        appContainer.userProfile?.administrativeAreaCode ?? selectedCountry.defaultSubdivisionCode
    }

    private var regionName: String {
        CountryCatalog.subdivisions(for: selectedCountry).first { $0.code == regionCode }?.name
            ?? selectedCountry.name
    }

    private var initials: String {
        let name = lockManager.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let letters = name.split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "S" : String(letters).uppercased()
    }

    private var catalogChanges: AnyPublisher<Void, Never> {
        guard let service = appContainer.contentService as? ContentService else {
            return Empty().eraseToAnyPublisher()
        }
        // dropFirst: @Published replays its current value on subscribe.
        return service.$guides.dropFirst().map { _ in () }
            .merge(with: service.$templates.dropFirst().map { _ in () })
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    private var letterTemplateCount: Int {
        let _ = contentRevision
        return appContainer.contentService.getTemplatesForLocale(appContainer.currentLocale.identifier).count
    }

    private var nextHolidaySubtitle: String {
        guard let next = HolidayCatalog.next(country: selectedCountry, region: regionCode) else {
            return "home.tool.holidays.subtitle".localized
        }
        let date = next.day.formatted(.dateTime.day().month(.wide).locale(Locale(identifier: AppLanguage.current.rawValue)))
        return "home.tool.holidays.next".localized(with: next.displayName(languageCode: AppLanguage.current.rawValue), date)
    }

    private var deadlineSubtitle: String {
        let next = appContainer.lifeAdmin.expiryItems.first { $0.daysLeft >= 0 }
        return next.map { "\($0.title) · \($0.countdown)" } ?? "deadline.home.empty".localized
    }

    /// The three most recently updated guides in the user's language.
    private var freshGuides: [Guide] {
        let _ = contentRevision
        return Array(
            appContainer.contentService.getGuidesForLocale(appContainer.currentLocale.identifier)
                .sorted { $0.lastUpdated > $1.lastUpdated }
                .prefix(3)
        )
    }

    private var completedTasks: Int {
        appContainer.firstWeekService.tasks.filter(\.isDone).count
    }

    private var nextStepTitle: String {
        appContainer.firstWeekService.nextDueTask?.displayTitle ?? "journey.home.default_next_step".localized
    }

    private var homeDeadlines: [LifeDeadline] {
        appContainer.lifeAdmin.deadlines(
            profile: appContainer.userProfile,
            firstWeekTasks: appContainer.firstWeekService.tasks,
            appointments: appContainer.appointmentRepository.appointments
        )
    }

    private var urgentDeadlineCount: Int {
        homeDeadlines.filter { $0.urgency == .overdue || $0.urgency == .urgent }.count
    }

    private var planPulseSubtitle: String {
        if urgentDeadlineCount > 0 { return "journey.home.urgent_actions".localized(with: urgentDeadlineCount) }
        if let next = homeDeadlines.first { return "journey.home.next_deadline".localized(with: next.title) }
        return "journey.home.all_under_control".localized
    }
}
