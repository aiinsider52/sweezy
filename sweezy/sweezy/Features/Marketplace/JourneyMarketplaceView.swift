import SwiftUI

struct JourneyMarketplaceView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager

    @StateObject private var servicesVM = MarketplaceViewModel()
    @StateObject private var itemsVM = MarketplaceViewModel(listingType: .item)
    @StateObject private var eventsVM = EventsViewModel()
    @StateObject private var businessVM = BusinessDirectoryModel()
    @StateObject private var calendarService = EventCalendarService()

    @State private var selectedMode: JourneyMarketMode = .services
    @State private var selectedListing: ServiceListing?
    @State private var selectedEvent: EventListing?
    @State private var showCreateListing = false
    @State private var showCreateItem = false
    @State private var showCreateEvent = false
    @State private var showAuth = false
    @State private var pendingCreate = false
    @State private var showExperts = false
    @State private var calendarMessage: String?
    @State private var showInbox = false
    @State private var pendingInbox = false
    @State private var selectedBusiness: BusinessPageTarget?
    @State private var showOwnerHub = false
    @State private var pendingOwnerHub = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                JourneyVisual.pageBackground.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        marketplaceHeader
                            .journeyEntrance(delay: 0.02, distance: 8)

                        VStack(alignment: .leading, spacing: 16) {
                            MarketSearchField(text: searchBinding, prompt: searchPrompt)
                                .journeyEntrance(delay: 0.06, distance: 8)
                            filters
                                .journeyEntrance(delay: 0.10, distance: 8)
                            marketContent
                                .id(selectedMode)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                                .journeyEntrance(delay: 0.12)
                        }
                        .padding(.horizontal, 18)
                        .padding(.top, 16)
                        .padding(.bottom, 132)
                    }
                }
                .ignoresSafeArea(edges: .top)
                .refreshable {
                    await refreshSelectedMode()
                }
                .tint(JourneyVisual.accentText)

            }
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
            .fullScreenCover(isPresented: $showExperts) {
                ProfessionalNetworkView()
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
            .onAppear {
                #if DEBUG
                if let raw = UserDefaults.standard.string(forKey: "screenshotMarketMode"),
                   let mode = JourneyMarketMode(rawValue: raw) {
                    selectedMode = mode
                    loadSelectedModeIfNeeded()
                }
                #endif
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
            #endif
        }
        .featureOnboarding(.marketplace)
        .accessibilityIdentifier("marketplace.screen")
    }

    private var marketplaceHeader: some View { marketHero }

    /// The shop scene stays fully visible: heading on the calm sky at the upper left,
    /// the mode selector below the artwork instead of a paper slab covering it.
    private var marketHero: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                CityScene(scene: selectedMode == .businesses ? "business" : "market", height: 230)

                // Light veil for the status bar only; the title has its own plate.
                LinearGradient(
                    colors: [JourneyVisual.pageBackground.opacity(colorScheme == .dark ? 0.6 : 0.4), JourneyVisual.pageBackground.opacity(0)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 110)
                .allowsHitTesting(false)

                VStack(spacing: 0) {
                    Spacer()
                    LinearGradient(
                        colors: [JourneyVisual.pageBackground.opacity(0), JourneyVisual.pageBackground],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 96)
                }
                .allowsHitTesting(false)

            }
            .frame(height: 230)
            // Lower left keeps the faces in the artwork clear and leaves the top row to the buttons.
            .overlay(alignment: .bottomLeading) {
                SceneTitlePlate(maxWidth: 250) {
                    SceneTitleText(text: heroTitle, size: 22)
                }
                .id(selectedMode)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(y: 8)),
                    removal: .opacity
                ))
                .padding(.leading, 18)
                .padding(.bottom, 38)
                .allowsHitTesting(false)
            }
            .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: selectedMode)

            MarketModeSelector(selection: $selectedMode)
                .padding(.horizontal, 18)
                .padding(.top, -24)
                .zIndex(5)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 10) {
                Button { showExperts = true } label: {
                    Image(systemName: "person.3.sequence.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .frame(width: 48, height: 48)
                        .background(JourneyVisual.chrome)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
                        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Swiss Network")

                Button {
                    guard sessionManager.isAuthenticated else {
                        pendingInbox = true
                        showAuth = true
                        return
                    }
                    showInbox = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .frame(width: 48, height: 48)
                            .background(JourneyVisual.chrome)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
                            .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
                        if appContainer.chatStore.unreadCount > 0 {
                            Text("\(min(appContainer.chatStore.unreadCount, 99))")
                                .font(.system(size: 10, weight: .black))
                                .foregroundColor(.black)
                                .frame(minWidth: 21, minHeight: 21)
                                .background(JourneyVisual.lime)
                                .clipShape(Circle())
                                .offset(x: 3, y: -3)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("chat.accessibility.inbox".localized(with: appContainer.chatStore.unreadCount))

                // Creating a listing lives with the other header actions instead of floating over the cards.
                Button(action: handleCreateTap) {
                    Image(systemName: "plus")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: 48, height: 48)
                        .background(JourneyVisual.lime, in: Circle())
                        .shadow(color: JourneyVisual.lime.opacity(0.35), radius: 10, y: 3)
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .medium))
                .accessibilityLabel(createAccessibilityLabel)
                .accessibilityIdentifier("marketplace.create")
            }
            .padding(.top, 58)
            .padding(.trailing, 18)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var filters: some View {
        switch selectedMode {
        case .services:
            EmptyView()
        case .items:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    MarketFilterChip(title: "common.all".localized, icon: nil, selected: itemsVM.selectedItemCategory == nil) {
                        itemsVM.selectedItemCategory = nil
                        Task { await itemsVM.applyFilters() }
                    }
                    ForEach(itemFilters, id: \.0) { category, title in
                        MarketFilterChip(title: title, icon: category.icon, swatch: category.swatch, selected: itemsVM.selectedItemCategory == category) {
                            itemsVM.selectedItemCategory = category
                            Task { await itemsVM.applyFilters() }
                        }
                    }
                }
            }
        case .businesses:
            EmptyView()
        case .events:
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    MarketFilterChip(title: "common.all".localized, icon: nil, selected: eventsVM.selectedCategory == nil) {
                        eventsVM.selectedCategory = nil
                        Task { await eventsVM.applyFilters() }
                    }
                    MarketFilterChip(title: "events.free_only".localized, icon: "gift", selected: eventsVM.freeOnly) {
                        eventsVM.freeOnly.toggle()
                        Task { await eventsVM.applyFilters() }
                    }
                    .accessibilityIdentifier("events.filter.free")
                    ForEach(eventFilters, id: \.0) { category, title in
                        MarketFilterChip(title: title, icon: category.icon, selected: eventsVM.selectedCategory == category) {
                            eventsVM.selectedCategory = category
                            Task { await eventsVM.applyFilters() }
                        }
                    }
                }
            }
        }
    }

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
        VStack(alignment: .leading, spacing: 14) {
            if servicesVM.isLoading && servicesVM.listings.isEmpty {
                MarketLoadingView(title: "journey.marketplace.services.loading".localized)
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
                if let featuredService {
                    JourneyServiceDiscoveryHeroCard(
                        listing: featuredService,
                        isSaved: appContainer.savedItems.isListingSaved(featuredService.id),
                        openAction: { selectedListing = featuredService },
                        saveAction: { appContainer.savedItems.toggleListing(featuredService.id) }
                    )
                }

                serviceDiscoveryCategoryRail

                sectionHeader(
                    "journey.marketplace.popular_nearby".localized,
                    count: servicesVM.filteredListings.count,
                    trailing: servicesVM.isShowingStaleData ? "journey.marketplace.offline_data".localized : nil,
                    follow: MarketFollowToggle(
                        category: servicesVM.selectedCategory?.rawValue,
                        categoryTitle: servicesVM.selectedCategory.flatMap { selected in
                            discoveryServiceFilters.first { $0.category == selected }?.title
                        },
                        requireSignIn: { showAuth = true },
                        compact: true
                    )
                )

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 12
                ) {
                    ForEach(remainingServices.prefix(8)) { listing in
                        JourneyServiceDiscoveryCard(
                            listing: listing,
                            isSaved: appContainer.savedItems.isListingSaved(listing.id),
                            openAction: { selectedListing = listing },
                            saveAction: { appContainer.savedItems.toggleListing(listing.id) }
                        )
                    }
                }
            }
        }
    }

    private var serviceDiscoveryCategoryRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(discoveryServiceFilters) { filter in
                    MarketDiscoveryCategoryTile(
                        title: filter.title,
                        icon: filter.icon,
                        swatch: filter.category?.swatch ?? JourneyCategoryPalette.lime,
                        selected: servicesVM.selectedCategory == filter.category
                    ) {
                        servicesVM.selectedCategory = filter.category
                        Task { await servicesVM.applyFilters() }
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private func serviceMosaic(_ listings: [ServiceListing]) -> some View {
        let indexed = Array(listings.enumerated())
        let left = indexed.filter { $0.offset.isMultiple(of: 2) }
        let right = indexed.filter { !$0.offset.isMultiple(of: 2) }

        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 10) {
                ForEach(left, id: \.element.id) { index, listing in
                    JourneyServiceMosaicCard(
                        listing: listing,
                        isSaved: appContainer.savedItems.isListingSaved(listing.id),
                        height: index.isMultiple(of: 4) ? 276 : 222,
                        openAction: { selectedListing = listing },
                        saveAction: { appContainer.savedItems.toggleListing(listing.id) }
                    )
                }
            }

            VStack(spacing: 10) {
                ForEach(right, id: \.element.id) { index, listing in
                    JourneyServiceMosaicCard(
                        listing: listing,
                        isSaved: appContainer.savedItems.isListingSaved(listing.id),
                        height: index.isMultiple(of: 4) ? 222 : 276,
                        openAction: { selectedListing = listing },
                        saveAction: { appContainer.savedItems.toggleListing(listing.id) }
                    )
                }
            }
        }
    }

    private var itemsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if itemsVM.isLoading && itemsVM.listings.isEmpty {
                MarketLoadingView(title: "journey.marketplace.items.loading".localized)
            } else if let featuredItem {
                JourneyGoodsFeatureCard(
                    listing: featuredItem,
                    isSaved: appContainer.savedItems.isListingSaved(featuredItem.id),
                    open: { selectedListing = featuredItem },
                    save: { appContainer.savedItems.toggleListing(featuredItem.id) }
                )

                sectionHeader(
                    "journey.marketplace.more_nearby".localized,
                    count: itemsVM.filteredListings.count,
                    trailing: itemsVM.isShowingStaleData ? "journey.marketplace.offline_data".localized : nil,
                    follow: MarketFollowToggle(
                        category: itemsVM.selectedItemCategory?.rawValue,
                        categoryTitle: itemsVM.selectedItemCategory.flatMap { selected in
                            itemFilters.first { $0.0 == selected }?.1
                        },
                        requireSignIn: { showAuth = true },
                        compact: true
                    )
                )

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(remainingItems.prefix(8)) { listing in
                        Button { selectedListing = listing } label: {
                            JourneyGoodsGridCard(
                                listing: listing,
                                isSaved: appContainer.savedItems.isListingSaved(listing.id),
                                save: { appContainer.savedItems.toggleListing(listing.id) }
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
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

    private var eventsContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if eventsVM.isLoading && eventsVM.events.isEmpty {
                MarketLoadingView(title: "journey.marketplace.events.loading".localized)
            } else if let featuredEvent {
                JourneyEventFeatureCard(
                    event: featuredEvent,
                    isSaved: appContainer.savedItems.isEventSaved(featuredEvent.id),
                    open: { selectedEvent = featuredEvent },
                    save: { appContainer.savedItems.toggleEvent(featuredEvent.id) },
                    addToCalendar: {
                        Task { await addToCalendar(featuredEvent) }
                    }
                )

                sectionHeader("journey.marketplace.coming_soon".localized, count: eventsVM.filteredEvents.count, trailing: eventsVM.isShowingStaleData ? "journey.marketplace.offline_data".localized : nil)

                ForEach(remainingEvents.prefix(6)) { event in
                    Button { selectedEvent = event } label: {
                        JourneyUpcomingEventRow(
                            event: event,
                            isSaved: appContainer.savedItems.isEventSaved(event.id),
                            save: { appContainer.savedItems.toggleEvent(event.id) }
                        )
                    }
                    .buttonStyle(.plain)
                }
            } else {
                MarketEmptyCard(
                    icon: "calendar.badge.plus",
                    title: "journey.marketplace.events.empty_title".localized,
                    subtitle: "journey.marketplace.events.empty_subtitle".localized,
                    actionTitle: "journey.marketplace.events.add_action".localized,
                    story: "events",
                    action: handleCreateTap
                )
            }
        }
    }

    private func sectionHeader(_ title: String, count: Int? = nil, trailing: String?, follow: MarketFollowToggle? = nil) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 18, weight: .bold, design: .default))
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            if let count, count > 0 {
                Text("\(count)")
                    .font(.system(size: 12, weight: .black).monospacedDigit())
                    .foregroundColor(.black)
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .background(JourneyVisual.lime)
                    .clipShape(Capsule())
                    .contentTransition(.numericText(value: Double(count)))
                    .animation(.spring(response: 0.4, dampingFraction: 0.8), value: count)
            }
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(JourneyVisual.accentText)
            }
            if let follow { follow }
        }
        .padding(.top, 2)
    }

    private var featuredService: ServiceListing? {
        servicesVM.filteredListings.sorted { lhs, rhs in
            if lhs.isVerified != rhs.isVerified { return lhs.isVerified }
            if lhs.isExpert != rhs.isExpert { return lhs.isExpert }
            return lhs.viewCount > rhs.viewCount
        }.first
    }

    private var spotlightServices: [ServiceListing] {
        Array(servicesVM.filteredListings.sorted { lhs, rhs in
            if lhs.isVerified != rhs.isVerified { return lhs.isVerified }
            if lhs.isExpert != rhs.isExpert { return lhs.isExpert }
            if lhs.isFeatured != rhs.isFeatured { return lhs.isFeatured }
            return lhs.viewCount > rhs.viewCount
        }.prefix(5))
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

    private var heroTitle: String {
        switch selectedMode {
        case .services: return "journey.marketplace.hero.services".localized
        case .businesses: return "business.directory.hero".localized
        case .items: return "journey.marketplace.hero.items".localized
        case .events: return "journey.marketplace.hero.events".localized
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

    private func loadSelectedModeIfNeeded() {
        Task {
            await loadSelectedMode()
        }
    }

    private func loadSelectedMode() async {
        switch selectedMode {
        case .services where servicesVM.listings.isEmpty: await servicesVM.loadListings(refresh: true)
        case .businesses: await businessVM.loadIfNeeded()
        case .items where itemsVM.listings.isEmpty: await itemsVM.loadListings(refresh: true)
        case .events where eventsVM.events.isEmpty: await eventsVM.loadEvents(refresh: true)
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
            calendarMessage = "journey.marketplace.event_added_to_calendar".localized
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

private struct MarketModeSelector: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: JourneyMarketMode
    @Namespace private var selectionNamespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(JourneyMarketMode.allCases) { mode in
                let isSelected = selection == mode
                Button {
                    guard selection != mode else { return }
                    withAnimation(reduceMotion ? nil : Theme.Animation.selection) {
                        selection = mode
                    }
                } label: {
                    Text(mode.title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(isSelected ? Color.black : JourneyVisual.secondaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(JourneyVisual.lime)
                                    .matchedGeometryEffect(id: "market-mode", in: selectionNamespace)
                            }
                        }
                        // Full cell must be tappable — not only the text glyphs.
                        .contentShape(Rectangle())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(4)
        .frame(height: 48)
        .background(Capsule().fill(Theme.Colors.card))
        .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
        .compositingGroup()
    }
}

private struct MarketSearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(JourneyVisual.primaryText.opacity(0.82))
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
                }
                .buttonStyle(.plain)
                .accessibilityLabel("journey.marketplace.clear_search".localized)
            }
        }
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 15)
        .frame(height: 46)
        .background(JourneyVisual.softSurface)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
    }
}

private struct MarketFilterChip: View {
    let title: String
    let icon: String?
    var swatch: JourneyCategorySwatch?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(selected ? .black : (swatch?.ink ?? JourneyVisual.secondaryText))
                }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(selected ? .black : JourneyVisual.secondaryText)
            .padding(.horizontal, 13)
            .frame(minHeight: Theme.Layout.minimumTouchTarget)
            .background(selected ? JourneyVisual.lime : JourneyVisual.softSurface)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(selected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct DiscoveryServiceFilter: Identifiable {
    let category: ServiceCategory?
    let title: String
    let icon: String

    var id: String { category?.rawValue ?? "all" }
}

private struct MarketDiscoveryCategoryTile: View {
    let title: String
    let icon: String
    let swatch: JourneyCategorySwatch
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(selected ? Color.black : swatch.ink)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(selected ? Color.black : JourneyVisual.primaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(selected ? JourneyVisual.lime : Theme.Colors.card, in: Capsule())
            .overlay(
                Capsule().strokeBorder(selected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1)
            )
            .animation(.easeOut(duration: 0.18), value: selected)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Featured service: the photo stays clean on top, and the copy sits on a paper panel below,
/// so bright artwork (yellow ads, white cars) never fights the title.
private struct JourneyServiceDiscoveryHeroCard: View {
    let listing: ServiceListing
    let isSaved: Bool
    let openAction: () -> Void
    let saveAction: () -> Void

    var body: some View {
        Button(action: openAction) {
            VStack(alignment: .leading, spacing: 0) {
                JourneyRemoteImage(url: listing.primaryImageURL, fallbackAsset: listing.marketplaceFallbackAsset)
                    .frame(maxWidth: .infinity)
                    .frame(height: 160)
                    .clipped()
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 6) {
                            Image(systemName: listing.categoryIcon)
                            Text(listing.categoryDisplayName)
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(Theme.Colors.card.opacity(0.94), in: Capsule())
                        .padding(12)
                    }

                VStack(alignment: .leading, spacing: 8) {
                    Text(listing.title)
                        .font(.system(size: 18, weight: .bold))
                        .tracking(-0.2)
                        .foregroundStyle(JourneyVisual.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        if listing.isVerified {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(JourneyVisual.accentStrong)
                        }
                        Text(listing.authorName)
                            .foregroundStyle(JourneyVisual.primaryText)
                        Text("·")
                        Image(systemName: "mappin")
                        Text(listing.canton == "all" ? "CH" : listing.canton)
                        Text("·")
                        Text(listing.freshnessText)
                            .lineLimit(1)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .lineLimit(1)

                    Text(listing.priceDisplay ?? "journey.marketplace.negotiable_price".localized)
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 14)
            }
            .background(Theme.Colors.card)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
        .accessibilityElement(children: .combine)
        .accessibilityHint("marketplace.open".localized)
        .overlay(alignment: .topTrailing) {
            Button(action: saveAction) {
                Image(systemName: isSaved ? "heart.fill" : "heart")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(isSaved ? .black : JourneyVisual.primaryText)
                    .frame(width: 38, height: 38)
                    .background(isSaved ? JourneyVisual.lime : Theme.Colors.card.opacity(0.94), in: Circle())
                    .overlay(Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(12)
            .accessibilityLabel(isSaved ? "journey.marketplace.remove_saved".localized : "journey.marketplace.save".localized)
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.08), radius: 18, y: 8)
    }
}

private struct JourneyServiceDiscoveryCard: View {
    let listing: ServiceListing
    let isSaved: Bool
    let openAction: () -> Void
    let saveAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Button(action: openAction) {
                    JourneyRemoteImage(url: listing.primaryImageURL, fallbackAsset: listing.marketplaceFallbackAsset)
                        .frame(maxWidth: .infinity)
                        .frame(height: 120)
                        .clipped()
                }
                .buttonStyle(.plain)

                Button(action: saveAction) {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(isSaved ? .black : JourneyVisual.primaryText)
                        .frame(width: 34, height: 34)
                        .background(isSaved ? JourneyVisual.lime : Theme.Colors.card.opacity(0.94), in: Circle())
                        .overlay(Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(8)
                .accessibilityLabel(isSaved ? "journey.marketplace.remove_saved".localized : "journey.marketplace.save".localized)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(listing.title)
                    .font(.system(size: 16, weight: .bold, design: .default))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .lineLimit(2)

                Text(listing.authorName)
                    .font(.system(size: 12, weight: .medium, design: .default))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    if listing.isVerified {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(JourneyVisual.accentStrong)
                    }
                    Text(listing.canton == "all" ? "CH" : listing.canton)
                    Spacer(minLength: 4)
                    Text(listing.priceDisplay ?? "journey.marketplace.negotiable_price".localized)
                        .fontWeight(.bold)
                        .foregroundStyle(JourneyVisual.primaryText)
                }
                .font(.system(size: 11, weight: .semibold, design: .default))
                .foregroundStyle(JourneyVisual.secondaryText)
            }
            .padding(12)
        }
        .background(Theme.Colors.card)
        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        .shadow(color: JourneyVisual.black.opacity(0.07), radius: 12, y: 6)
        .accessibilityElement(children: .contain)
    }
}

private struct JourneyServiceFeatureCard: View {
    let listing: ServiceListing?
    let openAction: () -> Void
    let saveAction: () -> Void

    var body: some View {
        Button(action: openAction) {
            ZStack(alignment: .bottomLeading) {
                JourneyRemoteImage(url: listing?.primaryImageURL, fallbackAsset: "journey-market-consultant")
                    .frame(height: 330)
                    .frame(maxWidth: .infinity)
                    .clipped()

                LinearGradient(colors: [.clear, .black.opacity(0.2), .black.opacity(0.96)], startPoint: .top, endPoint: .bottom)

                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        Label(listing?.expertLanguages.first?.uppercased() ?? "journey.marketplace.language_uk".localized, systemImage: "globe")
                            .marketPill(background: Color.black.opacity(0.62))
                        Spacer()
                        if listing?.isVerified ?? true {
                            Label("map.verified".localized, systemImage: "checkmark.seal.fill")
                                .marketPill(foreground: .black, background: JourneyVisual.lime)
                        } else {
                            Text("journey.marketplace.community".localized)
                                .marketPill(background: Color.black.opacity(0.62))
                        }
                    }

                    Spacer()

                    Text(listing?.title ?? "journey.marketplace.sample_service_title".localized)
                        .font(.system(size: 27, weight: .bold, design: .default))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(listing?.authorName ?? "journey.marketplace.sample_author".localized)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white.opacity(0.72))

                    HStack(spacing: 16) {
                        Label(listing.map(\.freshnessText) ?? "journey.marketplace.sample_freshness".localized, systemImage: "clock.badge.checkmark")
                        Label(responseText, systemImage: "message")
                        Spacer()
                        Text(listing?.priceDisplay ?? "journey.marketplace.sample_price".localized)
                            .fontWeight(.bold)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.82))
                }
                .padding(16)

                Button(action: saveAction) {
                    Image(systemName: "heart")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 42, height: 42)
                        .background(Color.black.opacity(0.64))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            .frame(height: 330)
            .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 27, style: .continuous).stroke(.white.opacity(0.28), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var responseText: String {
        guard let hours = listing?.responseTimeHours else { return "journey.marketplace.responds_default".localized }
        return hours < 24 ? "journey.marketplace.responds_hours".localized(with: hours) : "journey.marketplace.responds_within_day".localized
    }
}

private struct JourneyServiceSpotlightCard: View {
    let listing: ServiceListing
    let isSaved: Bool
    let openAction: () -> Void
    let saveAction: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: openAction) {
                ZStack(alignment: .bottomLeading) {
                    JourneyRemoteImage(url: listing.primaryImageURL, fallbackAsset: listing.marketplaceFallbackAsset)
                        .frame(maxWidth: .infinity)
                        .frame(height: 324)
                        .clipped()

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.16), .black.opacity(0.96)],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    VStack(alignment: .leading, spacing: 9) {
                        Spacer()

                        Text(listing.categoryDisplayName.uppercased())
                            .font(.system(size: 10, weight: .black, design: .default))
                            .tracking(0.7)
                            .foregroundColor(.black)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(JourneyVisual.lime)
                            .clipShape(Capsule())

                        Text(listing.title)
                            .font(.system(size: 24, weight: .black, design: .default))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 7) {
                            Text(listing.authorName)
                                .fontWeight(.bold)
                            Circle()
                                .fill(.white.opacity(0.42))
                                .frame(width: 3, height: 3)
                            Label(listing.canton, systemImage: "mappin")
                        }
                        .font(.system(size: 12, weight: .medium, design: .default))
                        .foregroundColor(.white.opacity(0.72))
                        .lineLimit(1)

                        HStack(spacing: 10) {
                            Label(listing.freshnessText, systemImage: "clock.badge.checkmark")
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(listing.priceDisplay ?? "journey.marketplace.negotiable_price".localized)
                                .fontWeight(.black)
                                .foregroundColor(.white)
                        }
                        .font(.system(size: 11, weight: .semibold, design: .default))
                        .foregroundColor(.white.opacity(0.68))
                    }
                    .padding(16)
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                if listing.isVerified {
                    Label("map.verified".localized, systemImage: "checkmark.seal.fill")
                        .font(.system(size: 10, weight: .black, design: .default))
                        .foregroundColor(.black)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(.white)
                        .clipShape(Capsule())
                }

                Button(action: saveAction) {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(isSaved ? .black : .white)
                        .frame(width: 42, height: 42)
                        .background(isSaved ? JourneyVisual.lime : Color.black.opacity(0.58))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(.white.opacity(0.24), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSaved ? "journey.marketplace.remove_saved".localized : "journey.marketplace.save".localized)
            }
            .padding(13)
        }
        .frame(height: 324)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(.white.opacity(0.26), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.34), radius: 22, y: 12)
    }
}

private struct JourneyServiceMosaicCard: View {
    let listing: ServiceListing
    let isSaved: Bool
    let height: CGFloat
    let openAction: () -> Void
    let saveAction: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button(action: openAction) {
                ZStack(alignment: .bottomLeading) {
                    JourneyRemoteImage(url: listing.primaryImageURL, fallbackAsset: listing.marketplaceFallbackAsset)
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                        .clipped()

                    LinearGradient(
                        colors: [.black.opacity(0.04), .black.opacity(0.12), .black.opacity(0.96)],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    VStack(alignment: .leading, spacing: 7) {
                        Spacer()

                        HStack(spacing: 5) {
                            Image(systemName: listing.categoryIcon)
                                .font(.system(size: 10, weight: .black))
                            Text(listing.categoryDisplayName.uppercased())
                                .lineLimit(1)
                        }
                        .font(.system(size: 9, weight: .black, design: .default))
                        .foregroundColor(.black)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(JourneyVisual.lime)
                        .clipShape(Capsule())

                        Text(listing.title)
                            .font(.system(size: 17, weight: .black, design: .default))
                            .foregroundColor(.white)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)

                        Text(listing.authorName)
                            .font(.system(size: 11, weight: .bold, design: .default))
                            .foregroundColor(.white.opacity(0.7))
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            Label(listing.canton == "all" ? "CH" : listing.canton, systemImage: "mappin")
                            Spacer(minLength: 2)
                            Text(listing.priceDisplay ?? "journey.marketplace.negotiable_price".localized)
                                .fontWeight(.black)
                                .foregroundColor(.white)
                                .lineLimit(1)
                        }
                        .font(.system(size: 10, weight: .semibold, design: .default))
                        .foregroundColor(.white.opacity(0.64))
                    }
                    .padding(13)
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("marketplace.open".localized)

            Button(action: saveAction) {
                Image(systemName: isSaved ? "heart.fill" : "heart")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(isSaved ? .black : .white.opacity(0.72))
                    .frame(width: 38, height: 38)
                    .background(isSaved ? JourneyVisual.lime : Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(10)
            .accessibilityLabel(isSaved ? "journey.marketplace.remove_saved".localized : "journey.marketplace.save".localized)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 9)
    }
}

private struct JourneyGoodsFeatureCard: View {
    let listing: ServiceListing
    let isSaved: Bool
    let open: () -> Void
    let save: () -> Void

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .bottomLeading) {
                JourneyRemoteImage(url: listing.primaryImageURL, fallbackAsset: "cityhub-zurich-viadukt")
                    .frame(height: 240)
                    .frame(maxWidth: .infinity)
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.88)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(listing.condition?.displayName ?? "journey.marketplace.condition_unspecified".localized)
                            .marketPill(background: Color.black.opacity(0.64))
                        Spacer()
                        Text(listing.isVerified ? "journey.marketplace.verified_seller".localized : "journey.marketplace.community".localized)
                            .marketPill(foreground: listing.isVerified ? .black : .white, background: listing.isVerified ? JourneyVisual.lime : Color.black.opacity(0.64))
                    }
                    Spacer()
                    Text(listing.priceDisplay ?? "journey.marketplace.free".localized)
                        .font(.system(size: 23, weight: .bold, design: .default))
                        .foregroundColor(.white)
                    Text(listing.title)
                        .font(.system(size: 19, weight: .bold, design: .default))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    HStack {
                        Label(listing.canton, systemImage: "mappin")
                        Spacer()
                        Label(listing.freshnessText, systemImage: "clock")
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
                }
                .padding(15)
                Button(action: save) {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .foregroundColor(isSaved ? JourneyVisual.lime : .white)
                        .frame(width: 42, height: 42)
                        .background(Color.black.opacity(0.58))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 25, style: .continuous).stroke(.white.opacity(0.22), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct JourneyGoodsGridCard: View {
    let listing: ServiceListing
    let isSaved: Bool
    let save: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                JourneyRemoteImage(url: listing.primaryImageURL, fallbackAsset: "cityhub-zurich-kreis4")
                    .frame(height: 112)
                    .frame(maxWidth: .infinity)
                    .clipped()
                Button(action: save) {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSaved ? JourneyVisual.lime : .white)
                        .frame(width: 36, height: 36)
                        .background(Color.black.opacity(0.56))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(7)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(listing.priceDisplay ?? "journey.marketplace.free".localized)
                    .font(.system(size: 14, weight: .bold, design: .default))
                    .foregroundColor(JourneyVisual.accentText)
                Text(listing.title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(2)
                HStack {
                    Text(listing.canton)
                    Spacer()
                    Text(shortFreshness(listing.freshnessDate))
                }
                .font(.system(size: 9, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(10)
        }
        .background(Theme.Colors.card)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
    }

    private func shortFreshness(_ date: Date?) -> String {
        guard let date else { return "journey.marketplace.no_date".localized }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.current.locale))
    }
}

private struct JourneyEventFeatureCard: View {
    @Environment(\.locale) private var locale
    let event: EventListing
    let isSaved: Bool
    let open: () -> Void
    let save: () -> Void
    let addToCalendar: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            FittedAssetImage(name: eventImageName, height: 270)
            LinearGradient(colors: [.black.opacity(0.06), .black.opacity(0.16), .black.opacity(0.94)], startPoint: .top, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(spacing: -2) {
                        Text(dayText).font(.system(size: 24, weight: .bold, design: .default))
                        Text(monthText).font(.system(size: 10, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .frame(width: 54, height: 58)
                    .background(JourneyVisual.lime)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    Spacer()
                    Button(action: save) {
                        Image(systemName: isSaved ? "heart.fill" : "heart")
                            .foregroundColor(isSaved ? JourneyVisual.lime : .white)
                            .frame(width: 42, height: 42)
                            .background(Color.black.opacity(0.56))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 8) {
                        if event.isPromoted {
                            PromotedEventBadge(onDark: true)
                        }
                        Text(event.title)
                            .font(.system(size: 25, weight: .bold, design: .default))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Label(scheduleAndPlace, systemImage: "mappin.and.ellipse")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.74))
                        Label(eventTrustText, systemImage: "checkmark.seal.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(JourneyVisual.accentText)
                    }
                }
                .buttonStyle(.plain)

                HStack(spacing: 8) {
                    Button(action: addToCalendar) {
                        Label("journey.marketplace.add_to_calendar".localized, systemImage: "calendar.badge.plus")
                            .marketActionButton()
                    }
                    .buttonStyle(.plain)
                    ShareLink(item: shareText) {
                        Label("common.share".localized, systemImage: "square.and.arrow.up")
                            .marketActionButton()
                    }
                }
            }
            .padding(15)
        }
        .frame(height: 270)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.25), lineWidth: 1))
    }

    private var date: Date { event.startsAt ?? Date() }
    private var dayText: String { date.formatted(.dateTime.day().locale(locale)) }
    private var monthText: String { date.formatted(.dateTime.month(.abbreviated).locale(locale)).uppercased() }
    private var scheduleAndPlace: String {
        let schedule = date.formatted(.dateTime.weekday(.abbreviated).hour().minute().locale(locale))
        let place = event.city.isEmpty == false ? event.city : "Zürich"
        return "\(schedule) · \(place)"
    }
    private var eventTrustText: String {
        event.isVerified ? "journey.marketplace.verified_organizer".localized(with: event.freshnessText) : "journey.marketplace.moderated_by_sweezy".localized(with: event.freshnessText)
    }
    private var shareText: String { "\(event.title) — \(scheduleAndPlace)" }
    private var eventImageName: String {
        switch event.category {
        case .community, .career: return "cityhub-zurich-viadukt"
        case .kids, .sports: return "cityhub-zurich-lake"
        case .education, .language: return "cityhub-zurich-landesmuseum"
        case .legal, .health: return "cityhub-zurich-oldtown"
        case .culture: return "cityhub-zurich-opernhaus"
        case .other: return "cityhub-zurich-sechselaeutenplatz"
        }
    }
}

private struct JourneyUpcomingEventRow: View {
    @Environment(\.locale) private var locale
    let event: EventListing
    let isSaved: Bool
    let save: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: -2) {
                Text((event.startsAt ?? Date()).formatted(.dateTime.day().locale(locale)))
                    .font(.system(size: 20, weight: .bold, design: .default))
                Text((event.startsAt ?? Date()).formatted(.dateTime.month(.abbreviated).locale(locale)).uppercased())
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundColor(.black)
            .frame(width: 50, height: 55)
            .background(JourneyVisual.lime)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                if event.isPromoted {
                    PromotedEventBadge(onDark: false)
                }
                Text(event.title)
                    .font(.system(size: 15, weight: .bold, design: .default))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(2)
                Text("\(event.city) · \(event.organizerName)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .lineLimit(1)
                Text(event.isVerified ? "journey.marketplace.organizer_verified".localized : "journey.marketplace.moderated_by_sweezy_short".localized)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(JourneyVisual.accentText)
            }
            Spacer()
            Button(action: save) {
                Image(systemName: isSaved ? "heart.fill" : "heart")
                    .foregroundColor(isSaved ? JourneyVisual.accentStrong : JourneyVisual.secondaryText)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(Theme.Colors.card)
        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 21, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
    }
}

private struct MarketLoadingView: View {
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

private extension View {
    func marketPill(foreground: Color = .white, background: Color) -> some View {
        self
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(foreground)
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(background)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 1))
    }

    func marketActionButton() -> some View {
        self
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(Color.black.opacity(0.64))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
    }
}

/// "Recommended · Ad" label on events whose organiser paid for the top slot.
struct PromotedEventBadge: View {
    var onDark: Bool

    var body: some View {
        HStack(spacing: 5) {
            Text("events.promoted".localized.uppercased())
                .font(.system(size: 10, weight: .heavy))
                .tracking(0.6)
                .foregroundColor(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(JourneyVisual.lime, in: Capsule())
            Text("events.ad".localized)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(onDark ? .white.opacity(0.7) : JourneyVisual.secondaryText)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("events.promoted")
    }
}
