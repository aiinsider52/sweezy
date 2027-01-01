import Foundation

/// The Christmas and New Year season: festive extras on the home screen and the paywall show
/// from 1 December to 7 January (local date) and switch themselves off afterwards.
enum FestiveSeason {
    /// True from 1 December through 7 January, inclusive.
    static func isActive(on date: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.month, .day], from: date)
        switch parts.month {
        case 12: return true
        case 1: return (parts.day ?? 99) <= 7
        default: return false
        }
    }

    /// Whether today falls in the season. In DEBUG, `-festiveSeason on|off` overrides the date (screenshots, tests).
    static var isSeasonNow: Bool {
        #if DEBUG
        switch UserDefaults.standard.string(forKey: "festiveSeason") {
        case "on": return true
        case "off": return false
        default: break
        }
        #endif
        return isActive(on: Date())
    }

    /// Settings → "Festive look". Off hides the garland, the snow on the tab bar and the seasonal blocks.
    static let decorKey = "festiveDecorEnabled"

    static var decorEnabled: Bool {
        UserDefaults.standard.object(forKey: decorKey) as? Bool ?? true
    }

    /// The live switch the UI reads: the season is on and the person has not turned the festive look off.
    /// Views that must react to the setting also hold `@AppStorage(FestiveSeason.decorKey)`.
    static var isActiveNow: Bool { isSeasonNow && decorEnabled }

    /// Through 23 December, the last day with normal opening hours: later the list of what to do before is too late.
    static func isBeforeHolidays(_ date: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return parts.month == 12 && (parts.day ?? 99) <= 23
    }

    /// The year being welcomed: next year in December, this year in January.
    static func newYear(for date: Date, calendar: Calendar = .current) -> Int {
        let year = calendar.component(.year, from: date)
        return calendar.component(.month, from: date) == 1 ? year : year + 1
    }

    /// Whole days left until 1 January of `newYear(for:)`; 0 once the year has turned.
    static func daysUntilNewYear(from date: Date, calendar: Calendar = .current) -> Int {
        let target = newYear(for: date, calendar: calendar)
        guard calendar.component(.month, from: date) != 1,
              let newYearsDay = calendar.date(from: DateComponents(year: target, month: 1, day: 1)) else { return 0 }
        let today = calendar.startOfDay(for: date)
        return max(0, calendar.dateComponents([.day], from: today, to: newYearsDay).day ?? 0)
    }

    /// The year the December rows of the holiday list belong to (December's year, also when it is January now).
    static func seasonStartYear(for date: Date, calendar: Calendar = .current) -> Int {
        let year = calendar.component(.year, from: date)
        return calendar.component(.month, from: date) == 1 ? year - 1 : year
    }

    // MARK: - Plurals

    enum PluralCategory: String { case one, few, many }

    /// Ukrainian has one/few/many; English and German only one/other (few and many share a string).
    static func pluralCategory(_ count: Int, languageCode: String) -> PluralCategory {
        let n = abs(count)
        guard languageCode == "uk" else { return n == 1 ? .one : .many }
        let n10 = n % 10, n100 = n % 100
        if n10 == 1 && n100 != 11 { return .one }
        if (2...4).contains(n10) && !(12...14).contains(n100) { return .few }
        return .many
    }

    /// "днів", "дні", "день" (or "days", "Tage") for the countdown.
    static func daysWord(_ count: Int, languageCode: String = AppLanguage.current.rawValue) -> String {
        "festive.days.\(pluralCategory(count, languageCode: languageCode).rawValue)".localized
    }

    /// "13 ярмарків", "13 markets", "13 Märkte".
    static func marketsCount(_ count: Int, languageCode: String = AppLanguage.current.rawValue) -> String {
        "festive.markets.count.\(pluralCategory(count, languageCode: languageCode).rawValue)".localized(with: count)
    }

    // MARK: - Christmas markets

    private static let marketPattern = try! NSRegularExpression(
        pattern: "ярмар|markt|märt|christkind|advent|weihnacht|wienacht|wiehnacht|noël|noel|sternen",
        options: [.caseInsensitive]
    )

    /// A Christmas market by its title or description (the API has no category for it).
    static func isChristmasMarket(_ event: EventListing) -> Bool {
        let text = "\(event.title) \(event.description.prefix(240))"
        let range = NSRange(text.startIndex..., in: text)
        return marketPattern.firstMatch(in: text, range: range) != nil
    }

    /// Markets still on or still to come, the ones closing soonest first.
    static func christmasMarkets(in events: [EventListing], now: Date = Date()) -> [EventListing] {
        events
            .filter { isChristmasMarket($0) && ($0.endsAt ?? $0.startsAt ?? .distantPast) >= now }
            .sorted { ($0.endsAt ?? $0.startsAt ?? .distantFuture) < ($1.endsAt ?? $1.startsAt ?? .distantFuture) }
    }
}
