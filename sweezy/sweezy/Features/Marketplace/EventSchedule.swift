import Foundation

/// The curated event descriptions end with "Коли: …", "Години: …", "Вхід: …" lines and a
/// "the schedule may change" note. The detail screen shows the date and the entry on the ticket,
/// so it pulls those lines out and turns "Години" into an opening-hours table.
struct EventDescriptionParts: Equatable {
    /// The prose before the structured lines.
    var lead: String
    var hours: [EventHoursRow]
    /// Unstructured lines after the structured ones (the "may change" note).
    var note: String?

    private static let hoursKeys: Set<String> = ["години", "hours", "öffnungszeiten"]
    private static let droppedKeys: Set<String> = ["коли", "вхід", "when", "entry", "wann", "eintritt"]

    init(lead: String, hours: [EventHoursRow] = [], note: String? = nil) {
        self.lead = lead
        self.hours = hours
        self.note = note
    }

    init(description: String, now: Date = Date(), calendar: Calendar = .current) {
        var leadLines: [String] = []
        var noteLines: [String] = []
        var hoursValue: String?
        var sawStructured = false

        for rawLine in description.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if Self.hoursKeys.contains(key), !value.isEmpty {
                    hoursValue = value
                    sawStructured = true
                    continue
                }
                if Self.droppedKeys.contains(key) {
                    sawStructured = true
                    continue
                }
            }
            if sawStructured {
                if !line.isEmpty { noteLines.append(line) }
            } else {
                leadLines.append(line)
            }
        }

        lead = leadLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        hours = hoursValue.map { EventHoursRow.rows(from: $0, now: now, calendar: calendar) } ?? []
        note = noteLines.isEmpty ? nil : noteLines.joined(separator: "\n")
        // Nothing recognisable: keep the description exactly as written.
        if !sawStructured { lead = description.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// "Open · until 22:00", "Closed · opens at 11:00", "Closed today" for a running event, from today's row.
    func todayStatus(now: Date = Date(), calendar: Calendar = .current) -> EventOpenStatus? {
        let weekdayRow = hours.first { $0.weekdays.contains(calendar.component(.weekday, from: now)) && $0.dates.isEmpty }
        let dateRow = hours.first { row in
            row.dates.contains { $0.month == calendar.component(.month, from: now) && $0.day == calendar.component(.day, from: now) }
        }
        guard weekdayRow != nil || dateRow != nil else { return nil }
        if dateRow?.isClosed == true || (dateRow == nil && weekdayRow?.isClosed == true) { return .closedToday }

        guard let opens = dateRow?.opens ?? weekdayRow?.opens,
              let closes = dateRow?.closes ?? weekdayRow?.closes else { return nil }
        let minutes = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let open = opens.hour * 60 + opens.minute
        var close = closes.hour * 60 + closes.minute
        if close <= open { close += 24 * 60 }
        if minutes < open { return .opensAt(opens) }
        if minutes < close { return .openUntil(closes) }
        return .closedNow
    }
}

enum EventOpenStatus: Equatable {
    case openUntil(EventClockTime)
    case opensAt(EventClockTime)
    case closedNow
    case closedToday
}

struct EventClockTime: Equatable {
    let hour: Int
    let minute: Int

    var text: String { String(format: "%02d:%02d", hour, minute) }
}

/// One line of the opening hours: "Пн–Сб" · "11:00–22:00".
struct EventHoursRow: Equatable, Identifiable {
    let id: Int
    let label: String
    let value: String
    /// Calendar weekdays (1 = Sunday) the row covers; empty when it names none.
    let weekdays: Set<Int>
    /// Specific days ("24.12") the row is about.
    let dates: [(month: Int, day: Int)]
    let opens: EventClockTime?
    let closes: EventClockTime?
    let isClosed: Bool
    var isToday = false

    static func == (lhs: EventHoursRow, rhs: EventHoursRow) -> Bool {
        lhs.id == rhs.id && lhs.label == rhs.label && lhs.value == rhs.value && lhs.isToday == rhs.isToday
    }

    // Monday-first, so ranges like "Пн–Сб" read in order; values are Calendar weekdays.
    private static let dayNames: [(names: [String], weekday: Int)] = [
        (["пн", "mo", "mon"], 2), (["вт", "di", "tue"], 3), (["ср", "mi", "wed"], 4),
        (["чт", "do", "thu"], 5), (["пт", "fr", "fri"], 6), (["сб", "sa", "sat"], 7), (["нд", "so", "sun"], 1)
    ]
    private static let everyDay: Set<String> = ["щодня", "daily", "täglich"]
    private static let closedWords: Set<String> = ["зачинено", "closed", "geschlossen"]
    private static let valueStarters: Set<String> = ["з", "до", "from", "until", "ab", "bis"]
    private static let timeRange = try! NSRegularExpression(pattern: #"(\d{1,2})[:.](\d{2})\s*[–—-]\s*(\d{1,2})[:.](\d{2})"#)
    private static let untilTime = try! NSRegularExpression(pattern: #"(?:до|until|bis)\s+(\d{1,2})[:.](\d{2})"#, options: .caseInsensitive)
    private static let fromTime = try! NSRegularExpression(pattern: #"(?:з|from|ab)\s+(\d{1,2})[:.](\d{2})"#, options: .caseInsensitive)
    private static let dayDate = try! NSRegularExpression(pattern: #"^(\d{1,2})\.(\d{1,2})\.?$"#)
    private static let clockStart = try! NSRegularExpression(pattern: #"^\d{1,2}:\d{2}"#)

    /// "Пн–Сб 11:00–22:00, Нд 11:00–20:00; 24.12 до 16:00" → three rows; today's is marked.
    static func rows(from value: String, now: Date = Date(), calendar: Calendar = .current) -> [EventHoursRow] {
        var pieces: [String] = []
        for segment in value.components(separatedBy: ";") {
            for part in segment.components(separatedBy: ",") {
                let piece = part.trimmingCharacters(in: .whitespaces)
                guard !piece.isEmpty else { continue }
                // "17:30, 18:30" lists times for one day group, so a bare time joins the row before it.
                if matches(clockStart, piece), let last = pieces.popLast() {
                    pieces.append("\(last), \(piece)")
                } else {
                    pieces.append(piece)
                }
            }
        }

        var rows = pieces.enumerated().map { index, piece in row(id: index, piece: piece) }
        let weekday = calendar.component(.weekday, from: now)
        let month = calendar.component(.month, from: now)
        let day = calendar.component(.day, from: now)
        if let index = rows.firstIndex(where: { row in row.dates.contains { $0.month == month && $0.day == day } })
            ?? rows.firstIndex(where: { $0.dates.isEmpty && $0.weekdays.contains(weekday) }) {
            rows[index].isToday = true
        }
        return rows
    }

    private static func row(id: Int, piece: String) -> EventHoursRow {
        let tokens = piece.split(separator: " ").map(String.init)
        let split = tokens.firstIndex { token in
            let lower = token.lowercased()
            return matches(clockStart, token) || valueStarters.contains(lower) || closedWords.contains(lower.trimmingCharacters(in: .punctuationCharacters))
        }
        let label: String
        let value: String
        if let split, split > 0 {
            label = tokens[..<split].joined(separator: " ")
            value = tokens[split...].joined(separator: " ")
        } else if split == 0 {
            label = ""
            value = piece
        } else {
            label = piece
            value = ""
        }

        let lowerLabel = label.lowercased()
        var weekdays = Set<Int>()
        if everyDay.contains(where: { lowerLabel.contains($0) }) {
            weekdays = Set(1...7)
        } else {
            weekdays = weekdaySet(in: lowerLabel)
        }
        let dates: [(month: Int, day: Int)] = label.split(separator: " ").compactMap { token in
            guard let match = dayDate.firstMatch(in: String(token), range: NSRange(token.startIndex..., in: token)),
                  let day = Int(substring(String(token), match, 1)),
                  let month = Int(substring(String(token), match, 2)) else { return nil }
            return (month, day)
        }

        let lowerValue = value.lowercased()
        var opens: EventClockTime?
        var closes: EventClockTime?
        if let match = timeRange.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) {
            opens = clock(value, match, 1, 2)
            closes = clock(value, match, 3, 4)
        } else {
            if let match = fromTime.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) {
                opens = clock(value, match, 1, 2)
            }
            if let match = untilTime.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) {
                closes = clock(value, match, 1, 2)
            }
        }
        let isClosed = closedWords.contains { lowerValue.contains($0) }

        return EventHoursRow(
            id: id, label: label, value: value, weekdays: weekdays, dates: dates,
            opens: opens, closes: closes, isClosed: isClosed
        )
    }

    /// "пн–сб" → Mon…Sat, "нд–ср" wraps over the weekend, "нд" alone is one day.
    private static func weekdaySet(in label: String) -> Set<Int> {
        let names = dayNames.flatMap { entry in entry.names.map { ($0, entry.weekday) } }
        let alternation = names.map { NSRegularExpression.escapedPattern(for: $0.0) }.joined(separator: "|")
        guard let regex = try? NSRegularExpression(pattern: "(?<![\\p{L}])(\(alternation))(?:\\s*[–—-]\\s*(\(alternation)))?(?![\\p{L}])") else { return [] }
        let order = dayNames.map(\.weekday)
        let lookup = Dictionary(names, uniquingKeysWith: { first, _ in first })
        var result = Set<Int>()
        for match in regex.matches(in: label, range: NSRange(label.startIndex..., in: label)) {
            guard let from = lookup[substring(label, match, 1)], let start = order.firstIndex(of: from) else { continue }
            let toName = substring(label, match, 2)
            guard !toName.isEmpty, let to = lookup[toName], let end = order.firstIndex(of: to) else {
                result.insert(from)
                continue
            }
            var index = start
            while true {
                result.insert(order[index])
                if index == end { break }
                index = (index + 1) % order.count
            }
        }
        return result
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private static func substring(_ text: String, _ match: NSTextCheckingResult, _ group: Int) -> String {
        guard let range = Range(match.range(at: group), in: text) else { return "" }
        return String(text[range])
    }

    private static func clock(_ text: String, _ match: NSTextCheckingResult, _ hourGroup: Int, _ minuteGroup: Int) -> EventClockTime? {
        guard let hour = Int(substring(text, match, hourGroup)), let minute = Int(substring(text, match, minuteGroup)),
              (0...24).contains(hour), (0...59).contains(minute) else { return nil }
        return EventClockTime(hour: hour % 24, minute: minute)
    }
}

extension EventListing {
    /// Calendar days the event runs, counting the first and the last.
    func runLength(calendar: Calendar = .current) -> Int? {
        guard let start = startsAt, let end = endsAt else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end)).day ?? 0
        return days + 1
    }

    /// 1 on the opening day; nil unless the event is on now.
    func runDay(now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard runningUntil(now: now) != nil, let start = startsAt else { return nil }
        return (calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: now)).day ?? 0) + 1
    }

    /// Whole days from today to `date` (0 = today).
    static func daysFromToday(to date: Date, now: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }
}
