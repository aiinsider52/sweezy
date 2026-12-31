import Combine
import SwiftUI

/// Light editorial home: wordmark, a small city picture, one bold headline, the next step,
/// then tools, fresh guides and the community as plain lists.
struct JourneyHomeView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @State private var showRoadmap = false
    @State private var showMyPlan = false
    @State private var showSubscription = false
    @State private var showDeadlines = false
    @State private var showTemplates = false
    @State private var showHolidays = false
    @State private var showCalculator = false
    @State private var showLetterExplainer = false
    @State private var showOfficeVisit = false
    @State private var showTaxes = false
    @State private var showHealthInsurance = false
    @State private var showServices = false
    @State private var showTrainer = false
    @State private var selectedGuide: Guide?
    @StateObject private var festiveMarkets = FestiveMarketsModel.shared
    @State private var selectedFestiveEvent: EventListing?
    @State private var showFestiveClosures = false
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
                    if !appContainer.firstWeekService.tasks.isEmpty {
                        progressRow
                            .padding(.top, 12)
                    }
                    nextStepCard
                        .padding(.top, 18)
                        .journeyEntrance(delay: 0.12)
                    ConfirmProfileDateCard(topPadding: 14)
                    UpcomingVisitRow()
                    letterCard
                        .padding(.top, 14)
                        .journeyEntrance(delay: 0.14)

                    TrainerHomeCard { showTrainer = true }
                        .padding(.top, 12)
                        .journeyEntrance(delay: 0.15)

                    if isFestive {
                        festiveSection
                            .padding(.top, 26)
                            .journeyEntrance(delay: 0.15)
                    }

                    EditorialSectionHeader(
                        title: "home.section.tools".localized,
                        actionTitle: "common.all".localized
                    ) {
                        NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: 1, section: .tools))
                    }
                    .padding(.top, 26)
                    toolsList
                        .journeyEntrance(delay: 0.16)

                    let guides = freshGuides
                    if !guides.isEmpty {
                        EditorialSectionHeader(
                            title: "home.section.guides".localized,
                            actionTitle: "common.all".localized
                        ) {
                            NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: 1, section: .guides))
                        }
                        .padding(.top, 26)
                        guidesList(guides)
                    }

                    if Sales.isOpen, !subscriptionManager.isPremium {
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
            .background(JourneyPageBackground(garland: false))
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
            .navigationDestination(isPresented: $showTemplates) {
                TemplatesView()
                    .environmentObject(appContainer)
            }
            .navigationDestination(isPresented: $showHolidays) {
                HolidaysView()
                    .environmentObject(appContainer)
            }
            .navigationDestination(isPresented: $showFestiveClosures) {
                FestiveClosuresView(country: selectedCountry, canton: selectedCountry == .switzerland ? appContainer.userProfile?.canton : nil)
            }
            .sheet(item: $selectedFestiveEvent) { event in
                EventDetailView(eventId: event.id, initialEvent: event)
                    .presentationDetents([.large])
            }
            .navigationDestination(isPresented: $showLetterExplainer) {
                LetterExplainerView()
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .navigationDestination(isPresented: $showTrainer) {
                TrainerHomeView()
                    .statusBarScrim()
                    .interactiveSwipeBackEnabled { showTrainer = false }
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .navigationDestination(isPresented: $showServices) {
                UsefulServicesView(country: selectedCountry)
                    .environmentObject(appContainer)
            }
            .navigationDestination(isPresented: $showTaxes) {
                TaxHelperView()
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .navigationDestination(isPresented: $showHealthInsurance) {
                HealthInsuranceView()
                    .environmentObject(appContainer)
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
            .onAppear {
                // The page stays alive behind the other tabs, where papers, visits and plans change.
                contentRevision += 1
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
            .task(id: selectedCountry) {
                guard isFestive else { return }
                await festiveMarkets.load(countryCode: selectedCountry.rawValue)
            }
            .onReceive(catalogChanges) { contentRevision += 1 }
            .onReceive(appContainer.firstWeekService.$tasks.dropFirst().receive(on: DispatchQueue.main)) { _ in contentRevision += 1 }
            .onReceive(NotificationCenter.default.publisher(for: .journeyTabReselected)) { note in
                guard note.object as? Int == 0 else { return }
                showMyPlan = false
                showRoadmap = false
                showDeadlines = false
                showTemplates = false
                showHolidays = false
                showFestiveClosures = false
                showLetterExplainer = false
                showOfficeVisit = false
                showTaxes = false
                showHealthInsurance = false
                showServices = false
                showTrainer = false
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
                FestiveCityPicture(name: CityArtwork.name("home"))
            }
            .cropped(to: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                if isFestive {
                    FestiveCountdownChip()
                        .padding(12)
                }
            }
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
        let total = appContainer.firstWeekService.tasks.count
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
        // Built once here: the list walks every plan step, appointment and paper.
        let deadlines = homeDeadlines
        let urgentCount = deadlines.filter { $0.urgency == .overdue || $0.urgency == .urgent }.count
        return VStack(alignment: .leading, spacing: 12) {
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
                        .fill(urgentCount > 0 ? JourneyVisual.coral : JourneyVisual.accentStrong)
                        .frame(width: 7, height: 7)
                    Text(planPulseSubtitle(urgentCount: urgentCount, next: deadlines.first))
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
        // The step on the card is a line of My plan, so that is where it can be ticked. With all of them done
        // the road map goes on; it describes life in Switzerland only.
        let opensRoadmap = appContainer.firstWeekService.nextDueTask == nil && selectedCountry == .switzerland
        if opensRoadmap { showRoadmap = true } else { showMyPlan = true }
        appContainer.telemetry.retention(
            .nextActionTapped,
            source: "journey_home",
            meta: ["destination": opensRoadmap ? "roadmap" : "my_plan"]
        )
    }

    // MARK: - Letter

    /// The paid feature people come for, as the one black card on the page.
    private var letterCard: some View {
        Button { showLetterExplainer = true } label: {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    if let left = letterUsesLeft {
                        Text("home.letter.free_left".localized(with: left).uppercased())
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.6)
                            .foregroundColor(.black)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(JourneyVisual.lime, in: Capsule())
                    }
                    Text("home.letter.card_title".localized)
                        .font(Editorial.display(22))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("home.letter.card_subtitle".localized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.68))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 54, height: 54)
                    .background(JourneyVisual.lime, in: Circle())
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
        .accessibilityIdentifier("home.letter")
    }

    // MARK: - Festive season

    /// Christmas markets near the user and what is closed over the holidays (1 Dec – 7 Jan only);
    /// the countdown sits on the home picture.
    private var festiveSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !festiveMarkets.markets.isEmpty {
                EditorialSectionHeader(
                    title: "festive.markets.title".localized,
                    actionTitle: "common.all".localized
                ) {
                    MarketModeRouter.opensEvents = true
                    NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: 3))
                }
                Text("\(FestiveSeason.marketsCount(festiveMarkets.total)) · \(selectedCountry.name) · \("festive.markets.details".localized)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(festiveMarkets.markets) { event in
                            Button { selectedFestiveEvent = event } label: {
                                FestiveMarketCard(event: event)
                            }
                            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                            .accessibilityIdentifier("home.festive.market")
                        }
                    }
                    .padding(.horizontal, Editorial.pagePadding)
                }
                .padding(.horizontal, -Editorial.pagePadding)
                .padding(.top, 12)
            }

            Button { showFestiveClosures = true } label: {
                EditorialRow(
                    icon: "calendar.badge.clock",
                    title: "festive.closures.home_title".localized,
                    subtitle: festiveClosuresSubtitle,
                    showsDivider: false
                )
            }
            .buttonStyle(.plain)
            .padding(.top, 14)
            .accessibilityIdentifier("home.festive.closures")
        }
    }

    /// "24 груд. — скорочений день, 25 груд. — вихідний": the next two rows for the user's country.
    private var festiveClosuresSubtitle: String {
        let language = AppLanguage.current
        let year = FestiveSeason.seasonStartYear(for: Date())
        let rows = FestiveClosures.upcoming(for: selectedCountry, canton: selectedCountry == .switzerland ? appContainer.userProfile?.canton : nil).prefix(2)
        guard !rows.isEmpty else { return "festive.closures.lead".localized }
        return rows.map { row in
            let date = row.date(seasonStartYear: year).formatted(.dateTime.day().month(.abbreviated).locale(language.locale))
            let status = language == .de ? row.status.title : row.status.title.lowercased(with: language.locale)
            return "\(date) — \(status)"
        }
        .joined(separator: ", ")
    }

    // MARK: - Tools

    private var toolsList: some View {
        VStack(spacing: 0) {
            Button { showOfficeVisit = true } label: {
                EditorialRow(
                    icon: "building.columns.fill",
                    title: "office.home.title".localized,
                    subtitle: "office.home.subtitle".localized
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.officeVisit")

            Button { showDeadlines = true } label: {
                EditorialRow(
                    icon: "clock.badge.exclamationmark",
                    title: "deadline.title".localized,
                    subtitle: deadlineSubtitle
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.deadlines")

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

            Button { showTaxes = true } label: {
                EditorialRow(
                    icon: "percent",
                    title: "tax.home.title".localized,
                    subtitle: "tax.home.subtitle".localized
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.tool.taxes")

            if selectedCountry == .switzerland {
                Button { showHealthInsurance = true } label: {
                    EditorialRow(
                        icon: "cross.case.fill",
                        title: "Krankenkasse",
                        subtitle: "kk.home.subtitle".localized
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("home.tool.healthInsurance")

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

            Button { showServices = true } label: {
                EditorialRow(
                    icon: "star.circle.fill",
                    title: "services.title".localized,
                    subtitle: "services.tool_subtitle".localized,
                    showsDivider: false
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("home.tool.services")

        }
    }

    // MARK: - Guides

    private func guidesList(_ guides: [Guide]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(guides.enumerated()), id: \.element.id) { index, guide in
                Button { selectedGuide = guide } label: {
                    guideRow(guide, showsDivider: index < guides.count - 1)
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
                        BundledPicture(name: SeasonalImage.assetName(guide.coverAsset, festiveDecor: festiveDecor), size: .thumbnail)
                    }
                    .cropped(to: RoundedRectangle(cornerRadius: 12, style: .continuous))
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

    // MARK: - Data

    /// Free letter explanations left, shown until the person has Plus.
    private var letterUsesLeft: Int? {
        guard !subscriptionManager.isPremium else { return nil }
        let left = subscriptionManager.freeUsesRemaining["letter_explain"] ?? 0
        return left > 0 ? left : nil
    }

    /// 1 December – 7 January, unless the festive look is off in Settings.
    private var isFestive: Bool { festiveDecor && FestiveSeason.isSeasonNow }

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
        let _ = contentRevision
        return appContainer.lifeAdmin.deadlines(
            profile: appContainer.userProfile,
            firstWeekTasks: appContainer.firstWeekService.tasks,
            appointments: appContainer.appointmentRepository.appointments
        )
    }

    private func planPulseSubtitle(urgentCount: Int, next: LifeDeadline?) -> String {
        if urgentCount > 0 { return "journey.home.urgent_actions".localized(with: urgentCount) }
        if let next { return "journey.home.next_deadline".localized(with: next.title) }
        return "journey.home.all_under_control".localized
    }
}
