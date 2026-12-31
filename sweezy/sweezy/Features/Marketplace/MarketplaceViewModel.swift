import Foundation

/// Services or goods.
@MainActor
final class MarketplaceViewModel: MarketListModel<ServiceListing> {
    @Published var selectedCategory: ServiceCategory?
    @Published var selectedItemCategory: ItemCategory?
    @Published var selectedCanton: String?

    let listingType: ListingType

    init(
        listingType: ListingType = .service,
        initialCategory: ServiceCategory? = nil,
        initialItemCategory: ItemCategory? = nil,
        initialCanton: String? = nil,
        cacheFolder: URL = MarketCache.folder
    ) {
        self.listingType = listingType
        super.init(cacheFolder: cacheFolder)
        selectedCategory = initialCategory
        selectedItemCategory = initialItemCategory
        selectedCanton = initialCanton
    }

    var listings: [ServiceListing] { items }
    var filteredListings: [ServiceListing] { visibleItems }
    var isFiltered: Bool { !filter.isEmpty }

    func loadListings(refresh: Bool = false) async {
        if refresh { await self.refresh() } else { await loadMore() }
    }

    private var category: String? { listingType == .item ? selectedItemCategory?.rawValue : selectedCategory?.rawValue }
    private var region: String? { selectedCanton == "all" ? nil : selectedCanton }

    override var kind: String { listingType.rawValue }
    override var filter: String { [category, region].compactMap(\.self).joined(separator: "|") }

    override func fetch(page: Int, perPage: Int, search: String?) async throws -> Page {
        let answer = try await APIClient.fetchListings(
            category: category, canton: region, listingType: listingType, search: search, page: page, perPage: perPage
        )
        return Page(items: answer.items, pages: answer.pages, total: answer.total)
    }

    override func fitsFilter(_ item: ServiceListing) -> Bool {
        (category == nil || item.rawCategory == category) && (region == nil || item.subdivisionCode == region)
    }

    override func searchableText(_ item: ServiceListing) -> [String] { [item.title, item.description, item.authorName] }
}
