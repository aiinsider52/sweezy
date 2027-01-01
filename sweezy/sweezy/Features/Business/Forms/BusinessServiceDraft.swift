import Foundation

enum BusinessServiceField: Hashable {
    case title, price, upperPrice, about
}

/// What is typed into the form of a service.
struct BusinessServiceDraft: Equatable {
    enum Step: CaseIterable { case title, price }

    enum Pricing: CaseIterable, Hashable {
        case exact, range, agreed

        var title: String { "business.service.price.\(self)".localized }
    }

    /// Where the customer gets the service, in the words of the server.
    enum Place: String, CaseIterable, Hashable {
        case onsite, remote, mobile

        var title: String { "bm.mode.\(rawValue)".localized }
        var icon: String {
            switch self {
            case .onsite: return "house.fill"
            case .remote: return "video.fill"
            case .mobile: return "car.fill"
            }
        }
        var swatch: JourneyCategorySwatch {
            switch self {
            case .onsite: return JourneyCategoryPalette.sand
            case .remote: return JourneyCategoryPalette.sky
            case .mobile: return JourneyCategoryPalette.teal
            }
        }
    }

    enum Limit {
        static let shortestTitle = 2
        static let title = 120
        static let about = 1000
    }

    var title = ""
    var minutes = 60
    var pricing = Pricing.exact
    var amount = ""
    var upperAmount = ""
    var place = Place.onsite
    var about = ""
    var listingID: String?

    var cents: Int? { pricing == .agreed ? nil : businessCents(amount) }

    /// Nothing for "80 to 80": that is one price.
    var upperCents: Int? {
        guard pricing == .range, let upper = businessCents(upperAmount), upper != cents else { return nil }
        return upper
    }

    /// The second price of a range is below the first.
    var isUpsideDown: Bool {
        guard let cents, let upperCents else { return false }
        return upperCents < cents
    }

    /// Everything that is still open, in the order of the form.
    var missing: [BusinessServiceField] {
        var fields: [BusinessServiceField] = []
        if title.trimmed.count < Limit.shortestTitle { fields.append(.title) }
        if pricing != .agreed, cents == nil { fields.append(.price) }
        if pricing == .range, businessCents(upperAmount) == nil || isUpsideDown { fields.append(.upperPrice) }
        return fields
    }

    func isDone(_ step: Step) -> Bool {
        switch step {
        case .title: return !missing.contains(.title)
        case .price: return !missing.contains(.price) && !missing.contains(.upperPrice)
        }
    }

    func payload(category: String, currency: String) -> BusinessServicePayload {
        var payload = BusinessServicePayload()
        payload.listingID = listingID
        payload.title = title.trimmed
        payload.description = about.trimmed
        payload.category = category
        payload.durationMinutes = minutes
        payload.priceCents = cents
        payload.priceToCents = upperCents
        payload.currency = currency
        payload.deliveryMode = place.rawValue
        return payload
    }

    /// A linked listing and the category stay as they are.
    var changes: BusinessServiceChanges {
        BusinessServiceChanges(
            title: title.trimmed, description: about.trimmed, durationMinutes: minutes,
            priceCents: cents, priceToCents: upperCents, deliveryMode: place.rawValue
        )
    }
}

extension BusinessServiceDraft {
    init(_ service: BusinessServiceItem) {
        title = service.title
        minutes = service.durationMinutes
        pricing = service.priceCents == nil ? .agreed : service.priceToCents == nil ? .exact : .range
        amount = service.priceCents.map(BusinessAmount.typed) ?? ""
        upperAmount = service.priceCents == nil ? "" : service.priceToCents.map(BusinessAmount.typed) ?? ""
        place = Place(rawValue: service.deliveryMode) ?? .onsite
        about = service.description
        listingID = service.listingID
    }
}
