import Foundation
import SwiftUI

enum EventCategory: String, Codable, CaseIterable, Identifiable {
    case community, kids, education, career, legal, health, language, culture, sports, other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .community: return "events.category.community".localized
        case .kids: return "events.category.kids".localized
        case .education: return "events.category.education".localized
        case .career: return "events.category.career".localized
        case .legal: return "events.category.legal".localized
        case .health: return "events.category.health".localized
        case .language: return "events.category.language".localized
        case .culture: return "events.category.culture".localized
        case .sports: return "events.category.sports".localized
        case .other: return "events.category.other".localized
        }
    }

    var icon: String {
        switch self {
        case .community: return "person.3.fill"
        case .kids: return "figure.and.child.holdinghands"
        case .education: return "book.closed.fill"
        case .career: return "briefcase.fill"
        case .legal: return "scale.3d"
        case .health: return "cross.case.fill"
        case .language: return "globe"
        case .culture: return "music.note.house.fill"
        case .sports: return "figure.run"
        case .other: return "calendar"
        }
    }

    var swatch: JourneyCategorySwatch {
        switch self {
        case .community: return JourneyCategoryPalette.teal
        case .kids: return JourneyCategoryPalette.coral
        case .education: return JourneyCategoryPalette.sky
        case .career: return JourneyCategoryPalette.sand
        case .legal: return JourneyCategoryPalette.graphite
        case .health: return JourneyCategoryPalette.coral
        case .language: return JourneyCategoryPalette.lime
        case .culture: return JourneyCategoryPalette.lilac
        case .sports: return JourneyCategoryPalette.lime
        case .other: return JourneyCategoryPalette.graphite
        }
    }

    var color: Color { swatch.ink }
}

struct EventListing: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let description: String
    let category: EventCategory
    let canton: String
    let countryCode: String
    let subdivisionCode: String
    let currencyCode: String
    let city: String
    let venueName: String?
    let address: String?
    let startsAt: Date?
    let endsAt: Date?
    let isFree: Bool
    let isPrivate: Bool
    let priceInfo: String?
    let contactType: ContactType
    let contactValue: String?
    let organizerName: String
    let status: ListingStatus
    let rejectionReason: String?
    let viewCount: Int
    let isVerified: Bool
    let reportCount: Int
    let lastModeratedAt: Date?
    let createdAt: Date?
    let updatedAt: Date?
    /// Paid "Recommended" slot; the server lists promoted upcoming events first.
    let isPromoted: Bool
    /// Cover photo of a curated event (https only) and its author/license line.
    let imageURL: URL?
    let imageCredit: String?
    let authorID: String?

    /// Read only: the server sends it, the app never encodes it back.
    private enum PublicLinkKeys: String, CodingKey {
        case websiteURL = "website_url"
        case imageURL = "image_url"
        case imageCredit = "image_credit"
        case authorID = "author_id"
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, description, category, canton, city, address, status
        case isPromoted = "is_promoted"
        case countryCode = "country_code"
        case subdivisionCode = "subdivision_code"
        case currencyCode = "currency_code"
        case venueName = "venue_name"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case isFree = "is_free"
        case isPrivate = "is_private"
        case priceInfo = "price_info"
        case contactType = "contact_type"
        case contactValue = "contact_value"
        case organizerName = "organizer_name"
        case rejectionReason = "rejection_reason"
        case viewCount = "view_count"
        case isVerified = "is_verified"
        case reportCount = "report_count"
        case lastModeratedAt = "last_moderated_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        description = try c.decode(String.self, forKey: .description)
        category = (try? c.decode(EventCategory.self, forKey: .category)) ?? .other
        canton = try c.decode(String.self, forKey: .canton)
        countryCode = (try? c.decode(String.self, forKey: .countryCode)) ?? "CH"
        subdivisionCode = (try? c.decode(String.self, forKey: .subdivisionCode)) ?? canton
        currencyCode = (try? c.decode(String.self, forKey: .currencyCode)) ?? "CHF"
        city = (try? c.decode(String.self, forKey: .city)) ?? ""
        venueName = try? c.decode(String.self, forKey: .venueName)
        address = try? c.decode(String.self, forKey: .address)
        isFree = (try? c.decode(Bool.self, forKey: .isFree)) ?? true
        isPrivate = (try? c.decode(Bool.self, forKey: .isPrivate)) ?? false
        priceInfo = try? c.decode(String.self, forKey: .priceInfo)
        contactType = (try? c.decode(ContactType.self, forKey: .contactType)) ?? .telegram
        // Public lists hide personal contacts; curated events still carry their official page.
        contactValue = (try? c.decode(String.self, forKey: .contactValue))
            ?? (try? decoder.container(keyedBy: PublicLinkKeys.self).decode(String.self, forKey: .websiteURL))
        organizerName = (try? c.decode(String.self, forKey: .organizerName)) ?? "—"
        status = (try? c.decode(ListingStatus.self, forKey: .status)) ?? .pending
        rejectionReason = try? c.decode(String.self, forKey: .rejectionReason)
        viewCount = (try? c.decode(Int.self, forKey: .viewCount)) ?? 0
        isVerified = (try? c.decode(Bool.self, forKey: .isVerified)) ?? false
        isPromoted = (try? c.decode(Bool.self, forKey: .isPromoted)) ?? false
        reportCount = (try? c.decode(Int.self, forKey: .reportCount)) ?? 0
        let links = try? decoder.container(keyedBy: PublicLinkKeys.self)
        if let raw = try? links?.decode(String.self, forKey: .imageURL), raw.lowercased().hasPrefix("https://") {
            imageURL = URL(string: raw)
        } else {
            imageURL = nil
        }
        imageCredit = (try? links?.decode(String.self, forKey: .imageCredit)).flatMap { $0?.isEmpty == false ? $0 : nil }
        authorID = (try? links?.decode(String.self, forKey: .authorID)) ?? nil

        if let raw = try? c.decode(String.self, forKey: .startsAt) {
            startsAt = Self.parseDate(raw)
        } else {
            startsAt = nil
        }

        if let raw = try? c.decode(String.self, forKey: .endsAt) {
            endsAt = Self.parseDate(raw)
        } else {
            endsAt = nil
        }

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
        if let date = ServerDate.parse(raw) { return date }
        // Some servers send UTC without a zone ("2026-11-19T09:00:00"); read it as UTC.
        let hasZone = raw.hasSuffix("Z") || raw.range(of: #"[+-]\d{2}:?\d{2}$"#, options: .regularExpression) != nil
        guard !hasZone else { return nil }
        return ServerDate.parse(raw + "Z")
    }
}

extension EventListing {
    /// Runs over more than one calendar day (a Christmas market, a festival).
    var isMultiDay: Bool {
        guard let start = startsAt, let end = endsAt else { return false }
        return !Calendar.current.isDate(start, inSameDayAs: end)
    }

    /// Last day of a multi-day event that has already opened and is still on.
    func runningUntil(now: Date = Date()) -> Date? {
        guard isMultiDay, let start = startsAt, let end = endsAt, start <= now, end >= now else { return nil }
        return end
    }

    /// Date for the calendar leaf: today while a market runs, otherwise the first day.
    func leafDate(now: Date = Date()) -> Date? {
        runningUntil(now: now) == nil ? startsAt : now
    }

    /// "On now · until 23 Dec" or "19 Nov – 23 Dec" for multi-day events, nil for one-day ones.
    func multiDaySchedule(locale: Locale, now: Date = Date()) -> String? {
        guard isMultiDay, let start = startsAt, let end = endsAt else { return nil }
        let short = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(locale)
        if runningUntil(now: now) != nil {
            return "journey.event.running_until".localized(with: end.formatted(short))
        }
        return "\(start.formatted(short)) – \(end.formatted(short))"
    }

    /// The last day is behind us.
    func isOver(now: Date = Date()) -> Bool {
        guard let last = endsAt ?? startsAt else { return false }
        return last < now
    }

    var freshnessDate: Date? { lastModeratedAt ?? updatedAt ?? createdAt }

    var freshnessText: String {
        guard let date = freshnessDate else { return "Дата актуальності не вказана".localized }
        let days = max(0, Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0)
        if days == 0 { return "Перевірено сьогодні".localized }
        if days == 1 { return "Перевірено вчора".localized }
        return "Перевірено %@ дн. тому".localized(with: "\(days)")
    }
}

struct EventListingCreate: Codable {
    var title: String
    var description: String
    var category: EventCategory
    var canton: String
    var countryCode: String = APIClient.countryCode
    var subdivisionCode: String = APIClient.subdivisionCode
    var currencyCode: String = APIClient.countryCode == "CH" ? "CHF" : "EUR"
    var city: String
    var venueName: String?
    var address: String?
    var startsAt: Date
    var endsAt: Date?
    var isFree: Bool
    var isPrivate: Bool = false
    var priceInfo: String?
    var contactType: ContactType
    var contactValue: String
    var organizerName: String

    private enum CodingKeys: String, CodingKey {
        case title, description, category, canton, city, address
        case countryCode = "country_code"
        case subdivisionCode = "subdivision_code"
        case currencyCode = "currency_code"
        case venueName = "venue_name"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case isFree = "is_free"
        case isPrivate = "is_private"
        case priceInfo = "price_info"
        case contactType = "contact_type"
        case contactValue = "contact_value"
        case organizerName = "organizer_name"
    }
}

/// Changes to an event. What is nil is not sent and stays as it is.
struct EventListingUpdate: Encodable, Equatable {
    var title: String?
    var description: String?
    /// Empty removes the text, and so do an empty address and price.
    var venueName: String?
    var address: String?
    var startsAt: Date?
    var endsAt: Date?
    var isFree: Bool?
    var isPrivate: Bool?
    var priceInfo: String?

    private enum CodingKeys: String, CodingKey {
        case title, description, address
        case venueName = "venue_name"
        case startsAt = "starts_at"
        case endsAt = "ends_at"
        case isFree = "is_free"
        case isPrivate = "is_private"
        case priceInfo = "price_info"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(title, forKey: .title)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(startsAt, forKey: .startsAt)
        try container.encodeIfPresent(endsAt, forKey: .endsAt)
        try container.encodeIfPresent(isFree, forKey: .isFree)
        try container.encodeIfPresent(isPrivate, forKey: .isPrivate)
        for (key, text) in [(CodingKeys.venueName, venueName), (.address, address), (.priceInfo, priceInfo)] {
            guard let text else { continue }
            if text.isEmpty { try container.encodeNil(forKey: key) } else { try container.encode(text, forKey: key) }
        }
    }
}

struct EventListingPage: Decodable {
    let items: [EventListing]
    let total: Int
    let page: Int
    let perPage: Int
    let pages: Int

    private enum CodingKeys: String, CodingKey {
        case items, total, page, pages
        case perPage = "per_page"
    }
}
