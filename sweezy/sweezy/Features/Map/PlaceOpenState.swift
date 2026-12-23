import Foundation

/// Whether a place is open right now, and when that changes.
enum PlaceOpenState: Equatable {
    case allDay
    case open(until: Time)
    case opensToday(at: Time)
    case opensTomorrow(at: Time)
    case opensLater(weekday: Int, at: Time)
    case closed
    /// A public holiday: the usual hours may not apply, so nothing is promised.
    case holiday(String)
    case unknown

    var isOpen: Bool {
        switch self {
        case .allDay, .open: return true
        default: return false
        }
    }

    /// Known to be closed. A holiday and unknown hours are neither open nor closed.
    var isClosed: Bool {
        switch self {
        case .opensToday, .opensTomorrow, .opensLater, .closed: return true
        default: return false
        }
    }

    var text: String {
        switch self {
        case .allDay: return "map.state.all_day".localized
        case .open(let until): return "map.state.open_until".localized(with: until.formatted)
        case .opensToday(let time): return "map.state.opens_today".localized(with: time.formatted)
        case .opensTomorrow(let time): return "map.state.opens_tomorrow".localized(with: time.formatted)
        case .opensLater(let weekday, let time):
            let formatter = DateFormatter()
            formatter.locale = AppLanguage.current.locale
            return "map.state.opens_later".localized(with: formatter.shortWeekdaySymbols[weekday - 1], time.formatted)
        case .closed: return "map.state.closed".localized
        case .holiday(let name): return "map.state.holiday".localized(with: name)
        case .unknown: return "map.state.unknown".localized
        }
    }
}

extension Time {
    var minutes: Int { hour * 60 + minute }
}

extension OpeningHours {
    var isRoundTheClock: Bool { !isClosed && openTime.minutes == 0 && closeTime.minutes >= 1439 }
    fileprivate var crossesMidnight: Bool { closeTime.minutes <= openTime.minutes }
}

extension Place {
    /// All three countries share one clock; a phone set to another zone must not shift the hours.
    static let localCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich") ?? .current
        return calendar
    }()

    /// `holiday` names the day off on a date, so that nobody is promised "opens tomorrow" on 24 December.
    func openState(at date: Date, holiday: (Date) -> String? = { _ in nil }) -> PlaceOpenState {
        let calendar = Self.localCalendar
        let day = calendar.startOfDay(for: date)
        if isClosedByNotice(on: day) { return .closed }
        guard !openingHours.isEmpty else { return .unknown }

        let weekday = calendar.component(.weekday, from: date)
        let now = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        let today = hours(on: weekday)
        if today.contains(where: \.isRoundTheClock) { return .allDay }

        // A bar that closes at 03:00 is still in yesterday's hours after midnight.
        let yesterday = weekday == 1 ? 7 : weekday - 1
        if let late = hours(on: yesterday).first(where: { $0.crossesMidnight && now < $0.closeTime.minutes }) {
            return .open(until: late.closeTime)
        }
        if let name = holiday(date) { return .holiday(name) }
        if let current = today.first(where: { now >= $0.openTime.minutes && ($0.crossesMidnight || now < $0.closeTime.minutes) }) {
            return .open(until: current.closeTime)
        }
        if let next = today.first(where: { $0.openTime.minutes > now }) { return .opensToday(at: next.openTime) }
        for offset in 1...7 {
            guard let nextDay = calendar.date(byAdding: .day, value: offset, to: day), !isClosedByNotice(on: nextDay), holiday(nextDay) == nil else { continue }
            let nextWeekday = calendar.component(.weekday, from: nextDay)
            guard let first = hours(on: nextWeekday).first else { continue }
            return offset == 1 ? .opensTomorrow(at: first.openTime) : .opensLater(weekday: nextWeekday, at: first.openTime)
        }
        return .closed
    }

    /// The working intervals of one weekday, a lunch break included, earliest first.
    func hours(on weekday: Int) -> [OpeningHours] {
        openingHours
            .filter { $0.weekday == weekday && !$0.isClosed }
            .sorted { $0.openTime.minutes < $1.openTime.minutes }
    }

    /// Closing days the place announced itself, for example a shop shut between Christmas and Epiphany.
    func isClosedByNotice(on day: Date) -> Bool {
        guard let closedPeriods, !closedPeriods.isEmpty else { return false }
        let key = HolidayCatalog.dayFormatter.string(from: day)
        return closedPeriods.contains { $0.from <= key && key <= $0.to }
    }

    /// Today's public holiday where the place stands, in the language of the app.
    func holidayName(on date: Date = Date()) -> String? {
        guard let country = ResidenceCountry(rawValue: countryCode) else { return nil }
        return HolidayCatalog.publicHoliday(on: date, country: country, region: subdivisionCode)?
            .displayName(languageCode: AppLanguage.current.rawValue)
    }
}
