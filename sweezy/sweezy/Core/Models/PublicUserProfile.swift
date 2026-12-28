import Foundation

struct PublicProfileListing: Codable, Identifiable, Equatable {
    let id: String
    let listingType: String
    let title: String
    let category: String
    let canton: String
    let priceInfo: String?
    let priceCHF: Int?
    let isFree: Bool
    let imageURLs: [String]
    let isVerified: Bool
    let countryCode: String?
    let subdivisionCode: String?
    let priceMinor: Int?
    let currencyCode: String?

    private enum CodingKeys: String, CodingKey {
        case id, title, category, canton
        case countryCode = "country_code"
        case subdivisionCode = "subdivision_code"
        case priceMinor = "price_minor"
        case currencyCode = "currency_code"
        case listingType = "listing_type"
        case priceInfo = "price_info"
        case priceCHF = "price_chf"
        case isFree = "is_free"
        case imageURLs = "image_urls"
        case isVerified = "is_verified"
    }
}

struct PublicUserProfile: Codable, Identifiable, Equatable {
    let userID: String
    let displayName: String
    let initials: String
    let avatarURL: String?
    let registeredMonth: String
    let isVerified: Bool
    let trustBadges: [String]
    let averageRating: Double?
    let reviewCount: Int
    let activeListings: [PublicProfileListing]
    let viewerHasBlocked: Bool

    var id: String { userID }

    private enum CodingKeys: String, CodingKey {
        case initials
        case userID = "user_id"
        case displayName = "display_name"
        case avatarURL = "avatar_url"
        case registeredMonth = "registered_month"
        case isVerified = "is_verified"
        case trustBadges = "trust_badges"
        case averageRating = "average_rating"
        case reviewCount = "review_count"
        case activeListings = "active_listings"
        case viewerHasBlocked = "viewer_has_blocked"
    }
}

// MARK: - What the page shows

extension PublicProfileListing {
    var type: ListingType { ListingType(rawValue: listingType) ?? .service }

    var coverURL: URL? { imageURLs.first.flatMap(APIClient.resolveMediaURL) }

    private var country: ResidenceCountry { ResidenceCountry(rawValue: countryCode ?? "CH") ?? .switzerland }

    private var area: String { subdivisionCode ?? canton }

    var placeText: String {
        area == "all" ? "country.whole_country".localized : CountryCatalog.subdivisionName(country: country, code: area)
    }

    /// There is an amount to show, not only "by arrangement".
    var hasAmount: Bool { isFree || priceMinor != nil || priceCHF != nil || priceInfo?.contains(where: \.isNumber) == true }

    var priceText: String {
        if isFree { return "marketplace.price.free".localized }
        if let priceInfo, !priceInfo.isEmpty {
            // Some authors type only the number.
            let isPlainNumber = priceInfo.allSatisfy { $0.isNumber || "' .,".contains($0) }
            return isPlainNumber ? "\(currencyCode ?? "CHF") \(priceInfo)" : ServiceListing.localizedPriceInfo(priceInfo)
        }
        if let priceMinor { return CountryCatalog.currency(priceMinor, country: country) }
        if let priceCHF { return "\(currencyCode ?? "CHF") \(priceCHF)" }
        return "journey.marketplace.negotiable_price".localized
    }

    /// Artwork of the app for an offer without a photo.
    var fallbackAsset: String {
        guard type == .service else { return "cityhub-zurich-kreis4" }
        return ServiceListing.fallbackAsset(for: ServiceCategory(rawValue: category) ?? .other, id: id)
    }
}

extension PublicUserProfile {
    var offersBothKinds: Bool { Set(activeListings.map(\.type)).count > 1 }

    private var places: [String] {
        activeListings.reduce(into: []) { if !$0.contains($1.placeText) { $0.append($1.placeText) } }
    }

    var hasSeveralPlaces: Bool { places.count > 1 }

    /// The one place of all offers; with several places each offer names its own.
    var placeText: String? { places.count == 1 ? places[0] : nil }

    /// "2026-10" from the server as a month a person reads: "жовт. 2026".
    func memberSince(locale: Locale) -> String? {
        let parts = registeredMonth.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2, (1...12).contains(parts[1]),
              let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: 15))
        else { return nil }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = locale
        formatter.dateFormat = "LLL yyyy"
        return formatter.string(from: date)
    }
}

#if DEBUG
extension PublicUserProfile {
    /// Nobody real: for the page the UI tests look at.
    static func sample() -> PublicUserProfile {
        func listing(_ id: String, _ type: String, _ title: String, _ category: String, _ more: [String: Any]) -> [String: Any] {
            ["id": id, "listing_type": type, "title": title, "category": category, "canton": "TG", "country_code": "CH",
             "subdivision_code": "TG", "currency_code": "CHF", "is_free": false, "image_urls": [String](), "is_verified": true]
                .merging(more) { $1 }
        }
        let lake = ServiceListing.samplePhoto("cityhub-zurich-lake"), garden = ServiceListing.samplePhoto("cityhub-zurich-chinagarten")
        let fields: [String: Any] = [
            "user_id": "sample", "display_name": "Олена", "initials": "О", "registered_month": "2026-10", "is_verified": true,
            "trust_badges": ["verified"], "average_rating": 4.8, "review_count": 12, "viewer_has_blocked": false,
            "active_listings": [
                listing("moving", "service", "Допоможу з переїздом по всій Швейцарії", "moving", ["price_info": "За домовленістю"]),
                listing("tutor", "service", "Німецька для початківців онлайн", "tutoring", ["price_info": "35 CHF/год"]),
                listing("hair", "service", "Стрижка та укладка вдома", "beauty", ["price_info": "За домовленістю"]),
                listing("sofa", "item", "Кутовий диван зі спальним місцем", "furniture", ["price_chf": 250, "price_minor": 25000, "image_urls": [garden, lake]]),
                listing("stroller", "item", "Дитячий візочок", "kids", ["is_free": true, "image_urls": [lake]])
            ]
        ]
        // The fields above are complete, so this cannot fail.
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(PublicUserProfile.self, from: JSONSerialization.data(withJSONObject: fields))
    }
}
#endif
