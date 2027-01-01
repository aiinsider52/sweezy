import Foundation

@MainActor
final class EventsViewModel: MarketListModel<EventListing> {
    @Published var selectedCategory: EventCategory?
    @Published var selectedCanton: String?
    @Published var freeOnly = false

    init(
        initialCategory: EventCategory? = nil,
        initialCanton: String? = nil,
        freeOnly: Bool = false,
        cacheFolder: URL = MarketCache.folder
    ) {
        super.init(cacheFolder: cacheFolder)
        selectedCategory = initialCategory
        selectedCanton = initialCanton
        self.freeOnly = freeOnly
    }

    var events: [EventListing] {
        get { items }
        set { items = newValue }
    }
    var filteredEvents: [EventListing] { visibleItems }
    var isFiltered: Bool { !filter.isEmpty }

    func loadEvents(refresh: Bool = false) async {
        if refresh { await self.refresh() } else { await loadMore() }
    }

    private var region: String? { selectedCanton == "all" ? nil : selectedCanton }

    override var kind: String { "event" }
    override var filter: String {
        [selectedCategory?.rawValue, region, freeOnly ? "free" : nil].compactMap(\.self).joined(separator: "|")
    }

    override func fetch(page: Int, perPage: Int, search: String?) async throws -> Page {
        let answer = try await APIClient.fetchEvents(
            category: selectedCategory, canton: region, freeOnly: freeOnly, search: search, page: page, perPage: perPage
        )
        return Page(items: answer.items, pages: answer.pages, total: answer.total)
    }

    /// The copy can be old, so what is over by now is left out as well.
    override func fitsFilter(_ item: EventListing) -> Bool {
        !item.isOver()
            && (selectedCategory == nil || item.category == selectedCategory)
            && (region == nil || item.subdivisionCode == region)
            && (!freeOnly || item.isFree)
    }

    override func searchableText(_ item: EventListing) -> [String] {
        [item.title, item.description, item.organizerName, item.city, item.venueName ?? ""]
    }
}
