import SwiftUI
import CoreLocation

/// Christmas markets come from the events API without coordinates; this finds them once from the
/// address (or the venue and city) and keeps them on the phone.
@MainActor
final class FestiveMarketLocator: ObservableObject {
    @Published private(set) var coordinates: [String: CLLocationCoordinate2D] = [:]

    private static let cacheKey = "festive.market.coordinates.v1"
    private var isLocating = false

    init() {
        let stored = UserDefaults.standard.dictionary(forKey: Self.cacheKey) as? [String: [Double]] ?? [:]
        coordinates = stored.compactMapValues { pair in
            pair.count == 2 ? CLLocationCoordinate2D(latitude: pair[0], longitude: pair[1]) : nil
        }
    }

    func locate(_ events: [EventListing]) async {
        guard !isLocating else { return }
        isLocating = true
        defer { isLocating = false }
        let geocoder = CLGeocoder()
        var changed = false
        for event in events where coordinates[event.id] == nil {
            for query in Self.queries(for: event) {
                guard let location = try? await geocoder.geocodeAddressString(query).first?.location else { continue }
                coordinates[event.id] = location.coordinate
                changed = true
                break
            }
        }
        guard changed else { return }
        let stored = coordinates.mapValues { [$0.latitude, $0.longitude] }
        UserDefaults.standard.set(stored, forKey: Self.cacheKey)
    }

    /// The street address first, then the venue's first Latin part with the city, then the city alone.
    private static func queries(for event: EventListing) -> [String] {
        let country: String = switch event.countryCode {
        case "DE": "Deutschland"
        case "AT": "Österreich"
        default: "Schweiz"
        }
        var result: [String] = []
        if let address = event.address?.trimmingCharacters(in: .whitespaces), !address.isEmpty {
            result.append("\(address), \(country)")
        }
        if let venue = event.venueName?.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces),
           !venue.isEmpty, venue.range(of: #"\p{Cyrillic}"#, options: .regularExpression) == nil {
            result.append("\(venue), \(event.city), \(country)")
        }
        if !event.city.isEmpty { result.append("\(event.city), \(country)") }
        return result
    }
}

/// Short lines for a market on the map card.
enum FestiveMarketText {
    /// "Сьогодні 11:00–21:00" from the "Години" line of the description; nil when there is none for today.
    static func todayHours(_ event: EventListing) -> String? {
        let parts = EventDescriptionParts(description: event.description)
        guard let row = parts.hours.first(where: { $0.isToday }) else { return nil }
        if row.isClosed { return "festive.map.closed_today".localized }
        return "festive.map.today_hours".localized(with: row.value)
    }

    /// "Hauptbahnhof Zürich · вхід вільний".
    static func placeLine(_ event: EventListing) -> String {
        let venue = event.venueName?.components(separatedBy: CharacterSet(charactersIn: ",(")).first?.trimmingCharacters(in: .whitespaces)
        let place = (venue?.isEmpty == false ? venue : nil) ?? event.city
        let entry = event.isFree ? "festive.markets.free".localized : (event.priceInfo ?? "")
        return [place, entry].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "до 24 груд.".
    static func until(_ event: EventListing) -> String? {
        guard let end = event.endsAt else { return nil }
        return "festive.markets.until".localized(with: end.formatted(.dateTime.day().month(.abbreviated).locale(AppLanguage.current.locale)))
    }
}

/// When public offices close around the holidays, grouped into ranges.
enum FestiveOfficeHours {
    struct Line: Identifiable {
        let id: String
        let dates: String
        let value: String
        let closed: Bool
    }

    static func lines(country: ResidenceCountry, canton: Canton?) -> [Line] {
        let rows = FestiveClosures.upcoming(for: country, canton: canton).filter { $0.status != .partial }
        let month = DateFormatter()
        month.locale = AppLanguage.current.locale
        month.dateFormat = "LLL"
        let year = FestiveSeason.seasonStartYear(for: Date())

        var result: [Line] = []
        var index = 0
        while index < rows.count {
            let first = rows[index]
            var last = first
            // Consecutive days off in the same month read as one range: "25–26 груд.".
            while first.status == .dayOff, index + 1 < rows.count,
                  rows[index + 1].status == .dayOff, rows[index + 1].month == last.month, rows[index + 1].day == last.day + 1 {
                index += 1
                last = rows[index]
            }
            let monthName = month.string(from: first.date(seasonStartYear: year))
            let days = first.day == last.day ? "\(first.day)" : "\(first.day)–\(last.day)"
            let value: String
            if first.status == .dayOff {
                value = "festive.map.closed".localized
            } else {
                value = country == .switzerland ? "festive.map.until_noon".localized : first.status.title
            }
            result.append(Line(id: first.id, dates: "\(days) \(monthName)", value: value, closed: first.status == .dayOff))
            index += 1
        }
        return result
    }
}
