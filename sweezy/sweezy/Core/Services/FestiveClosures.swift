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

    var id: String { "\(month)-\(day)" }
    var name: String { "festive.closures.name.\(nameKey)".localized }
    var note: String { "festive.closures.note.\(noteKey)".localized }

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

    /// Rows from today on (all of them before the season starts).
    static func upcoming(for country: ResidenceCountry, now: Date = Date(), calendar: Calendar = .current) -> [FestiveClosure] {
        let year = FestiveSeason.seasonStartYear(for: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        return rows(for: country).filter { $0.date(seasonStartYear: year, calendar: calendar) >= today }
    }

    // MARK: - Calendar export

    /// An iCalendar file with one all-day event per row, for "Add to calendar".
    static func icsCalendar(
        for country: ResidenceCountry,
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
        for row in rows(for: country) {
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
