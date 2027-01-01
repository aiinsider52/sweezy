import Foundation

/// Everything typed into the form of a new service or item.
struct ListingForm: PostingForm {
    struct Photo: Codable, Equatable {
        let id: String
        let path: String?
    }

    var photos: [Photo] = []
    var title = ""
    var about = ""
    var category: ServiceCategory?
    var itemCategory: ItemCategory?
    var region = APIClient.subdivisionCode
    var priceInfo = ""
    var amount = ""
    var isFree = false
    var condition: ItemCondition? = .used
    var negotiable = false
    var contactType: ContactType = .telegram
    var contactValue = ""
    var authorName = ""

    var isBlank: Bool { photos.isEmpty && [title, about, priceInfo, amount, contactValue, authorName].allSatisfy { $0.trimmed.isEmpty } }
}

/// A listing that was sent already, opened again on what the server lets its author change.
/// Category, contact and the name of the author stay as they were sent.
struct ListingDraft: Equatable {
    enum Part: CaseIterable {
        case photos, title, about, price, condition, region
    }

    /// The longest texts the server takes.
    enum Limit {
        static let title = 100
        static let about = 1000
        static let price = 100
        static let amount = 1_000_000
        static let photos = 6
    }

    static let shortestAbout = 20

    /// Goods have an amount and a condition, services a price in the author's own words.
    let isItem: Bool
    let currency: String
    var photos: [ListingPhoto]
    var title: String
    var about: String
    var priceInfo: String
    var amountText: String
    var isFree: Bool
    var negotiable: Bool
    var condition: ItemCondition?
    var region: String

    init(listing: ServiceListing) {
        isItem = listing.listingType == .item
        currency = listing.currencyCode
        photos = listing.imageURLs.map(ListingPhoto.init(path:))
        title = listing.title
        about = listing.description
        priceInfo = listing.priceInfo ?? ""
        amountText = (listing.priceMinor.map { $0 / 100 } ?? listing.priceChf).map(String.init) ?? ""
        isFree = listing.isFree
        negotiable = listing.negotiable
        condition = listing.condition
        region = listing.subdivisionCode
    }

    var amount: Int? { Int(amountText) }

    /// Whether there is a price to show, "free" included.
    var isPriced: Bool { isItem ? isFree || amount != nil : priceInfo.nilIfBlank != nil }

    /// The price as others see it.
    var priceTag: String {
        guard isItem else {
            return priceInfo.nilIfBlank.map(ServiceListing.localizedPriceInfo) ?? "marketplace.create.price_on_request".localized
        }
        if isFree { return "marketplace.price.free".localized }
        return amount.map { "\(currency) \($0.formatted())" } ?? "marketplace.create.price_needed".localized
    }

    /// What goes with the price of goods: "Used · negotiable".
    var priceNotes: [String] {
        guard isItem else { return [] }
        return [condition?.displayName, negotiable && !isFree ? "marketplace.price.negotiable".localized : nil].compactMap(\.self)
    }

    func changedParts(from original: ListingDraft) -> [Part] {
        Part.allCases.filter { part in
            switch part {
            case .photos: return photos != original.photos
            case .title: return title.nilIfBlank != original.title.nilIfBlank
            case .about: return about.nilIfBlank != original.about.nilIfBlank
            case .price:
                guard isItem else { return priceInfo.nilIfBlank != original.priceInfo.nilIfBlank }
                return isFree != original.isFree || (!isFree && (amount != original.amount || negotiable != original.negotiable))
            case .condition: return condition != original.condition
            case .region: return region != original.region
            }
        }
    }

    /// The first change that cannot be saved. What was not touched never stands in the way.
    func problem(from original: ListingDraft) -> Part? {
        changedParts(from: original).first { part in
            switch part {
            case .title: return (title.nilIfBlank?.count ?? 0) < 3
            case .about: return (about.nilIfBlank?.count ?? 0) < Self.shortestAbout
            case .price: return isItem && !isPriced
            case .photos, .condition, .region: return false
            }
        }
    }

    /// Only what was changed. Picked photos have to be uploaded before.
    func update(from original: ListingDraft) -> ServiceListingUpdate {
        var update = ServiceListingUpdate()
        for part in changedParts(from: original) {
            switch part {
            case .photos: update.imageURLs = photos.compactMap(\.path)
            case .title: update.title = title.nilIfBlank
            case .about: update.description = about.nilIfBlank
            case .price:
                if !isItem {
                    update.priceInfo = priceInfo.nilIfBlank ?? ""
                } else {
                    update.price = isFree ? .free : amount.map(ItemPrice.amount)
                    update.negotiable = !isFree && negotiable
                }
            case .condition: update.condition = condition
            case .region: update.subdivisionCode = region
            }
        }
        return update
    }
}
