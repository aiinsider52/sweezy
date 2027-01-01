import SwiftUI

/// Light editorial market: title and header actions, a small city picture, one bold headline,
/// a sticky mode switch, then calm photo cards and date-led event lists.
struct JourneyMarketplaceView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager

    @StateObject private var servicesVM = MarketTabData.current.services
    @StateObject private var itemsVM = MarketTabData.current.items
    @StateObject private var eventsVM = MarketTabData.current.events
    @StateObject private var festiveModel = FestiveMarketsModel.shared
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @StateObject private var businessVM = MarketTabData.current.businesses
    @StateObject private var calendarService = EventCalendarService()

    @State private var selectedMode: JourneyMarketMode = .services
    @State private var selectedListing: ServiceListing?
    @State private var selectedEvent: EventListing?
    @State private var showCreateListing = false
    @State private var showCreateItem = false
    @State private var showCreateEvent = false
    @State private var showAuth = false
    @State private var pendingCreate = false
    @State private var calendarMessage: String?
    /// Events added to the calendar in this session; their button turns into a lime check.
    @State private var calendarAdded: Set<String> = []
    @State private var showInbox = false
    @State private var fullList: MarketFullList?
    @State private var showSaved = false
    @State private var pendingInbox = false
    @State private var selectedBusiness: BusinessPageTarget?
    @State private var showOwnerHub = false
    @State private var pendingOwnerHub = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { scrollProxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        VStack(alignment: .leading, spacing: 0) {
                            topBar
                                .journeyEntrance(delay: 0.02, distance: 8)
                            heroPicture
                                .padding(.top, 14)
                                .journeyEntrance(delay: 0.05)
                            headline
                                .padding(.top, 18)
                                .journeyEntrance(delay: 0.08)
                        }
                        .padding(.horizontal, Editorial.pagePadding)
                        .padding(.bottom, 8)
                        // A container element, so the screen identifier below has something to land on.
                        .accessibilityElement(children: .contain)

                        Section {
                            VStack(alignment: .leading, spacing: 0) {
                                MarketSearchField(text: searchBinding, prompt: searchPrompt)
                                    .padding(.top, 4)
                                    .journeyEntrance(delay: 0.12, distance: 8)
                                if hasFilters {
                                    filters
                                        .padding(.top, 12)
                                        .journeyEntrance(delay: 0.14, distance: 8)
                                }
                                marketContent
                                    .id(selectedMode)
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                                    .padding(.top, 22)
                                    .journeyEntrance(delay: 0.16)
                            }
                            .padding(.horizontal, Editorial.pagePadding)
                            .padding(.bottom, 132)
                        } header: {
                            // Sticky, so switching between services, businesses, items and events is always one tap away.
                            MarketModeSelector(selection: $selectedMode)
                                .padding(.horizontal, Editorial.pagePadding)
                                .padding(.vertical, 10)
                                .background(JourneyVisual.pageBackground)
                                .journeyEntrance(delay: 0.10, distance: 8)
                        }
                    }
                }
                #if DEBUG
                // Screenshot automation: `-screenshotMarketScroll market.feature|market.popular|market.groups|market.ideas`.
                .task {
                    guard let anchor = UserDefaults.standard.string(forKey: "screenshotMarketScroll") else { return }
                    // Retried: listings may still be loading the first time.
                    for _ in 0..<3 {
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        scrollProxy.scrollTo(anchor, anchor: .top)
                    }
                }
                #endif
            }
            .background(JourneyPageBackground(garland: false))
            .statusBarScrim()
            .refreshable {
                await refreshSelectedMode()
            }
            .modifier(MarketPages(
                fullList: $fullList, showsSaved: $showSaved, services: servicesVM, items: itemsVM, events: eventsVM
            ))
            .tint(JourneyVisual.accentText)
            .navigationBarHidden(true)
            .fullScreenCover(item: $selectedListing) { listing in
                ListingDetailView(listingId: listing.id, initialListing: listing)
            }
            .sheet(item: $selectedEvent) { event in
                EventDetailView(eventId: event.id, initialEvent: event)
                    .presentationDetents([.large])
            }
            .sheet(isPresented: $showCreateListing) {
                CreateListingView(onCreated: { Task { await servicesVM.refresh() } })
            }
            .sheet(isPresented: $showCreateItem) {
                CreateListingView(listingType: .item, onCreated: { Task { await itemsVM.refresh() } })
            }
            .sheet(isPresented: $showCreateEvent) {
                CreateEventView(onCreated: { Task { await eventsVM.refresh() } })
            }
            .sheet(isPresented: $showAuth) {
                AuthEntryView(showsCloseButton: true) { showAuth = false }
                    .environment(\.locale, appContainer.currentLocale)
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .fullScreenCover(isPresented: $showInbox) {
                ChatInboxView()
                    .environmentObject(appContainer)
            }
            .fullScreenCover(item: $selectedBusiness) { target in
                BusinessPageView(businessID: target.id)
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .fullScreenCover(isPresented: $showOwnerHub, onDismiss: { Task { await businessVM.load() } }) {
                MarketplaceProDashboardView(dashboard: nil, listings: servicesVM.listings.filter { $0.authorID != nil && $0.authorID == KeychainStore.get("user_id") }) { _ in }
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .alert("journey.marketplace.calendar".localized, isPresented: Binding(
                get: { calendarMessage != nil },
                set: { if !$0 { calendarMessage = nil } }
            )) {
                Button("common.ok".localized) { calendarMessage = nil }
            } message: {
                Text(calendarMessage ?? "")
            }
            .task {
                await loadSelectedMode()
                if sessionManager.isAuthenticated { await appContainer.chatStore.start() }
            }
            .task(id: selectedMode) {
                guard selectedMode == .events, festiveDecor, FestiveSeason.isSeasonNow else { return }
                await festiveModel.load(countryCode: APIClient.countryCode)
            }
            .onAppear {
                // "All" under the Christmas markets on the home screen opens the events list.
                openRequestedEvents()
                #if DEBUG
                if let raw = UserDefaults.standard.string(forKey: "screenshotMarketMode"),
                   let mode = JourneyMarketMode(rawValue: raw) {
                    selectedMode = mode
                    loadSelectedModeIfNeeded()
                }
                #endif
            }
            .onReceive(NotificationCenter.default.publisher(for: .marketEventsRequested)) { _ in
                openRequestedEvents()
            }
            .onChange(of: sessionManager.isAuthenticated) { _, authenticated in
                guard authenticated else {
                    let wasCreating = showCreateListing || showCreateItem || showCreateEvent
                    if wasCreating {
                        pendingCreate = true
                        showCreateListing = false
                        showCreateItem = false
                        showCreateEvent = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 250_000_000)
                            showAuth = true
                        }
                    }
                    return
                }
                if pendingCreate {
                    pendingCreate = false
                    showAuth = false
                    presentCreateFlow()
                } else if pendingInbox {
                    pendingInbox = false
                    showAuth = false
                    showInbox = true
                } else if pendingOwnerHub {
                    pendingOwnerHub = false
                    showAuth = false
                    showOwnerHub = true
                }
            }
            .onChange(of: selectedMode) { _, _ in
                loadSelectedModeIfNeeded()
            }
            .onChange(of: businessVM.query.search) { _, _ in
                businessVM.searchChanged()
            }
            #if DEBUG
            .onChange(of: servicesVM.listings) { _, listings in
                guard ProcessInfo.processInfo.arguments.contains("--screenshot-open-first-listing"),
                      selectedListing == nil,
                      let first = listings.first else { return }
                selectedListing = first
            }
            // Layout check for the events list while production has none: `--market-sample-events`.
            .onChange(of: eventsVM.isLoading) { _, loading in
                guard !loading, MarketDebugSamples.isEnabled, eventsVM.events.isEmpty else { return }
                eventsVM.events = MarketDebugSamples.events()
            }
            #endif
        }
        .featureOnboarding(.marketplace)
        .accessibilityIdentifier("marketplace.screen")
    }

    // MARK: - Header

    private var topBar: some View {
        HStack(spacing: 10) {
            Text("journey.tab.marketplace".localized)
                .font(.system(size: 23, weight: .heavy))
                .tracking(-0.6)
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            Button { showSaved = true } label: {
                Image(systemName: "heart")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 44, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CardPressStyle())
            .accessibilityLabel("market.saved.title".localized)
            .accessibilityIdentifier("marketplace.saved")

            MyVisitsButton()

            Button {
                guard sessionManager.isAuthenticated else {
                    pendingInbox = true
                    showAuth = true
                    return
                }
                showInbox = true
            } label: {
                ChatMark(unread: appContainer.chatStore.unreadCount)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CardPressStyle())
            .accessibilityLabel("chat.accessibility.inbox".localized(with: appContainer.chatStore.unreadCount))
            .accessibilityIdentifier("marketplace.chats")

            Button(action: handleCreateTap) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 44, height: 44)
                    .background(JourneyVisual.lime, in: Circle())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .medium))
            .accessibilityLabel(createAccessibilityLabel)
            .accessibilityIdentifier("marketplace.create")
        }
        .padding(.top, 6)
    }

    private var heroPicture: some View {
        let scene: String
        switch selectedMode {
        case .businesses: scene = CityArtwork.name("business")
        case .events: scene = "story-events"
        case .services, .items: scene = CityArtwork.name("market")
        }
        return Color.clear
            // On a wide screen a low strip cuts the heads off.
            .frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 280 : 150)
            .overlay {
                FestiveCityPicture(name: scene)
                    .id(scene)
                    .transition(.opacity)
            }
            .cropped(to: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: scene)
            .accessibilityHidden(true)
    }

    /// "ПОРУЧ Є ЛЮДИ, / [ЯКІ ДОПОМОЖУТЬ]": the last line of the per-mode headline gets the lime marker.
    private var headline: some View {
        let lines = headlineText.components(separatedBy: "\n")
        return VStack(alignment: .leading, spacing: 2) {
            if lines.count > 1 {
                Text(lines.dropLast().joined(separator: " ").uppercased())
            }
            LimeMark(text: (lines.last ?? "").uppercased())
        }
        .font(Editorial.display(30))
        .tracking(-0.8)
        .foregroundColor(JourneyVisual.primaryText)
        .minimumScaleFactor(0.7)
        .lineLimit(1)
        .id(selectedMode)
        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity))
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: selectedMode)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Filters

    private var hasFilters: Bool { selectedMode != .businesses }

    @ViewBuilder
    private var filters: some View {
        switch selectedMode {
        case .services:
            chipRail {
                ForEach(discoveryServiceFilters) { filter in
                    MarketFilterChip(
                        title: filter.title,
                        icon: filter.icon,
                        tint: filter.category?.swatch.ink,
                        selected: servicesVM.selectedCategory == filter.category
                    ) {
                        servicesVM.selectedCategory = filter.category
                        Task { await servicesVM.applyFilters() }
                    }
                }
            }
        case .items:
            chipRail {
                MarketFilterChip(title: "common.all".localized, icon: nil, selected: itemsVM.selectedItemCategory == nil) {
                    itemsVM.selectedItemCategory = nil
                    Task { await itemsVM.applyFilters() }
                }
                ForEach(itemFilters, id: \.0) { category, title in
                    MarketFilterChip(title: title, icon: category.icon, tint: category.swatch.ink, selected: itemsVM.selectedItemCategory == category) {
                        itemsVM.selectedItemCategory = category
                        Task { await itemsVM.applyFilters() }
                    }
                }
            }
        case .businesses:
            EmptyView()
        case .events:
            chipRail {
                MarketFilterChip(title: "common.all".localized, icon: nil, selected: eventsVM.selectedCategory == nil) {
                    eventsVM.selectedCategory = nil
                    Task { await eventsVM.applyFilters() }
                }
                MarketFilterChip(title: "events.free_only".localized, icon: "gift", tint: JourneyVisual.accentText, selected: eventsVM.freeOnly) {
                    eventsVM.freeOnly.toggle()
                    Task { await eventsVM.applyFilters() }
                }
                .accessibilityIdentifier("events.filter.free")
                ForEach(eventFilters, id: \.0) { category, title in
                    MarketFilterChip(title: title, icon: category.icon, tint: category.swatch.ink, selected: eventsVM.selectedCategory == category) {
                        eventsVM.selectedCategory = category
                        Task { await eventsVM.applyFilters() }
                    }
                }
            }
        }
    }

    /// Chips start on the page margin but scroll out to the screen edge.
    private func chipRail<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content() }
        }
        .scrollClipDisabled()
    }

    // MARK: - Content

    @ViewBuilder
    private var marketContent: some View {
        switch selectedMode {
        case .services: servicesContent
        case .businesses:
            BusinessDirectoryContent(
                model: businessVM,
                openBusiness: { selectedBusiness = BusinessPageTarget(id: $0) },
                openOwnerHub: openOwnerHub
            )
        case .items: itemsContent
        case .events: eventsContent
        }
    }

    private var servicesContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if servicesVM.isFirstLoad {
                MarketLoadingView(title: "journey.marketplace.services.loading".localized)
            } else if servicesVM.isUnavailable {
                MarketUnavailableCard { Task { await servicesVM.refresh() } }
            } else if servicesVM.filteredListings.isEmpty, servicesVM.isSearching || servicesVM.isFiltered {
                MarketNothingFoundCard(reset: resetServices)
            } else if servicesVM.filteredListings.isEmpty {
                MarketEmptyCard(
                    icon: "person.2.badge.plus",
                    title: "journey.marketplace.services.empty_title".localized,
                    subtitle: "journey.marketplace.services.empty_subtitle".localized,
                    actionTitle: "journey.marketplace.services.add_action".localized,
                    spot: .noResults,
                    action: handleCreateTap
                )
            } else {
                MarketOfflineNote(text: servicesVM.staleText)
                if let featuredService {
                    MarketServiceFeatureCard(
                        listing: featuredService,
                        isSaved: appContainer.savedItems.isListingSaved(featuredService.id),
                        openAction: { selectedListing = featuredService },
                        saveAction: { appContainer.savedItems.toggleListing(featuredService) }
                    )
                    .id("market.feature")
                }

                sectionHeader(
                    "journey.marketplace.popular_nearby".localized,
                    count: servicesVM.count,
                    follow: MarketFollowToggle(
                        category: servicesVM.selectedCategory?.rawValue,
                        categoryTitle: servicesVM.selectedCategory.flatMap { selected in
                            discoveryServiceFilters.first { $0.category == selected }?.title
                        },
                        requireSignIn: { showAuth = true },
                        compact: true
                    )
                )
                .padding(.top, 32)
                .id("market.popular")

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)],
                    alignment: .leading,
                    spacing: 24
                ) {
                    ForEach(remainingServices.prefix(8)) { listing in
                        MarketServiceCard(
                            listing: listing,
                            isSaved: appContainer.savedItems.isListingSaved(listing.id),
                            openAction: { selectedListing = listing },
                            saveAction: { appContainer.savedItems.toggleListing(listing) }
                        )
                    }
                }
                .padding(.top, 14)

                MarketShowAllButton(count: servicesVM.count) { fullList = .listings(copy(of: servicesVM)) }
                    .accessibilityIdentifier("marketplace.all.services")
            }
        }
    }

    private var itemsContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if itemsVM.isFirstLoad {
                MarketLoadingView(title: "journey.marketplace.items.loading".localized)
            } else if itemsVM.isUnavailable {
                MarketUnavailableCard { Task { await itemsVM.refresh() } }
            } else if itemsVM.filteredListings.isEmpty, itemsVM.isSearching || itemsVM.isFiltered {
                MarketNothingFoundCard(reset: resetItems)
            } else if let featuredItem {
                MarketOfflineNote(text: itemsVM.staleText)
                MarketServiceFeatureCard(
                    listing: featuredItem,
                    isSaved: appContainer.savedItems.isListingSaved(featuredItem.id),
                    openAction: { selectedListing = featuredItem },
                    saveAction: { appContainer.savedItems.toggleListing(featuredItem) }
                )

                sectionHeader(
                    "journey.marketplace.more_nearby".localized,
                    count: itemsVM.count,
                    follow: MarketFollowToggle(
                        category: itemsVM.selectedItemCategory?.rawValue,
                        categoryTitle: itemsVM.selectedItemCategory.flatMap { selected in
                            itemFilters.first { $0.0 == selected }?.1
                        },
                        requireSignIn: { showAuth = true },
                        compact: true
                    )
                )
                .padding(.top, 32)
                .id("market.popular")

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)],
                    alignment: .leading,
                    spacing: 24
                ) {
                    ForEach(remainingItems.prefix(8)) { listing in
                        MarketServiceCard(
                            listing: listing,
                            isSaved: appContainer.savedItems.isListingSaved(listing.id),
                            openAction: { selectedListing = listing },
                            saveAction: { appContainer.savedItems.toggleListing(listing) }
                        )
                    }
                }
                .padding(.top, 14)

                MarketShowAllButton(count: itemsVM.count) { fullList = .listings(copy(of: itemsVM)) }
                    .accessibilityIdentifier("marketplace.all.items")
            } else {
                MarketEmptyCard(
                    icon: "shippingbox.fill",
                    title: "journey.marketplace.items.empty_title".localized,
                    subtitle: "journey.marketplace.items.empty_subtitle".localized,
                    actionTitle: "journey.marketplace.items.add_action".localized,
                    story: "housing",
                    action: handleCreateTap
                )
            }
        }
    }

    /// 1 December – 7 January, with no search or filter on: the "holidays nearby" collection leads the list.
    private var showsFestiveCollection: Bool {
        festiveDecor && FestiveSeason.isSeasonNow
            && eventsVM.searchText.isEmpty && eventsVM.selectedCategory == nil && !eventsVM.freeOnly
            && !FestiveEventsCollection.festiveEvents(festiveModel.events).isEmpty
    }

    private var festiveCanton: String? {
        guard APIClient.countryCode == "CH" else { return nil }
        return appContainer.userProfile?.canton.rawValue
    }

    private var eventsContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsFestiveCollection {
                FestiveEventsCollection(events: festiveModel.events, canton: festiveCanton) { event in
                    selectedEvent = event
                }
                .padding(.bottom, 30)
                .id("market.festive")
            }
            if eventsVM.isFirstLoad {
                MarketLoadingView(title: "journey.marketplace.events.loading".localized)
            } else if eventsVM.isUnavailable {
                MarketUnavailableCard { Task { await eventsVM.refresh() } }
            } else if eventsVM.filteredEvents.isEmpty, eventsVM.isSearching {
                MarketNothingFoundCard(reset: resetEvents)
            } else if let featuredEvent {
                MarketOfflineNote(text: eventsVM.staleText)

                MarketEventFeatureCard(
                    event: featuredEvent,
                    isSaved: appContainer.savedItems.isEventSaved(featuredEvent.id),
                    isInCalendar: calendarAdded.contains(featuredEvent.id),
                    open: { selectedEvent = featuredEvent },
                    save: { appContainer.savedItems.toggleEvent(featuredEvent) },
                    addToCalendar: {
                        Task { await addToCalendar(featuredEvent) }
                    }
                )
                .id("market.feature")

                ForEach(Array(eventGroups.enumerated()), id: \.element.id) { groupIndex, group in
                    sectionHeader(group.title)
                        .padding(.top, 32)
                        .padding(.bottom, 2)
                        .id(groupIndex == 0 ? "market.groups" : "market.group.\(group.id)")

                    ForEach(Array(group.events.enumerated()), id: \.element.id) { index, event in
                        MarketEventRow(
                            event: event,
                            isSaved: appContainer.savedItems.isEventSaved(event.id),
                            showsDivider: index < group.events.count - 1,
                            open: { selectedEvent = event },
                            save: { appContainer.savedItems.toggleEvent(event) }
                        )
                    }
                }

                MarketShowAllButton(count: eventsVM.count) {
                    let model = EventsViewModel(
                        initialCategory: eventsVM.selectedCategory, initialCanton: eventsVM.selectedCanton, freeOnly: eventsVM.freeOnly
                    )
                    model.searchText = eventsVM.searchText
                    fullList = .events(model)
                }
                .accessibilityIdentifier("marketplace.all.events")
            } else {
                MarketEventsEmptyState(isFiltered: eventsVM.isFiltered, create: handleCreateTap, resetFilters: resetEvents)
            }
        }
    }

    /// The full list starts with the filters and words of the section, and changing them there changes nothing here.
    private func copy(of model: MarketplaceViewModel) -> MarketplaceViewModel {
        let copy = MarketplaceViewModel(
            listingType: model.listingType,
            initialCategory: model.selectedCategory,
            initialItemCategory: model.selectedItemCategory,
            initialCanton: model.selectedCanton
        )
        copy.searchText = model.searchText
        return copy
    }

    private func resetServices() {
        servicesVM.selectedCategory = nil
        servicesVM.searchText = ""
        Task { await servicesVM.refresh() }
    }

    private func resetItems() {
        itemsVM.selectedItemCategory = nil
        itemsVM.searchText = ""
        Task { await itemsVM.refresh() }
    }

    private func resetEvents() {
        eventsVM.selectedCategory = nil
        eventsVM.freeOnly = false
        eventsVM.searchText = ""
        Task { await eventsVM.refresh() }
    }

    /// "ПОПУЛЯРНЕ ПОРУЧ  6 ............ [Стежити]" — same voice as the home section headers.
    private func sectionHeader(_ title: String, count: Int? = nil, follow: MarketFollowToggle? = nil) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 15, weight: .black))
                .tracking(0.6)
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityAddTraits(.isHeader)
            if let count, count > 0 {
                Text("\(count)")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                    .foregroundColor(JourneyVisual.secondaryText)
                    .contentTransition(.numericText(value: Double(count)))
                    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: count)
            }
            Spacer(minLength: 8)
            if let follow { follow }
        }
    }

    // MARK: - Data

    private var featuredService: ServiceListing? {
        servicesVM.filteredListings.sorted { lhs, rhs in
            if lhs.isVerified != rhs.isVerified { return lhs.isVerified }
            if lhs.isExpert != rhs.isExpert { return lhs.isExpert }
            return lhs.viewCount > rhs.viewCount
        }.first
    }

    private var remainingServices: [ServiceListing] {
        guard let id = featuredService?.id else { return servicesVM.filteredListings }
        return servicesVM.filteredListings.filter { $0.id != id }
    }

    private var featuredItem: ServiceListing? {
        itemsVM.filteredListings.sorted { lhs, rhs in
            if lhs.isVerified != rhs.isVerified { return lhs.isVerified }
            return (lhs.updatedAt ?? lhs.createdAt ?? .distantPast) > (rhs.updatedAt ?? rhs.createdAt ?? .distantPast)
        }.first
    }

    private var remainingItems: [ServiceListing] {
        guard let id = featuredItem?.id else { return itemsVM.filteredListings }
        return itemsVM.filteredListings.filter { $0.id != id }
    }

    private var featuredEvent: EventListing? { eventsVM.filteredEvents.first }

    private var remainingEvents: [EventListing] {
        guard let id = featuredEvent?.id else { return eventsVM.filteredEvents }
        return eventsVM.filteredEvents.filter { $0.id != id }
    }

    /// The rest of the list split into this calendar week and later, keeping the server order
    /// (promoted first, then by date) inside each group.
    private var eventGroups: [MarketEventGroup] {
        let calendar = Calendar.current
        let now = Date()
        var thisWeek: [EventListing] = []
        var later: [EventListing] = []
        for event in remainingEvents.prefix(6) {
            if let start = event.leafDate(now: now), calendar.isDate(start, equalTo: now, toGranularity: .weekOfYear) {
                thisWeek.append(event)
            } else {
                later.append(event)
            }
        }
        return [
            MarketEventGroup(id: "this_week", title: "market.events.this_week".localized, events: thisWeek),
            MarketEventGroup(id: "later", title: "market.events.later".localized, events: later)
        ].filter { !$0.events.isEmpty }
    }

    private var searchBinding: Binding<String> {
        switch selectedMode {
        case .services: return $servicesVM.searchText
        case .businesses: return $businessVM.query.search
        case .items: return $itemsVM.searchText
        case .events: return $eventsVM.searchText
        }
    }

    private var searchPrompt: String {
        switch selectedMode {
        case .services: return "journey.marketplace.search.services".localized
        case .businesses: return "business.directory.search".localized
        case .items: return "journey.marketplace.search.items".localized
        case .events: return "events.search".localized
        }
    }

    private var headlineText: String {
        switch selectedMode {
        case .services: return "market.headline.services".localized
        case .businesses: return "market.headline.businesses".localized
        case .items: return "market.headline.items".localized
        case .events: return "market.headline.events".localized
        }
    }

    private var createAccessibilityLabel: String {
        switch selectedMode {
        case .services: return "journey.marketplace.services.add_action".localized
        case .businesses: return "business.invite.cta".localized
        case .items: return "journey.marketplace.items.add_action".localized
        case .events: return "journey.marketplace.events.add_action".localized
        }
    }

    private var discoveryServiceFilters: [DiscoveryServiceFilter] {
        [
            DiscoveryServiceFilter(category: nil, title: "journey.marketplace.all_services".localized, icon: "square.grid.2x2.fill"),
            DiscoveryServiceFilter(category: .moving, title: "marketplace.category.moving".localized, icon: "house.fill"),
            DiscoveryServiceFilter(category: .documents, title: "marketplace.category.documents".localized, icon: "doc.text.fill"),
            DiscoveryServiceFilter(category: .beauty, title: "marketplace.category.beauty".localized, icon: "sparkles"),
            DiscoveryServiceFilter(category: .it, title: "marketplace.category.it".localized, icon: "laptopcomputer")
        ]
    }
    private let itemFilters: [(ItemCategory, String)] = [
        (.furniture, "journey.marketplace.filter.furniture".localized),
        (.electronics, "journey.marketplace.filter.electronics".localized),
        (.kids, "journey.marketplace.filter.kids".localized),
        (.free, "journey.marketplace.filter.free".localized)
    ]
    private let eventFilters: [(EventCategory, String)] = [
        (.community, "events.category.community".localized),
        (.education, "events.category.education".localized),
        (.kids, "journey.marketplace.filter.kids".localized),
        (.culture, "events.category.culture".localized)
    ]

    // MARK: - Actions

    private func handleCreateTap() {
        guard sessionManager.isAuthenticated else {
            pendingCreate = true
            showAuth = true
            return
        }
        presentCreateFlow()
    }

    private func openOwnerHub() {
        guard sessionManager.isAuthenticated else {
            pendingOwnerHub = true
            showAuth = true
            return
        }
        showOwnerHub = true
    }

    private func presentCreateFlow() {
        switch selectedMode {
        case .services: showCreateListing = true
        case .businesses: showOwnerHub = true
        case .items: showCreateItem = true
        case .events: showCreateEvent = true
        }
    }

    private func openRequestedEvents() {
        guard MarketModeRouter.opensEvents else { return }
        MarketModeRouter.opensEvents = false
        selectedMode = .events
        loadSelectedModeIfNeeded()
    }

    private func loadSelectedModeIfNeeded() {
        Task {
            await loadSelectedMode()
        }
    }

    private func loadSelectedMode() async {
        switch selectedMode {
        case .services where servicesVM.listings.isEmpty || MarketTabData.isOld(servicesVM.loadedAt): await servicesVM.loadListings(refresh: true)
        case .businesses where MarketTabData.isOld(businessVM.loadedAt): await businessVM.load()
        case .items where itemsVM.listings.isEmpty || MarketTabData.isOld(itemsVM.loadedAt): await itemsVM.loadListings(refresh: true)
        case .events where eventsVM.events.isEmpty || MarketTabData.isOld(eventsVM.loadedAt): await eventsVM.loadEvents(refresh: true)
        default: break
        }
    }

    private func refreshSelectedMode() async {
        switch selectedMode {
        case .services: await servicesVM.refresh()
        case .businesses: await businessVM.load()
        case .items: await itemsVM.refresh()
        case .events: await eventsVM.refresh()
        }
    }

    @MainActor
    private func addToCalendar(_ event: EventListing) async {
        do {
            try await calendarService.add(event)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                _ = calendarAdded.insert(event.id)
            }
        } catch {
            calendarMessage = error.localizedDescription
        }
    }
}

private enum JourneyMarketMode: String, CaseIterable, Identifiable {
    case services
    case businesses
    case items
    case events

    var id: String { rawValue }
    var title: String {
        switch self {
        case .services: return "journey.marketplace.mode.services".localized
        case .businesses: return "journey.marketplace.mode.businesses".localized
        case .items: return "journey.marketplace.mode.items".localized
        case .events: return "journey.marketplace.mode.events".localized
        }
    }
}

/// Quiet track with an ink pill under the selected mode; every cell is tappable edge to edge.
private struct MarketModeSelector: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: JourneyMarketMode
    @Namespace private var selectionNamespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(JourneyMarketMode.allCases) { mode in
                let isSelected = selection == mode
                Button {
                    guard selection != mode else { return }
                    withAnimation(reduceMotion ? nil : Theme.Animation.selection) {
                        selection = mode
                    }
                } label: {
                    Text(mode.title)
                        .font(.system(size: 14, weight: isSelected ? .bold : .semibold))
                        .foregroundStyle(isSelected ? JourneyVisual.pageBackground : JourneyVisual.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(JourneyVisual.primaryText)
                                    .matchedGeometryEffect(id: "market-mode", in: selectionNamespace)
                            }
                        }
                        // Full cell must be tappable — not only the text glyphs.
                        .contentShape(Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("marketplace.mode.\(mode.rawValue)")
            }
        }
        .padding(3)
        .background(JourneyVisual.softSurface, in: Capsule())
        .compositingGroup()
    }
}

struct MarketSearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
            TextField(
                "",
                text: $text,
                prompt: Text(prompt).foregroundColor(JourneyVisual.secondaryText)
            )
                .foregroundColor(JourneyVisual.primaryText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(JourneyVisual.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, -12)
                .accessibilityLabel("journey.marketplace.clear_search".localized)
            }
        }
        .font(.system(size: 16, weight: .regular))
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(JourneyVisual.softSurface, in: Capsule())
    }
}

/// White capsule with a hairline; the selected one turns to ink.
struct MarketFilterChip: View {
    let title: String
    let icon: String?
    var tint: Color?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            MarketChipLabel(title: title, icon: icon, tint: tint, selected: selected)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MarketChipLabel: View {
    let title: String
    let icon: String?
    var tint: Color?
    let selected: Bool
    /// The chip opens a menu.
    var isMenu = false

    var body: some View {
        HStack(spacing: 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(selected ? JourneyVisual.pageBackground : (tint ?? JourneyVisual.secondaryText))
            }
            Text(title)
                .lineLimit(1)
            if isMenu {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .accessibilityHidden(true)
            }
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundColor(selected ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(selected ? JourneyVisual.primaryText : Theme.Colors.card, in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.18), value: selected)
    }
}

private struct DiscoveryServiceFilter: Identifiable {
    let category: ServiceCategory?
    let title: String
    let icon: String

    var id: String { category?.rawValue ?? "all" }
}

private struct MarketEventGroup: Identifiable {
    let id: String
    let title: String
    let events: [EventListing]
}


// MARK: - Service cards

/// Heart on a photo: a small white disc inside a full 44 pt hit area.
private struct MarketSaveButton: View {
    let isSaved: Bool
    /// Plain heart for list rows, white disc for photos.
    var onPhoto = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: isSaved ? "heart.fill" : "heart")
                .font(.system(size: onPhoto ? 14 : 17, weight: .bold))
                .foregroundStyle(onPhoto ? (isSaved ? Color.black : JourneyVisual.primaryText) : (isSaved ? JourneyVisual.accentStrong : JourneyVisual.secondaryText))
                .frame(width: 34, height: 34)
                .background {
                    if onPhoto {
                        Circle()
                            .fill(isSaved ? JourneyVisual.lime : Theme.Colors.card.opacity(0.95))
                            .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
                    }
                }
                .symbolEffect(.bounce, value: isSaved)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSaved ? "journey.marketplace.remove_saved".localized : "journey.marketplace.save".localized)
        .accessibilityAddTraits(isSaved ? .isSelected : [])
    }
}

/// Photo with rounded corners on top, then kicker, title, provider and price on the page itself.
private struct MarketServiceFeatureCard: View {
    let listing: ServiceListing
    let isSaved: Bool
    let openAction: () -> Void
    let saveAction: () -> Void

    var body: some View {
        Button(action: openAction) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .frame(height: 210)
                    .overlay {
                        JourneyRemoteImage(url: listing.primaryImageURL, fallbackAsset: listing.marketplaceFallbackAsset)
                    }
                    .cropped(to: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(JourneyVisual.hairline, lineWidth: 1))

                VStack(alignment: .leading, spacing: 6) {
                    EditorialKicker(text: "\(listing.marketKicker) · \(listing.marketLocation)")

                    Text(listing.title)
                        .font(.system(size: 20, weight: .bold))
                        .tracking(-0.3)
                        .foregroundStyle(JourneyVisual.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 5) {
                        Text(listing.authorName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(JourneyVisual.primaryText)
                        if listing.isVerified {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(JourneyVisual.accentStrong)
                                .accessibilityLabel("map.verified".localized)
                        }
                        Text("·")
                        Text(listing.freshnessText)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .lineLimit(1)

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(listing.marketPrice)
                            .font(.system(size: 16, weight: .heavy))
                            .foregroundStyle(JourneyVisual.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 8)
                        HStack(spacing: 4) {
                            Text("journey.marketplace.view_service".localized)
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .accessibilityHidden(true)
                    }
                    .padding(.top, 2)
                }
                .padding(.top, 14)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("marketplace.open".localized)
        .overlay(alignment: .topTrailing) {
            MarketSaveButton(isSaved: isSaved, action: saveAction)
                .padding(6)
        }
    }
}

/// Two-column card with fixed photo height and reserved title lines, so every row lines up.
struct MarketServiceCard: View {
    let listing: ServiceListing
    let isSaved: Bool
    let openAction: () -> Void
    let saveAction: () -> Void

    var body: some View {
        Button(action: openAction) {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .frame(height: 148)
                    .overlay {
                        JourneyRemoteImage(url: listing.primaryImageURL, fallbackAsset: listing.marketplaceFallbackAsset, size: .tile)
                    }
                    .cropped(to: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(JourneyVisual.hairline, lineWidth: 1))

                VStack(alignment: .leading, spacing: 4) {
                    EditorialKicker(text: listing.marketKicker)

                    Text(listing.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 4) {
                        Text(listing.authorName)
                            .lineLimit(1)
                        if listing.isVerified {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(JourneyVisual.accentStrong)
                                .accessibilityLabel("map.verified".localized)
                        }
                        Text("· \(listing.marketLocation)")
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(JourneyVisual.secondaryText)

                    Text(listing.marketPrice)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.top, 2)
                }
                .padding(.top, 10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("marketplace.open".localized)
        .overlay(alignment: .topTrailing) {
            MarketSaveButton(isSaved: isSaved, action: saveAction)
                .padding(2)
        }
    }
}

private extension ServiceListing {
    var marketLocation: String { canton == "all" ? "CH" : canton }

    /// Items lead with their condition ("Як нове"), services with their category.
    var marketKicker: String {
        listingType == .item ? (condition?.displayName ?? categoryDisplayName) : categoryDisplayName
    }

    var marketPrice: String {
        priceDisplay ?? (listingType == .item ? "journey.marketplace.free" : "journey.marketplace.negotiable_price").localized
    }
}

// MARK: - Event cards

/// Calendar leaf: short month on top, big day number underneath.
private struct MarketDateBlock: View {
    let date: Date?
    var onPhoto = false

    var body: some View {
        CalendarLeaf(date: date, width: 54, raised: onPhoto)
            .padding(.top, 3)
    }
}

/// "Безкоштовно" in lime, otherwise the price on a soft grey capsule.
private struct MarketPricePill: View {
    let event: EventListing

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(event.isFree ? .black : JourneyVisual.primaryText)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(event.isFree ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
    }

    private var text: String {
        if event.isFree { return "journey.marketplace.free".localized }
        if let price = event.priceInfo, !price.isEmpty { return price }
        return "journey.event.ticket".localized
    }
}

private extension EventListing {
    var marketPlace: String {
        let place = city.isEmpty ? canton : city
        if let venueName, !venueName.isEmpty { return "\(venueName), \(place)" }
        return place
    }

    func marketTime(locale: Locale) -> String {
        if let schedule = multiDaySchedule(locale: locale) { return schedule }
        let start = startsAt ?? Date()
        var text = start.formatted(.dateTime.hour().minute().locale(locale))
        if let endsAt, Calendar.current.isDate(endsAt, inSameDayAs: start) {
            text += "–" + endsAt.formatted(.dateTime.hour().minute().locale(locale))
        }
        return text
    }
}

/// The next (or promoted) event: picture with a calendar leaf, then the facts and two clear actions.
private struct MarketEventFeatureCard: View {
    @Environment(\.locale) private var locale
    let event: EventListing
    let isSaved: Bool
    var isInCalendar = false
    let open: () -> Void
    let save: () -> Void
    let addToCalendar: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 0) {
                    GeometryReader { proxy in
                        EventCoverImage(event: event, width: proxy.size.width, height: 190)
                    }
                    .frame(height: 190)
                    .cropped(to: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            MarketDateBlock(date: event.leafDate(), onPhoto: true)
                                .padding(12)
                        }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            if event.isPromoted {
                                PromotedEventBadge(onDark: false)
                            } else {
                                EditorialKicker(text: event.category.displayName)
                            }
                            Spacer(minLength: 8)
                            MarketPricePill(event: event)
                        }

                        Text(event.title)
                            .font(.system(size: 21, weight: .bold))
                            .tracking(-0.3)
                            .foregroundColor(JourneyVisual.primaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)

                        VStack(alignment: .leading, spacing: 5) {
                            factRow("clock", scheduleText)
                            factRow("mappin.and.ellipse", event.marketPlace)
                            factRow("person.crop.circle", event.organizerName)
                        }
                        .padding(.top, 2)

                        Label(trustText, systemImage: "checkmark.seal.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(JourneyVisual.accentText)
                            .lineLimit(1)
                    }
                    .padding(.top, 14)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(CardPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("marketplace.open".localized)
            .overlay(alignment: .topTrailing) {
                MarketSaveButton(isSaved: isSaved, action: save)
                    .padding(6)
            }

            HStack(spacing: 10) {
                Button(action: addToCalendar) {
                    HStack(spacing: 10) {
                        Image(systemName: isInCalendar ? "checkmark" : "calendar.badge.plus")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundColor(isInCalendar ? JourneyVisual.lime : .black)
                            .frame(width: 30, height: 30)
                            .background(isInCalendar ? Color.black : JourneyVisual.lime, in: Circle())
                            .contentTransition(.symbolEffect(.replace))
                        Text(isInCalendar ? "journey.event.in_calendar".localized : "journey.event.calendar_short".localized)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(isInCalendar ? .black : .white)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 14)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(isInCalendar ? JourneyVisual.lime : Color.black, in: Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .disabled(isInCalendar)
                .accessibilityLabel(isInCalendar ? "journey.event.in_calendar".localized : "journey.marketplace.add_to_calendar".localized)

                ShareLink(item: shareText) {
                    HStack(spacing: 10) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .frame(width: 30, height: 30)
                            .background(JourneyVisual.softSurface, in: Circle())
                        Text("common.share".localized)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 8)
                    .padding(.trailing, 14)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .overlay(Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
            }
            .padding(.top, 16)
        }
    }

    private func factRow(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .frame(width: 16)
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .lineLimit(1)
        }
    }

    private var scheduleText: String {
        if let schedule = event.multiDaySchedule(locale: locale) { return schedule }
        let start = event.startsAt ?? Date()
        let day = start.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale))
        return "\(day) · \(event.marketTime(locale: locale))"
    }

    private var trustText: String {
        event.isVerified
            ? "journey.marketplace.verified_organizer".localized(with: event.freshnessText)
            : "journey.marketplace.moderated_by_sweezy".localized(with: event.freshnessText)
    }

    private var shareText: String {
        let start = event.startsAt ?? Date()
        let when = start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute().locale(locale))
        return "\(event.title) — \(when) · \(event.marketPlace)"
    }
}

/// List row: calendar leaf, title, time and place, price; hairline between rows.
struct MarketEventRow: View {
    @Environment(\.locale) private var locale
    let event: EventListing
    let isSaved: Bool
    var showsDivider = true
    let open: () -> Void
    let save: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                Button(action: open) {
                    HStack(alignment: .top, spacing: 14) {
                        MarketDateBlock(date: event.leafDate())

                        VStack(alignment: .leading, spacing: 4) {
                            if event.isPromoted {
                                PromotedEventBadge(onDark: false)
                                    .padding(.bottom, 2)
                            }
                            Text(event.title)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(JourneyVisual.primaryText)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(timeAndPlace)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(JourneyVisual.secondaryText)
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                MarketPricePill(event: event)
                                HStack(spacing: 4) {
                                    Text(event.organizerName)
                                        .lineLimit(1)
                                    if event.isVerified {
                                        Image(systemName: "checkmark.seal.fill")
                                            .foregroundColor(JourneyVisual.accentStrong)
                                            .accessibilityLabel("journey.marketplace.organizer_verified".localized)
                                    }
                                }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(JourneyVisual.secondaryText)
                            }
                            .padding(.top, 4)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(CardPressStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("marketplace.open".localized)

                MarketSaveButton(isSaved: isSaved, onPhoto: false, action: save)
                    .padding(.top, 6)
                    .padding(.trailing, -8)
            }
            .padding(.vertical, 16)

            if showsDivider {
                Rectangle()
                    .fill(JourneyVisual.hairline)
                    .frame(height: 1)
                    .padding(.leading, 70)
            }
        }
    }

    private var timeAndPlace: String {
        if event.isMultiDay { return "\(event.marketTime(locale: locale)) · \(event.marketPlace)" }
        let weekday = (event.startsAt ?? Date()).formatted(.dateTime.weekday(.abbreviated).locale(locale))
        return "\(weekday.capitalized(with: locale)) \(event.marketTime(locale: locale)) · \(event.marketPlace)"
    }
}

/// What most people see today: the community picture, a warm headline, one clear way to start,
/// and a few ideas that also open the create flow.
private struct MarketEventsEmptyState: View {
    let isFiltered: Bool
    let create: () -> Void
    let resetFilters: () -> Void

    private let ideas: [(icon: String, key: String)] = [
        ("character.bubble", "market.events.idea.language"),
        ("leaf", "market.events.idea.picnic"),
        ("paintpalette", "market.events.idea.kids")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // An empty, dressed-up venue: the invitation to fill it.
            Color.clear
                .frame(height: 196)
                .overlay {
                    Image("business-cover-events")
                        .resizable()
                        .scaledToFill()
                }
                .cropped(to: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    Label("market.events.empty.slot".localized, systemImage: "calendar.badge.plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(JourneyVisual.lime, in: Capsule())
                        .padding(12)
                }
                .accessibilityHidden(true)

            EditorialKicker(text: (isFiltered ? "market.events.empty.filtered" : "journey.marketplace.events.empty_title").localized)
                .padding(.top, 20)

            let lines = "market.events.empty.headline".localized.components(separatedBy: "\n")
            VStack(alignment: .leading, spacing: 2) {
                if lines.count > 1 {
                    Text(lines.dropLast().joined(separator: " ").uppercased())
                }
                LimeMark(text: (lines.last ?? "").uppercased())
            }
            .font(Editorial.display(26))
            .tracking(-0.6)
            .foregroundColor(JourneyVisual.primaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, 8)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Text("journey.marketplace.events.empty_subtitle".localized)
                .font(.system(size: 15, weight: .regular))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            Button(action: create) {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                    Text("journey.marketplace.events.add_action".localized)
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(JourneyVisual.pageBackground)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(JourneyVisual.primaryText, in: Capsule())
                .festiveSnow(cornerRadius: 26)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
            .accessibilityIdentifier("events.empty.create")
            .padding(.top, 20)

            if isFiltered {
                Button(action: resetFilters) {
                    Text("market.filters.reset".localized)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .overlay(Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityIdentifier("events.empty.reset")
                .padding(.top, 10)
            }

            EditorialSectionHeader(title: "market.events.ideas.title".localized)
                .padding(.top, 30)
                .id("market.ideas")
                .padding(.bottom, 2)

            VStack(spacing: 0) {
                ForEach(Array(ideas.enumerated()), id: \.offset) { index, idea in
                    Button(action: create) {
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                Image(systemName: idea.icon)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(JourneyVisual.primaryText)
                                    .frame(width: 36, height: 36)
                                    .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Text(idea.key.localized)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(JourneyVisual.primaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Spacer(minLength: 8)
                                Image(systemName: "plus")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(JourneyVisual.secondaryText)
                            }
                            .padding(.vertical, 11)
                            if index < ideas.count - 1 {
                                Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("journey.marketplace.events.add_action".localized)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// Above a list that could not be updated.
struct MarketOfflineNote: View {
    let text: String?

    var body: some View {
        if let text {
            Label(text, systemImage: "wifi.slash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .padding(.bottom, 12)
        }
    }
}

struct MarketLoadingView: View {
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
            SkeletonList(rows: 3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarketEmptyCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let actionTitle: String
    var story: String?
    var spot: EmptyStateSpot?
    let action: () -> Void

    var body: some View {
        MascotEmptyState(
            title: title,
            subtitle: subtitle,
            actionTitle: actionTitle,
            story: story,
            spot: spot,
            action: action
        )
    }
}

/// "Recommended · Ad" label on events whose organiser paid for the top slot.
struct PromotedEventBadge: View {
    var onDark: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text("events.promoted".localized.uppercased())
                .font(.system(size: 10, weight: .heavy))
                .tracking(0.6)
                .foregroundColor(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(JourneyVisual.lime, in: Capsule())
            Text("events.ad".localized)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(onDark ? .white.opacity(0.7) : JourneyVisual.secondaryText)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("events.promoted")
    }
}

#if DEBUG
/// Sample events for checking the events layout on a simulator while production has none.
/// Only with the `--market-sample-events` launch argument, never in release builds.
private enum MarketDebugSamples {
    static var isEnabled: Bool { ProcessInfo.processInfo.arguments.contains("--market-sample-events") }

    static func events() -> [EventListing] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let iso = ISO8601DateFormatter()
        func at(_ days: Int, _ hour: Int, _ minute: Int = 0) -> String {
            let day = calendar.date(byAdding: .day, value: days, to: today) ?? today
            return iso.string(from: calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day)
        }
        func event(_ id: String, _ title: String, _ category: String, venue: String, starts: String, ends: String? = nil,
                   free: Bool, price: String? = nil, organizer: String, verified: Bool, promoted: Bool = false) -> [String: Any] {
            var raw: [String: Any] = [
                "id": id, "title": title, "description": "", "category": category, "canton": "ZH",
                "city": "Zürich", "venue_name": venue, "starts_at": starts, "is_free": free,
                "organizer_name": organizer, "status": "approved", "is_verified": verified,
                "is_promoted": promoted, "view_count": 0, "created_at": at(-2, 9)
            ]
            if let ends { raw["ends_at"] = ends }
            if let price { raw["price_info"] = price }
            return raw
        }
        let raw: [[String: Any]] = [
            event("debug-1", "Різдвяний ярмарок української громади", "culture", venue: "Kulturhaus Helferei",
                  starts: at(2, 14), ends: at(2, 19), free: true, organizer: "Громада Цюриха", verified: true, promoted: true),
            event("debug-2", "Розмовний клуб німецької: рівень A2–B1", "language", venue: "Pestalozzi-Bibliothek",
                  starts: at(1, 18, 30), ends: at(1, 20), free: true, organizer: "Sprachtreff", verified: true),
            event("debug-3", "Дитячий майстер-клас: ялинкові прикраси", "kids", venue: "GZ Wipkingen",
                  starts: at(2, 10), free: false, price: "CHF 10", organizer: "Мамина школа", verified: false),
            event("debug-4", "Податкова декларація 2026: відповіді на питання", "legal", venue: "Online",
                  starts: at(6, 19), free: true, organizer: "Swiss Help UA", verified: true),
            event("debug-5", "Ранкова пробіжка вздовж Limmat", "sports", venue: "Platzspitz",
                  starts: at(10, 8), free: true, organizer: "Run Club UA", verified: false)
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: raw) else { return [] }
        return (try? JSONDecoder().decode([EventListing].self, from: data)) ?? []
    }
}
#endif
