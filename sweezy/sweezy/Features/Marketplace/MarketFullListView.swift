import SwiftUI

/// Everything a section of the market has, with the filters it was opened with.
enum MarketFullList: Identifiable {
    case listings(MarketplaceViewModel)
    case events(EventsViewModel)

    var id: ObjectIdentifier {
        switch self {
        case .listings(let model): return ObjectIdentifier(model)
        case .events(let model): return ObjectIdentifier(model)
        }
    }
}

/// The pages the market opens for its lists, and what its lists have to do on the side.
struct MarketPages: ViewModifier {
    @EnvironmentObject private var appContainer: AppContainer
    @Binding var fullList: MarketFullList?
    @Binding var showsSaved: Bool
    @ObservedObject var services: MarketplaceViewModel
    @ObservedObject var items: MarketplaceViewModel
    @ObservedObject var events: EventsViewModel

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $fullList) { list in
                switch list {
                case .listings(let model): MarketAllListingsView(model: model)
                case .events(let model): MarketAllEventsView(model: model)
                }
            }
            .fullScreenCover(isPresented: $showsSaved) { MarketSavedView(saved: appContainer.savedItems) }
            .onChange(of: services.searchText) { services.searchChanged() }
            .onChange(of: items.searchText) { items.searchChanged() }
            .onChange(of: events.searchText) { events.searchChanged() }
            .onReceive(services.$items) { appContainer.savedItems.update($0) }
            .onReceive(items.$items) { appContainer.savedItems.update($0) }
            .onReceive(events.$items) { appContainer.savedItems.update($0) }
    }
}

struct MarketAllListingsView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @StateObject private var model: MarketplaceViewModel
    @State private var opened: ServiceListing?

    init(model: MarketplaceViewModel) { _model = StateObject(wrappedValue: model) }

    private var isItems: Bool { model.listingType == .item }

    var body: some View {
        MarketFullListPage(
            model: model,
            title: "journey.marketplace.mode.\(isItems ? "items" : "services")".localized,
            prompt: "journey.marketplace.search.\(isItems ? "items" : "services")".localized,
            region: $model.selectedCanton,
            isFiltered: model.isFiltered,
            reset: {
                model.selectedCategory = nil
                model.selectedItemCategory = nil
                model.selectedCanton = nil
            },
            chips: { isItems ? AnyView(itemChips) : AnyView(serviceChips) },
            rows: { grid }
        )
        .onReceive(model.$items) { appContainer.savedItems.update($0) }
        .fullScreenCover(item: $opened) { ListingDetailView(listingId: $0.id, initialListing: $0) }
    }

    @ViewBuilder private var serviceChips: some View {
        MarketFilterChip(title: "common.all".localized, icon: nil, selected: model.selectedCategory == nil) { model.selectedCategory = nil }
        ForEach(ServiceCategory.allCases) { category in
            MarketFilterChip(title: category.displayName, icon: category.icon, tint: category.swatch.ink, selected: model.selectedCategory == category) {
                model.selectedCategory = category
            }
        }
    }

    @ViewBuilder private var itemChips: some View {
        MarketFilterChip(title: "common.all".localized, icon: nil, selected: model.selectedItemCategory == nil) { model.selectedItemCategory = nil }
        ForEach(ItemCategory.allCases) { category in
            MarketFilterChip(title: category.displayName, icon: category.icon, tint: category.swatch.ink, selected: model.selectedItemCategory == category) {
                model.selectedItemCategory = category
            }
        }
    }

    private var grid: some View {
        MarketListingGrid(listings: model.filteredListings, saved: appContainer.savedItems) { opened = $0 }
    }
}

/// Two columns, or one when the text is set very large.
struct MarketListingGrid: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let listings: [ServiceListing]
    @ObservedObject var saved: SavedItemsService
    let open: (ServiceListing) -> Void

    var body: some View {
        let column = GridItem(.flexible(), spacing: 14, alignment: .top)
        LazyVGrid(columns: typeSize.isAccessibilitySize ? [column] : [column, column], alignment: .leading, spacing: 24) {
            ForEach(listings) { listing in
                MarketServiceCard(
                    listing: listing,
                    isSaved: saved.isListingSaved(listing.id),
                    openAction: { open(listing) },
                    saveAction: { saved.toggleListing(listing) }
                )
            }
        }
    }
}

struct MarketAllEventsView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @StateObject private var model: EventsViewModel
    @State private var opened: EventListing?

    init(model: EventsViewModel) { _model = StateObject(wrappedValue: model) }

    var body: some View {
        MarketFullListPage(
            model: model,
            title: "journey.marketplace.mode.events".localized,
            prompt: "events.search".localized,
            region: $model.selectedCanton,
            isFiltered: model.isFiltered,
            reset: {
                model.selectedCategory = nil
                model.selectedCanton = nil
                model.freeOnly = false
            },
            chips: { chips },
            rows: { MarketEventRows(events: model.filteredEvents, saved: appContainer.savedItems) { opened = $0 } }
        )
        .onReceive(model.$items) { appContainer.savedItems.update($0) }
        .sheet(item: $opened) { event in
            EventDetailView(eventId: event.id, initialEvent: event)
                .presentationDetents([.large])
        }
    }

    @ViewBuilder private var chips: some View {
        MarketFilterChip(title: "common.all".localized, icon: nil, selected: model.selectedCategory == nil) { model.selectedCategory = nil }
        MarketFilterChip(title: "events.free_only".localized, icon: "gift", tint: JourneyVisual.accentText, selected: model.freeOnly) {
            model.freeOnly.toggle()
        }
        ForEach(EventCategory.allCases) { category in
            MarketFilterChip(title: category.displayName, icon: category.icon, tint: category.swatch.ink, selected: model.selectedCategory == category) {
                model.selectedCategory = category
            }
        }
    }
}

struct MarketEventRows: View {
    let events: [EventListing]
    @ObservedObject var saved: SavedItemsService
    let open: (EventListing) -> Void

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(events) { event in
                MarketEventRow(
                    event: event,
                    isSaved: saved.isEventSaved(event.id),
                    showsDivider: event.id != events.last?.id,
                    open: { open(event) },
                    save: { saved.toggleEvent(event) }
                )
            }
        }
    }
}

/// Title, search and filters stay on top; the list under them goes on until everything is loaded.
private struct MarketFullListPage<Item, Chips: View, Rows: View>: View where Item: Codable & Identifiable & Sendable, Item.ID == String {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: MarketListModel<Item>
    let title: String
    let prompt: String
    @Binding var region: String?
    let isFiltered: Bool
    let reset: () -> Void
    @ViewBuilder let chips: Chips
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                PostingHeader(title, closeIcon: "chevron.left", closeLabel: "common.back".localized) { dismiss() } trailing: { EmptyView() }
                MarketSearchField(text: $model.searchText, prompt: prompt)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        MarketRegionMenu(region: $region)
                        chips
                    }
                }
                .scrollClipDisabled()
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) { list }
                    .padding(.horizontal, Editorial.pagePadding)
                    .padding(.top, 10)
                    .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable { await model.refresh() }
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .tint(JourneyVisual.accentText)
        .interactiveSwipeBackEnabled()
        .task { if model.loadedAt == nil { await model.refresh() } }
        .onChange(of: model.filter) { Task { await model.applyFilters() } }
        .onChange(of: model.searchText) { model.searchChanged() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("marketplace.full_list")
    }

    @ViewBuilder private var list: some View {
        if model.isUnavailable {
            MarketUnavailableCard { Task { await model.refresh() } }
        } else if model.isFirstLoad {
            SkeletonList(rows: 5)
        } else if model.visibleItems.isEmpty, !model.hasMore {
            MarketNothingFoundCard(reset: model.isSearching || isFiltered ? resetAll : nil)
        } else {
            MarketOfflineNote(text: model.staleText)
            if let count = model.count, count > 0 {
                EditorialKicker(text: "market.count".localized(with: count))
                    .padding(.bottom, 14)
            }
            rows
            continuation
        }
    }

    private func resetAll() {
        model.searchText = ""
        reset()
    }

    @ViewBuilder private var continuation: some View {
        if model.hasFailedToContinue {
            HStack(spacing: 12) {
                Text("market.more_failed".localized)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                Spacer(minLength: 8)
                Button("common.retry".localized) { Task { await model.loadMore() } }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(minHeight: 44)
            }
            .padding(.top, 16)
        } else if model.hasMore, model.error == nil {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 64)
                // Runs when it scrolls into sight, and once more when a page was too short to push it out.
                .task(id: model.isLoading) { await model.loadMore() }
        }
    }
}

/// "Whole country", or one canton or federal state.
private struct MarketRegionMenu: View {
    @Binding var region: String?

    private var country: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }

    var body: some View {
        let areas = CountryCatalog.subdivisions(for: country)
        let name = areas.first { $0.code == region }?.name
        Menu {
            Picker(country.subdivisionTitle, selection: $region) {
                Text("country.whole_country".localized).tag(String?.none)
                ForEach(areas) { Text($0.name).tag(String?.some($0.code)) }
            }
        } label: {
            MarketChipLabel(title: name ?? "country.whole_country".localized, icon: "mappin.and.ellipse", selected: name != nil, isMenu: true)
        }
        .accessibilityLabel(country.subdivisionTitle)
        .accessibilityValue(name ?? "country.whole_country".localized)
        .accessibilityIdentifier("marketplace.region")
    }
}

// MARK: - States

/// Under the first few of a section.
struct MarketShowAllButton: View {
    let count: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("home.see_all".localized)
                if let count, count > 0 {
                    Text("\(count)")
                        .monospacedDigit()
                        .foregroundColor(JourneyVisual.secondaryText)
                }
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .bold))
                    .accessibilityHidden(true)
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(JourneyVisual.primaryText)
            .frame(maxWidth: .infinity, minHeight: 50)
            .overlay(Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .padding(.top, 24)
    }
}

/// The list did not come and there is no copy of it on the phone.
struct MarketUnavailableCard: View {
    @ObservedObject private var network = GlobalNetworkMonitor.shared
    let retry: () -> Void

    var body: some View {
        MascotEmptyState(
            title: (network.isOnline ? "business.directory.error_title" : "jobs.state.offline.title").localized,
            subtitle: (network.isOnline ? "business.directory.error_subtitle" : "jobs.state.offline.text").localized,
            actionTitle: "common.retry".localized,
            actionIdentifier: "marketplace.retry",
            spot: .offline,
            action: retry
        )
    }
}

struct MarketNothingFoundCard: View {
    let reset: (() -> Void)?

    var body: some View {
        MascotEmptyState(
            title: "jobs.state.none.title".localized,
            subtitle: reset == nil ? nil : "jobs.state.none.text".localized,
            actionTitle: reset == nil ? nil : "market.search.reset".localized,
            actionIdentifier: "marketplace.reset",
            spot: .noResults,
            action: reset
        )
    }
}
