import EventKit
import Foundation

@MainActor
final class EventCalendarService: ObservableObject {
    enum CalendarError: LocalizedError {
        case missingDate
        case denied
        case noCalendar

        var errorDescription: String? {
            switch self {
            case .missingDate: return "Дата події не вказана".localized
            case .denied: return "Доступ до календаря не надано".localized
            case .noCalendar: return "Календар недоступний".localized
            }
        }
    }

    /// Connecting to the calendar takes a moment, and most screens with a calendar button are left without a tap on it.
    private lazy var store = EKEventStore()

    func add(_ event: EventListing) async throws {
        guard let startsAt = event.startsAt else { throw CalendarError.missingDate }
        let granted = try await store.requestFullAccessToEvents()
        guard granted else { throw CalendarError.denied }
        guard let calendar = store.defaultCalendarForNewEvents else { throw CalendarError.noCalendar }

        let calendarEvent = EKEvent(eventStore: store)
        calendarEvent.title = event.title
        calendarEvent.startDate = startsAt
        calendarEvent.endDate = event.endsAt ?? startsAt.addingTimeInterval(60 * 60)
        calendarEvent.location = [event.venueName, event.address, event.city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        calendarEvent.notes = event.description
        calendarEvent.calendar = calendar
        calendarEvent.addAlarm(EKAlarm(relativeOffset: -60 * 60))
        try store.save(calendarEvent, span: .thisEvent)
    }

    /// A meeting agreed in a chat.
    func add(title: String, startsAt: Date, location: String) async throws {
        guard try await store.requestFullAccessToEvents() else { throw CalendarError.denied }
        guard let calendar = store.defaultCalendarForNewEvents else { throw CalendarError.noCalendar }
        let entry = EKEvent(eventStore: store)
        entry.title = title
        entry.startDate = startsAt
        entry.endDate = startsAt.addingTimeInterval(60 * 60)
        if !location.isEmpty { entry.location = location }
        entry.calendar = calendar
        entry.addAlarm(EKAlarm(relativeOffset: -60 * 60))
        try store.save(entry, span: .thisEvent)
    }

    /// All-day entries (holidays, short days); a day that already has an entry with the same title is skipped.
    /// Returns how many entries were added.
    func addAllDay(_ items: [(title: String, notes: String, date: Date)]) async throws -> Int {
        let granted = try await store.requestFullAccessToEvents()
        guard granted else { throw CalendarError.denied }
        guard let calendar = store.defaultCalendarForNewEvents else { throw CalendarError.noCalendar }

        var added = 0
        for item in items {
            let dayStart = Calendar.current.startOfDay(for: item.date)
            let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            let existing = store.events(matching: store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: [calendar]))
            guard !existing.contains(where: { $0.title == item.title }) else { continue }

            let entry = EKEvent(eventStore: store)
            entry.title = item.title
            entry.notes = item.notes
            entry.isAllDay = true
            entry.startDate = dayStart
            entry.endDate = dayStart
            entry.availability = .free
            entry.calendar = calendar
            try store.save(entry, span: .thisEvent, commit: false)
            added += 1
        }
        try store.commit()
        return added
    }
}
