import Foundation

/// One public holiday from the bundled DACH calendar (`holidays_dach.json`, generated from Nager.Date).
struct PublicHoliday: Decodable, Identifiable, Hashable {
    enum Kind: String, Decodable {
        /// A statutory day off in the listed regions.
        case `public`
        /// Observed in some municipalities or sectors only; not a day off everywhere.
        case observance
        /// Schools close; offices and most employers work.
        case school
    }

    let date: String
    let localName: String
    let name: String
    let uk: String
    /// Region suffixes ("ZH", "BY", "9"); nil means nationwide.
    let regions: [String]?
    let kind: Kind

    var id: String { "\(date)|\(localName)|\((regions ?? []).joined(separator: ","))" }
    var isNationwide: Bool { regions == nil }

    var day: Date {
        HolidayCatalog.dayFormatter.date(from: date) ?? .distantPast
    }

    /// Ukrainian name in the Ukrainian UI, the official German name in the German UI, English otherwise.
    func displayName(languageCode: String) -> String {
        switch languageCode {
        case "uk": return uk
        case "de": return localName
        default: return name
        }
    }
}

/// Bundled calendar of public holidays for CH, DE and AT, filtered by canton or Land.
enum HolidayCatalog {
    private struct Payload: Decodable {
        let source: String
        let fetchedAt: String
        let countries: [String: [PublicHoliday]]
    }

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Zurich")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let payload: Payload? = {
        guard let url = Bundle.main.url(forResource: "holidays_dach", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Payload.self, from: data)
    }()

    static var sourceName: String { payload?.source ?? "Nager.Date" }

    /// "ZH" stays "ZH", "DE-BY" becomes "BY", "AT-9" becomes "9".
    static func regionKey(_ code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        return code.split(separator: "-").last.map(String.init)
    }

    /// Holidays that apply in the region (nationwide plus regional ones), from `start` on, in date order.
    /// Without a region only nationwide holidays are returned.
    static func holidays(
        country: ResidenceCountry,
        region: String?,
        from start: Date = Date(),
        includeSchoolOnly: Bool = false
    ) -> [PublicHoliday] {
        let key = regionKey(region)
        let startOfDay = Calendar.current.startOfDay(for: start)
        return (payload?.countries[country.rawValue] ?? [])
            .filter { holiday in
                if holiday.kind == .school && !includeSchoolOnly { return false }
                guard let regions = holiday.regions else { return true }
                guard let key else { return false }
                return regions.contains(key)
            }
            .filter { $0.day >= startOfDay }
            .sorted { $0.day < $1.day }
    }

    private static let dayCacheLock = NSLock()
    private static var dayCache: [String: PublicHoliday?] = [:]

    /// The day off in force on `date`, if any. Kept in memory: the map asks for every place it shows.
    static func publicHoliday(on date: Date, country: ResidenceCountry, region: String?) -> PublicHoliday? {
        let day = dayFormatter.string(from: date)
        let key = "\(day)|\(country.rawValue)|\(regionKey(region) ?? "")"
        dayCacheLock.lock()
        defer { dayCacheLock.unlock() }
        if let known = dayCache[key] { return known }
        let place = regionKey(region)
        let found = payload?.countries[country.rawValue]?.first { holiday in
            guard holiday.kind == .public, holiday.date == day else { return false }
            guard let regions = holiday.regions else { return true }
            return place.map(regions.contains) ?? false
        }
        dayCache[key] = .some(found)
        return found
    }

    static func next(country: ResidenceCountry, region: String?, from start: Date = Date()) -> PublicHoliday? {
        holidays(country: country, region: region, from: start).first { $0.kind == .public }
    }
}
