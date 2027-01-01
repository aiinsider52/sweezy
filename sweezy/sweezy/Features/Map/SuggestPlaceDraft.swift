import CoreLocation
import Foundation

enum SuggestPlaceField: Hashable {
    case name, postcode, town, street, about, website, phone
}

/// What is typed into the form for a new place on the map.
struct SuggestPlaceDraft: Equatable {
    enum Step: CaseIterable { case name, address, about }

    enum Limit {
        static let name = 90
        static let town = 80
        static let street = 120
        static let website = 300
        static let shortestAbout = 10
        static let about = 600
    }

    let country: ResidenceCountry
    /// Until a category is picked by hand it follows the name.
    var name = "" {
        didSet {
            if !isCategoryChosen, let guess = PlaceSuggestionCategory.guess(from: name) { category = guess }
        }
    }
    private(set) var category = PlaceSuggestionCategory.community
    private(set) var isCategoryChosen = false
    var address = PostalAddress()
    var about = ""
    var website = ""
    var phone: PhoneNumber

    init(country: ResidenceCountry) {
        self.country = country
        phone = PhoneNumber(nil, home: country.rawValue)
    }

    mutating func choose(_ category: PlaceSuggestionCategory) {
        self.category = category
        isCategoryChosen = true
    }

    /// Everything that is still open, in the order of the form.
    var missing: [SuggestPlaceField] {
        var fields: [SuggestPlaceField] = []
        if name.trimmed.count < 3 { fields.append(.name) }
        if address.postcode.count != PostalAddress.postcodeLength(in: country) { fields.append(.postcode) }
        if address.town.trimmed.count < 2 { fields.append(.town) }
        if address.street.trimmed.count < 3 { fields.append(.street) }
        if about.trimmed.count < Limit.shortestAbout { fields.append(.about) }
        // No phone is fine, half a phone is not.
        if !phone.isEmpty && !phone.isValid { fields.append(.phone) }
        return fields
    }

    func isDone(_ step: Step) -> Bool {
        let missing = missing
        switch step {
        case .name: return !missing.contains(.name)
        case .address: return missing.allSatisfy { ![.postcode, .town, .street].contains($0) }
        case .about: return !missing.contains(.about)
        }
    }

    // MARK: Ready phrases

    func has(_ phrase: String) -> Bool { about.localizedCaseInsensitiveContains(phrase) }

    /// Adds a ready sentence to the text, or takes it out again.
    mutating func toggle(_ phrase: String) {
        if has(phrase) {
            for form in [" \(phrase).", "\(phrase). ", "\(phrase).", phrase] {
                guard let range = about.range(of: form, options: .caseInsensitive) else { continue }
                about.removeSubrange(range)
                break
            }
            about = about.trimmed
        } else {
            let start = about.trimmed
            let joint = start.isEmpty ? "" : ".!?…".contains(start.last ?? " ") ? " " : ". "
            about = String("\(start)\(joint)\(phrase).".prefix(Limit.about))
        }
    }

    func payload(subdivision: String?) -> APIClient.PlaceSuggestionPayload {
        APIClient.PlaceSuggestionPayload(
            name: name.trimmed,
            category: category.rawValue,
            street: address.street.trimmed,
            postalCode: address.postcode,
            city: address.town.trimmed,
            countryCode: country.rawValue,
            subdivisionCode: subdivision,
            website: website.trimmed.isEmpty ? nil : website.trimmed,
            phone: phone.isValid ? phone.line : nil,
            note: about.trimmed
        )
    }
}

extension PlaceSuggestionCategory {
    /// "Українська суботня школа" is a school. Nil when the name gives nothing away.
    static func guess(from name: String) -> PlaceSuggestionCategory? {
        let text = name.lowercased()
        return hints.first { $0.words.contains(where: text.contains) }?.category
    }

    /// The more telling words come first: an orthodox church has "право" in it, and a language school is a course.
    private static let hints: [(category: PlaceSuggestionCategory, words: [String])] = [
        (.religious, ["церк", "храм", "парафі", "собор", "каплиц", "православ", "kirche", "pfarr", "church", "parish"]),
        (.language, ["мовн", "курси", "sprach", "deutschkurs", "language"]),
        (.school, ["школ", "садок", "садочок", "гімназ", "schule", "kita", "kindergarten", "school"]),
        (.legalAid, ["юрид", "юрист", "адвокат", "правова", "rechts", "anwalt", "legal", "lawyer"]),
        (.health, ["лікар", "клінік", "аптек", "стомат", "психолог", "praxis", "klinik", "apotheke", "clinic", "doctor", "pharmacy"]),
        (.food, ["їжа", "їжі", "продукт", "кафе", "пекарн", "ресторан", "tafel", "café", "cafe", "bakery", "food"]),
        (.social, ["допомог", "соціал", "притул", "волонтер", "caritas", "rotes kreuz", "hilfe", "sozial", "red cross"]),
        (.community, ["спільнот", "громад", "об’єднан", "об'єднан", "клуб", "verein", "treff", "community"])
    ]
}

/// Where the map found the address.
struct SuggestedSpot: Equatable {
    enum Precision { case town, house }

    let latitude: Double
    let longitude: Double
    let precision: Precision
    var town: String?
    var subdivision: String?

    var center: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }

    /// The house when there is a street, otherwise the town. Nil when the map knows neither or there is no connection.
    static func find(_ address: PostalAddress, withStreet: Bool, in country: ResidenceCountry) async -> SuggestedSpot? {
        let place = "\(address.postcode) \(address.town.trimmed)".trimmed
        let line = [withStreet ? address.street.trimmed : "", place, country.nativeName].filter { !$0.isEmpty }.joined(separator: ", ")
        let mark = try? await CLGeocoder().geocodeAddressString(
            line, in: nil, preferredLocale: Locale(identifier: "de_\(country.rawValue)")
        ).first
        guard let mark, let point = mark.location?.coordinate, mark.isoCountryCode == country.rawValue else { return nil }
        // The same street name in another town is not this place.
        if withStreet {
            guard mark.thoroughfare != nil,
                  mark.postalCode == address.postcode || mark.locality?.caseInsensitiveCompare(address.town.trimmed) == .orderedSame
            else { return nil }
        }
        let area = mark.administrativeArea.flatMap { name in
            CountryCatalog.subdivisions(for: country).first { $0.name == name || HolidayCatalog.regionKey($0.code) == name }
        }
        return SuggestedSpot(
            latitude: point.latitude, longitude: point.longitude, precision: withStreet ? .house : .town,
            town: mark.postalCode == address.postcode ? mark.locality : nil, subdivision: area?.code
        )
    }
}
