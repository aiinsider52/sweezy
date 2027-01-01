import Foundation
import SwiftUI

// MARK: - Service Category

enum ServiceCategory: String, Codable, CaseIterable, Identifiable {
    case translation, documents, tutoring, it, beauty,
         cleaning, accounting, legal, childcare, moving, repair, other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .translation: return "marketplace.category.translation".localized
        case .documents:   return "marketplace.category.documents".localized
        case .tutoring:    return "marketplace.category.tutoring".localized
        case .it:          return "marketplace.category.it".localized
        case .beauty:      return "marketplace.category.beauty".localized
        case .cleaning:    return "marketplace.category.cleaning".localized
        case .accounting:  return "marketplace.category.accounting".localized
        case .legal:       return "marketplace.category.legal".localized
        case .childcare:   return "marketplace.category.childcare".localized
        case .moving:      return "marketplace.category.moving".localized
        case .repair:      return "marketplace.category.repair".localized
        case .other:       return "marketplace.category.other".localized
        }
    }

    var icon: String {
        switch self {
        case .translation: return "character.book.closed.fill"
        case .documents:   return "doc.text.fill"
        case .tutoring:    return "graduationcap.fill"
        case .it:          return "desktopcomputer"
        case .beauty:      return "sparkles"
        case .cleaning:    return "bubbles.and.sparkles.fill"
        case .accounting:  return "chart.bar.doc.horizontal.fill"
        case .legal:       return "scale.3d"
        case .childcare:   return "figure.and.child.holdinghands"
        case .moving:      return "shippingbox.fill"
        case .repair:      return "wrench.and.screwdriver.fill"
        case .other:       return "ellipsis.circle.fill"
        }
    }

    /// Brand paper/ink pair; `color` stays for call sites that only need a tint.
    var swatch: JourneyCategorySwatch {
        switch self {
        case .translation: return JourneyCategoryPalette.sky
        case .documents:   return JourneyCategoryPalette.sky
        case .tutoring:    return JourneyCategoryPalette.lilac
        case .it:          return JourneyCategoryPalette.teal
        case .beauty:      return JourneyCategoryPalette.coral
        case .cleaning:    return JourneyCategoryPalette.teal
        case .accounting:  return JourneyCategoryPalette.sand
        case .legal:       return JourneyCategoryPalette.graphite
        case .childcare:   return JourneyCategoryPalette.coral
        case .moving:      return JourneyCategoryPalette.sand
        case .repair:      return JourneyCategoryPalette.lime
        case .other:       return JourneyCategoryPalette.graphite
        }
    }

    var color: Color { swatch.ink }
}

// MARK: - Listing Type

enum ListingType: String, Codable, Identifiable {
    case service, item

    var id: String { rawValue }
}

// MARK: - Item Category (goods marketplace)

enum ItemCategory: String, Codable, CaseIterable, Identifiable {
    case furniture, electronics, kids, clothing, home, sports, books, free, other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .furniture:   return "marketplace.item_category.furniture".localized
        case .electronics: return "marketplace.item_category.electronics".localized
        case .kids:        return "marketplace.item_category.kids".localized
        case .clothing:    return "marketplace.item_category.clothing".localized
        case .home:        return "marketplace.item_category.home".localized
        case .sports:      return "marketplace.item_category.sports".localized
        case .books:       return "marketplace.item_category.books".localized
        case .free:        return "marketplace.item_category.free".localized
        case .other:       return "marketplace.category.other".localized
        }
    }

    var icon: String {
        switch self {
        case .furniture:   return "sofa.fill"
        case .electronics: return "laptopcomputer"
        case .kids:        return "stroller.fill"
        case .clothing:    return "tshirt.fill"
        case .home:        return "house.fill"
        case .sports:      return "figure.run"
        case .books:       return "books.vertical.fill"
        case .free:        return "gift.fill"
        case .other:       return "ellipsis.circle.fill"
        }
    }

    var swatch: JourneyCategorySwatch {
        switch self {
        case .furniture:   return JourneyCategoryPalette.sand
        case .electronics: return JourneyCategoryPalette.sky
        case .kids:        return JourneyCategoryPalette.coral
        case .clothing:    return JourneyCategoryPalette.lilac
        case .home:        return JourneyCategoryPalette.teal
        case .sports:      return JourneyCategoryPalette.lime
        case .books:       return JourneyCategoryPalette.sand
        case .free:        return JourneyCategoryPalette.lime
        case .other:       return JourneyCategoryPalette.graphite
        }
    }

    var color: Color { swatch.ink }
}

// MARK: - Item Condition

enum ItemCondition: String, Codable, CaseIterable, Identifiable {
    case new
    case likeNew = "like_new"
    case used

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .new:     return "marketplace.condition.new".localized
        case .likeNew: return "marketplace.condition.like_new".localized
        case .used:    return "marketplace.condition.used".localized
        }
    }
}

// MARK: - Contact Type

enum ContactType: String, Codable, CaseIterable, Identifiable {
    case telegram, whatsapp, email, phone
    /// Official page of a public event (markets, concerts). Set by Sweezy, not offered in the create forms.
    case website

    /// What people can pick when they post a listing or an event.
    static let userSelectable: [ContactType] = [.telegram, .whatsapp, .email, .phone]

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .telegram:  return "Telegram"
        case .whatsapp:  return "WhatsApp"
        case .email:     return "Email"
        case .phone:     return "marketplace.contact.phone".localized
        case .website:   return "marketplace.contact.website".localized
        }
    }

    var icon: String {
        switch self {
        case .telegram:  return "paperplane.fill"
        case .whatsapp:  return "phone.bubble.fill"
        case .email:     return "envelope.fill"
        case .phone:     return "phone.fill"
        case .website:   return "safari.fill"
        }
    }

    var placeholder: String {
        switch self {
        case .telegram:  return "@username"
        case .whatsapp:  return "+41 79 123 45 67"
        case .email:     return "email@example.com"
        case .phone:     return "+41 79 123 45 67"
        case .website:   return "https://"
        }
    }
}

// MARK: - Listing Status

/// Where a listing or an event stands with the review.
enum ListingStatus: String, Codable {
    case pending, approved, rejected
}

// MARK: - Service Listing

struct ServiceListing: Codable, Identifiable, Equatable {
    let id: String
    let listingType: ListingType
    let title: String
    let description: String
    /// Raw category string from backend — ServiceCategory for services, ItemCategory for items
    let rawCategory: String
    var category: ServiceCategory { ServiceCategory(rawValue: rawCategory) ?? .other }
    let canton: String
    let countryCode: String
    let subdivisionCode: String
    let priceInfo: String?
    let priceChf: Int?
    let priceMinor: Int?
    let currencyCode: String
    let isFree: Bool
    let condition: ItemCondition?
    let negotiable: Bool
    let contactType: ContactType
    let contactValue: String?
    let imageURLs: [String]
    let authorID: String?
    let authorName: String
    let status: ListingStatus
    let viewCount: Int
    let rejectionReason: String?
    let isVerified: Bool
    let isFeatured: Bool
    let featuredUntil: Date?
    let trustLevel: String
    let partnerLabel: String?
    let moderationNotes: String?
    let isExpert: Bool
    let expertSpecialty: String?
    let expertLanguages: [String]
    let responseTimeHours: Int?
    let expertBio: String?
    let reportCount: Int
    let lastModeratedAt: Date?
    let createdAt: Date?
    let updatedAt: Date?

    private enum CodingKeys: String, CodingKey {
        case id, title, description, canton, negotiable, condition
        case countryCode = "country_code"
        case subdivisionCode = "subdivision_code"
        case rawCategory = "category"
        case listingType = "listing_type"
        case priceInfo = "price_info"
        case priceChf = "price_chf"
        case priceMinor = "price_minor"
        case currencyCode = "currency_code"
        case isFree = "is_free"
        case contactType = "contact_type"
        case contactValue = "contact_value"
        case imageURLs = "image_urls"
        case authorID = "author_id"
        case authorName = "author_name"
        case status
        case viewCount = "view_count"
        case rejectionReason = "rejection_reason"
        case isVerified = "is_verified"
        case isFeatured = "is_featured"
        case featuredUntil = "featured_until"
        case trustLevel = "trust_level"
        case partnerLabel = "partner_label"
        case moderationNotes = "moderation_notes"
        case isExpert = "is_expert"
        case expertSpecialty = "expert_specialty"
        case expertLanguages = "expert_languages"
        case responseTimeHours = "response_time_hours"
        case expertBio = "expert_bio"
        case reportCount = "report_count"
        case lastModeratedAt = "last_moderated_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        listingType = (try? c.decode(ListingType.self, forKey: .listingType)) ?? .service
        title = try c.decode(String.self, forKey: .title)
        description = try c.decode(String.self, forKey: .description)
        rawCategory = (try? c.decode(String.self, forKey: .rawCategory)) ?? "other"
        canton = try c.decode(String.self, forKey: .canton)
        countryCode = (try? c.decode(String.self, forKey: .countryCode)) ?? "CH"
        subdivisionCode = (try? c.decode(String.self, forKey: .subdivisionCode)) ?? canton
        priceInfo = try? c.decode(String.self, forKey: .priceInfo)
        priceChf = try? c.decode(Int.self, forKey: .priceChf)
        priceMinor = try? c.decode(Int.self, forKey: .priceMinor)
        currencyCode = (try? c.decode(String.self, forKey: .currencyCode)) ?? "CHF"
        isFree = (try? c.decode(Bool.self, forKey: .isFree)) ?? false
        condition = try? c.decode(ItemCondition.self, forKey: .condition)
        negotiable = (try? c.decode(Bool.self, forKey: .negotiable)) ?? false
        contactType = (try? c.decode(ContactType.self, forKey: .contactType)) ?? .telegram
        contactValue = try? c.decode(String.self, forKey: .contactValue)
        imageURLs = (try? c.decode([String].self, forKey: .imageURLs)) ?? []
        authorID = try? c.decode(String.self, forKey: .authorID)
        authorName = (try? c.decode(String.self, forKey: .authorName)) ?? "—"
        status = (try? c.decode(ListingStatus.self, forKey: .status)) ?? .pending
        viewCount = (try? c.decode(Int.self, forKey: .viewCount)) ?? 0
        rejectionReason = try? c.decode(String.self, forKey: .rejectionReason)
        isVerified = (try? c.decode(Bool.self, forKey: .isVerified)) ?? false
        isFeatured = (try? c.decode(Bool.self, forKey: .isFeatured)) ?? false
        if let raw = try? c.decode(String.self, forKey: .featuredUntil) {
            featuredUntil = Self.parseDate(raw)
        } else {
            featuredUntil = nil
        }
        trustLevel = (try? c.decode(String.self, forKey: .trustLevel)) ?? "community"
        partnerLabel = try? c.decode(String.self, forKey: .partnerLabel)
        moderationNotes = try? c.decode(String.self, forKey: .moderationNotes)
        isExpert = (try? c.decode(Bool.self, forKey: .isExpert)) ?? false
        expertSpecialty = try? c.decode(String.self, forKey: .expertSpecialty)
        expertLanguages = (try? c.decode([String].self, forKey: .expertLanguages)) ?? []
        responseTimeHours = try? c.decode(Int.self, forKey: .responseTimeHours)
        expertBio = try? c.decode(String.self, forKey: .expertBio)
        reportCount = (try? c.decode(Int.self, forKey: .reportCount)) ?? 0

        if let raw = try? c.decode(String.self, forKey: .createdAt) {
            createdAt = Self.parseDate(raw)
        } else {
            createdAt = nil
        }
        if let raw = try? c.decode(String.self, forKey: .updatedAt) {
            updatedAt = Self.parseDate(raw)
        } else {
            updatedAt = nil
        }
        if let raw = try? c.decode(String.self, forKey: .lastModeratedAt) {
            lastModeratedAt = Self.parseDate(raw)
        } else {
            lastModeratedAt = nil
        }
    }

    private static func parseDate(_ raw: String) -> Date? {
        ServerDate.parse(raw)
    }

    static func == (lhs: ServiceListing, rhs: ServiceListing) -> Bool {
        lhs.id == rhs.id
    }

    var trustBadges: [(text: String, color: Color)] {
        var badges: [(String, Color)] = []
        if isFeatured {
            badges.append((partnerLabel?.isEmpty == false ? partnerLabel! : "marketplace.badge.partner".localized, .orange))
        }
        if isVerified {
            badges.append(("marketplace.badge.verified".localized, .blue))
        }
        return badges
    }

    var expertSpecialtyEnum: ExpertSpecialty? {
        guard let raw = expertSpecialty else { return nil }
        return ExpertSpecialty(rawValue: raw)
    }

    var itemCategory: ItemCategory? {
        guard listingType == .item else { return nil }
        return ItemCategory(rawValue: rawCategory) ?? .other
    }

    // Unified category display helpers (work for both services and items)
    var categoryDisplayName: String { itemCategory?.displayName ?? category.displayName }
    var categoryIcon: String { itemCategory?.icon ?? category.icon }
    var categoryColor: Color { itemCategory?.color ?? category.color }
    var categorySwatch: JourneyCategorySwatch { itemCategory?.swatch ?? category.swatch }

    /// Authors type the price as free text, often a stock phrase in their own language
    /// ("За домовленістю"). Show stock phrases in the app language; keep everything else as typed.
    static func localizedPriceInfo(_ text: String) -> String {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
            .lowercased()
        let negotiable: Set<String> = [
            "за домовленістю", "ціна за домовленістю", "договірна", "договірна ціна", "за договорённостью",
            "по договорённости", "по договоренности", "договорная", "nach vereinbarung", "preis nach vereinbarung",
            "auf anfrage", "preis auf anfrage", "verhandlungsbasis", "vb", "by arrangement", "negotiable",
            "price on request", "on request", "sur demande", "à discuter",
        ]
        let free: Set<String> = ["безкоштовно", "бесплатно", "kostenlos", "gratis", "free", "gratuit"]
        if negotiable.contains(key) { return "journey.marketplace.negotiable_price".localized }
        if free.contains(key) { return "marketplace.price.free".localized }
        return text
    }

    /// Country-aware price with legacy CHF fallback.
    var priceDisplay: String? {
        switch listingType {
        case .item:
            if isFree { return "marketplace.price.free".localized }
            if let priceMinor {
                let country = ResidenceCountry(rawValue: countryCode) ?? .switzerland
                return CountryCatalog.currency(priceMinor, country: country)
            }
            guard let priceChf else { return nil }
            return "\(currencyCode) \(priceChf)"
        case .service:
            if let priceInfo, !priceInfo.isEmpty { return Self.localizedPriceInfo(priceInfo) }
            if let priceMinor {
                let country = ResidenceCountry(rawValue: countryCode) ?? .switzerland
                return CountryCatalog.currency(priceMinor, country: country)
            }
            return nil
        }
    }

    var freshnessDate: Date? { lastModeratedAt ?? updatedAt ?? createdAt }

    var freshnessText: String {
        guard let date = freshnessDate else { return "Дата актуальності не вказана".localized }
        let days = max(0, Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0)
        if days == 0 { return "Перевірено сьогодні".localized }
        if days == 1 { return "Перевірено вчора".localized }
        return "Перевірено %@ дн. тому".localized(with: "\(days)")
    }

    var isStale: Bool {
        guard let date = freshnessDate else { return true }
        return date < Calendar.current.date(byAdding: .day, value: -45, to: Date())!
    }
}

// MARK: - Create Payload

struct ServiceListingCreate: Codable {
    var listingType: ListingType = .service
    var title: String
    var description: String
    /// Raw category value: ServiceCategory for services, ItemCategory for items
    var category: String
    var canton: String
    var countryCode: String = APIClient.countryCode
    var subdivisionCode: String = APIClient.subdivisionCode
    var priceInfo: String?
    var priceChf: Int?
    var priceMinor: Int?
    var currencyCode: String = APIClient.countryCode == "CH" ? "CHF" : "EUR"
    var isFree: Bool = false
    var condition: ItemCondition?
    var negotiable: Bool = false
    var contactType: ContactType
    var contactValue: String
    var authorName: String
    var imageURLs: [String]

    private enum CodingKeys: String, CodingKey {
        case title, description, category, canton, negotiable, condition
        case countryCode = "country_code"
        case subdivisionCode = "subdivision_code"
        case listingType = "listing_type"
        case priceInfo = "price_info"
        case priceChf = "price_chf"
        case priceMinor = "price_minor"
        case currencyCode = "currency_code"
        case isFree = "is_free"
        case contactType = "contact_type"
        case contactValue = "contact_value"
        case authorName = "author_name"
        case imageURLs = "image_urls"
    }
}

/// What goods cost.
enum ItemPrice: Equatable {
    case free
    /// In whole francs or euros.
    case amount(Int)
}

/// Only what is set is sent; the server leaves the rest as it is.
struct ServiceListingUpdate: Encodable, Equatable {
    var title: String?
    var description: String?
    /// The price of a service in the author's words. Empty removes it.
    var priceInfo: String?
    var price: ItemPrice?
    var condition: ItemCondition?
    var negotiable: Bool?
    var subdivisionCode: String?
    var imageURLs: [String]?

    private enum CodingKeys: String, CodingKey {
        case title, description, negotiable, condition
        case priceInfo = "price_info"
        case priceChf = "price_chf"
        case priceMinor = "price_minor"
        case isFree = "is_free"
        case subdivisionCode = "subdivision_code"
        case imageURLs = "image_urls"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(condition, forKey: .condition)
        try container.encodeIfPresent(negotiable, forKey: .negotiable)
        try container.encodeIfPresent(subdivisionCode, forKey: .subdivisionCode)
        try container.encodeIfPresent(imageURLs, forKey: .imageURLs)
        if let priceInfo {
            if priceInfo.isEmpty { try container.encodeNil(forKey: .priceInfo) } else { try container.encode(priceInfo, forKey: .priceInfo) }
        }
        // The amount is kept twice, and the app shows the smaller unit: one without the other changes nothing.
        switch price {
        case .free:
            try container.encode(true, forKey: .isFree)
            try container.encodeNil(forKey: .priceChf)
            try container.encodeNil(forKey: .priceMinor)
        case .amount(let amount):
            try container.encode(false, forKey: .isFree)
            try container.encode(amount, forKey: .priceChf)
            try container.encode(amount * 100, forKey: .priceMinor)
        case nil:
            break
        }
    }
}

// MARK: - Paginated Response

struct ServiceListingPage: Decodable {
    let items: [ServiceListing]
    let total: Int
    let page: Int
    let perPage: Int
    let pages: Int

    private enum CodingKeys: String, CodingKey {
        case items, total, page
        case perPage = "per_page"
        case pages
    }
}

struct MarketplaceProClient: Decodable, Identifiable {
    let conversationID: String
    let displayName: String
    let listingTitle: String
    let lastMessagePreview: String?
    let lastMessageAt: Date?
    var id: String { conversationID }
    enum CodingKeys: String, CodingKey {
        case conversationID = "conversation_id"
        case displayName = "display_name"
        case listingTitle = "listing_title"
        case lastMessagePreview = "last_message_preview"
        case lastMessageAt = "last_message_at"
    }
}

struct MarketplaceProDashboard: Decodable {
    let totalListings, activeListings, totalViews, inquiries, publicationLimit: Int
    let proBadge: Bool
    let clients: [MarketplaceProClient]
    enum CodingKeys: String, CodingKey {
        case clients
        case totalListings = "total_listings"
        case activeListings = "active_listings"
        case totalViews = "total_views"
        case inquiries
        case publicationLimit = "publication_limit"
        case proBadge = "pro_badge"
    }
}

// MARK: - Swiss Cantons

enum SwissCanton {
    static let all: [(code: String, name: String)] = [
        ("all", "marketplace.canton.all".localized),
        ("ZH", "Zürich"), ("BE", "Bern"), ("LU", "Luzern"),
        ("UR", "Uri"), ("SZ", "Schwyz"), ("OW", "Obwalden"),
        ("NW", "Nidwalden"), ("GL", "Glarus"), ("ZG", "Zug"),
        ("FR", "Fribourg"), ("SO", "Solothurn"), ("BS", "Basel-Stadt"),
        ("BL", "Basel-Landschaft"), ("SH", "Schaffhausen"), ("AR", "Appenzell A.Rh."),
        ("AI", "Appenzell I.Rh."), ("SG", "St. Gallen"), ("GR", "Graubünden"),
        ("AG", "Aargau"), ("TG", "Thurgau"), ("TI", "Ticino"),
        ("VD", "Vaud"), ("VS", "Valais"), ("NE", "Neuchâtel"),
        ("GE", "Genève"), ("JU", "Jura"),
    ]
}

extension ServiceListing {
    var primaryImageURL: URL? {
        imageURLs.first.flatMap(APIClient.resolveMediaURL)
    }

    var resolvedImageURLs: [URL] {
        imageURLs.compactMap(APIClient.resolveMediaURL)
    }

    /// Stable local artwork for listings without uploaded media.
    /// Uses category-aware pools and a deterministic ID seed, so nearby cards do not repeat one placeholder.
    var marketplaceFallbackAsset: String { Self.fallbackAsset(for: category, id: id) }

    static func fallbackAsset(for category: ServiceCategory, id: String) -> String {
        let pool: [String]
        switch category {
        case .moving, .repair, .cleaning:
            pool = ["marketplace-service-moving", "journey-place-housing", "cityhub-zurich-viadukt"]
        case .beauty:
            pool = ["marketplace-service-beauty", "cityhub-zurich-rietberg", "cityhub-zurich-kunsthaus"]
        case .childcare:
            pool = ["marketplace-service-family", "journey-place-community", "cityhub-zurich-lake"]
        case .it, .accounting:
            pool = ["marketplace-service-business", "journey-market-consultant", "journey-place-employment"]
        case .translation, .tutoring:
            pool = ["journey-place-education", "marketplace-service-business", "cityhub-zurich-landesmuseum"]
        case .documents, .legal:
            pool = ["journey-place-government", "marketplace-service-business", "cityhub-zurich-fraumuenster"]
        case .other:
            pool = ["marketplace-service-business", "marketplace-service-family", "cityhub-zurich-kreis4", "cityhub-zurich-limmat"]
        }

        let seed = id.unicodeScalars.reduce(0) { partial, scalar in
            (partial &* 31 &+ Int(scalar.value)) % pool.count
        }
        return pool[seed]
    }
}
