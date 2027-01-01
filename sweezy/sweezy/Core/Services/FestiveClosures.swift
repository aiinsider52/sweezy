import Foundation

/// What is closed between Christmas Eve and Epiphany in CH, DE and AT: the statutory days off plus
/// the short days (24 and 31 December) that the public-holiday calendar does not list.
struct FestiveClosure: Identifiable, Hashable {
    enum Status: String {
        /// Offices, banks and shops are closed.
        case dayOff = "off"
        /// Not a holiday, but offices and shops close early.
        case shortDay = "short"
        /// A day off only in some cantons or Länder.
        case partial

        var title: String { "festive.closures.status.\(rawValue)".localized }
    }

    let month: Int
    let day: Int
    let nameKey: String
    let noteKey: String
    let status: Status
    /// Set when the row was resolved for one canton: "A day off in the canton of Zürich."
    var cantonName: String? = nil

    var id: String { "\(month)-\(day)" }
    var name: String { "festive.closures.name.\(nameKey)".localized }
    var note: String {
        if let cantonName { return "festive.closures.note.canton_off".localized(with: cantonName) }
        return "festive.closures.note.\(noteKey)".localized
    }

    /// December rows fall in the season's first year, January rows in the next one.
    func date(seasonStartYear: Int, calendar: Calendar = .current) -> Date {
        let year = month == 12 ? seasonStartYear : seasonStartYear + 1
        return calendar.date(from: DateComponents(year: year, month: month, day: day)) ?? .distantPast
    }
}

enum FestiveClosures {
    static func rows(for country: ResidenceCountry) -> [FestiveClosure] {
        switch country {
        case .switzerland:
            return [
                FestiveClosure(month: 12, day: 24, nameKey: "christmas_eve", noteKey: "eve_midday", status: .shortDay),
                FestiveClosure(month: 12, day: 25, nameKey: "christmas", noteKey: "closed_most", status: .dayOff),
                FestiveClosure(month: 12, day: 26, nameKey: "stephens_day", noteKey: "stephen_cantons", status: .partial),
                FestiveClosure(month: 12, day: 31, nameKey: "last_day", noteKey: "last_day_ch", status: .shortDay),
                FestiveClosure(month: 1, day: 1, nameKey: "new_year", noteKey: "closed_most", status: .dayOff),
                FestiveClosure(month: 1, day: 2, nameKey: "berchtoldstag", noteKey: "berchtold_cantons", status: .partial),
                FestiveClosure(month: 1, day: 6, nameKey: "epiphany", noteKey: "epiphany_ch", status: .partial)
            ]
        case .germany:
            return [
                FestiveClosure(month: 12, day: 24, nameKey: "christmas_eve", noteKey: "eve_shops_14", status: .shortDay),
                FestiveClosure(month: 12, day: 25, nameKey: "christmas_first", noteKey: "closed_all", status: .dayOff),
                FestiveClosure(month: 12, day: 26, nameKey: "christmas_second", noteKey: "closed_all", status: .dayOff),
                FestiveClosure(month: 12, day: 31, nameKey: "last_day", noteKey: "last_day_shops", status: .shortDay),
                FestiveClosure(month: 1, day: 1, nameKey: "new_year", noteKey: "closed_all", status: .dayOff),
                FestiveClosure(month: 1, day: 6, nameKey: "epiphany", noteKey: "epiphany_de", status: .partial)
            ]
        case .austria:
            return [
                FestiveClosure(month: 12, day: 24, nameKey: "christmas_eve", noteKey: "eve_shops_14", status: .shortDay),
                FestiveClosure(month: 12, day: 25, nameKey: "christmas", noteKey: "closed_all", status: .dayOff),
                FestiveClosure(month: 12, day: 26, nameKey: "stephens_day", noteKey: "closed_all", status: .dayOff),
                FestiveClosure(month: 12, day: 31, nameKey: "last_day", noteKey: "last_day_offices", status: .shortDay),
                FestiveClosure(month: 1, day: 1, nameKey: "new_year", noteKey: "closed_all", status: .dayOff),
                FestiveClosure(month: 1, day: 6, nameKey: "epiphany", noteKey: "closed_all", status: .dayOff)
            ]
        }
    }

    /// Cantons where a "some cantons" day is a statutory day off. Only cantons we are sure of are listed;
    /// anywhere else the row keeps its general note.
    private static let cantonDaysOff: [String: Set<Canton>] = [
        "stephens_day": [.zurich, .bern, .basel, .baselLand, .lucerne, .aargau, .stGallen],
        "berchtoldstag": [.zurich, .bern, .vaud],
        "epiphany": [.uri, .schwyz, .ticino]
    ]

    /// The rows for one canton: a partial day that is off there reads as a day off with the canton named.
    static func rows(for country: ResidenceCountry, canton: Canton?) -> [FestiveClosure] {
        let base = rows(for: country)
        guard country == .switzerland, let canton else { return base }
        return base.map { row in
            guard row.status == .partial, cantonDaysOff[row.nameKey]?.contains(canton) == true else { return row }
            var resolved = FestiveClosure(month: row.month, day: row.day, nameKey: row.nameKey, noteKey: row.noteKey, status: .dayOff)
            resolved.cantonName = canton.localizedName
            return resolved
        }
    }

    /// Rows from today on (all of them before the season starts).
    static func upcoming(for country: ResidenceCountry, canton: Canton? = nil, now: Date = Date(), calendar: Calendar = .current) -> [FestiveClosure] {
        let year = FestiveSeason.seasonStartYear(for: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        return rows(for: country, canton: canton).filter { $0.date(seasonStartYear: year, calendar: calendar) >= today }
    }

    /// A deadline that lands on a weekend or a day off moves to the next working day. Short days
    /// (24 and 31 December) count as working days.
    static func nextWorkingDay(onOrAfter date: Date, country: ResidenceCountry, canton: Canton?, calendar: Calendar = .current) -> Date {
        var day = calendar.startOfDay(for: date)
        for _ in 0..<14 {
            guard !isDayOff(day, country: country, canton: canton, calendar: calendar) else {
                day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
                continue
            }
            return day
        }
        return day
    }

    /// Saturday, Sunday or a statutory day off for this canton.
    static func isDayOff(_ date: Date, country: ResidenceCountry, canton: Canton?, calendar: Calendar = .current) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        if weekday == 1 || weekday == 7 { return true }
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        return rows(for: country, canton: canton).contains { $0.month == month && $0.day == day && $0.status == .dayOff }
    }

    // MARK: - Calendar export

    /// An iCalendar file with one all-day event per row, for "Add to calendar".
    static func icsCalendar(
        for country: ResidenceCountry,
        canton: Canton? = nil,
        seasonStartYear: Int,
        calendarName: String,
        now: Date = Date()
    ) -> String {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? .current
        let day = DateFormatter()
        day.calendar = utc
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = utc.timeZone
        day.dateFormat = "yyyyMMdd"
        let stamp = DateFormatter()
        stamp.calendar = utc
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = utc.timeZone
        stamp.dateFormat = "yyyyMMdd'T'HHmmss'Z'"

        var lines = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Sweezy//Festive closures//EN",
            "CALSCALE:GREGORIAN",
            "METHOD:PUBLISH",
            "X-WR-CALNAME:\(escape(calendarName))"
        ]
        for row in rows(for: country, canton: canton) {
            let start = row.date(seasonStartYear: seasonStartYear, calendar: utc)
            let end = utc.date(byAdding: .day, value: 1, to: start) ?? start
            lines += [
                "BEGIN:VEVENT",
                "UID:sweezy-\(country.rawValue.lowercased())-\(day.string(from: start))@sweezy.world",
                "DTSTAMP:\(stamp.string(from: now))",
                "DTSTART;VALUE=DATE:\(day.string(from: start))",
                "DTEND;VALUE=DATE:\(day.string(from: end))",
                fold("SUMMARY:\(escape("\(row.name) — \(row.status.title)"))"),
                fold("DESCRIPTION:\(escape(row.note))"),
                "TRANSP:TRANSPARENT",
                "END:VEVENT"
            ]
        }
        lines.append("END:VCALENDAR")
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// RFC 5545 line folding: at most 75 octets per line, never splitting a character.
    static func fold(_ line: String) -> String {
        var parts: [String] = []
        var current = ""
        var bytes = 0
        for character in line {
            let size = String(character).utf8.count
            if bytes + size > (parts.isEmpty ? 75 : 74) {
                parts.append(current)
                current = ""
                bytes = 0
            }
            current.append(character)
            bytes += size
        }
        parts.append(current)
        return parts.joined(separator: "\r\n ")
    }

    /// RFC 5545 text escaping.
    static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
}
