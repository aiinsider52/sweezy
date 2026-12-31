import Foundation

/// When a new event starts and ends. Moving the start keeps the length, and the end is never before the start.
struct EventTiming: Equatable, Codable {
    private(set) var start: Date
    private(set) var end: Date
    /// Off: the event is over within a day of its start, so only the end time matters.
    private(set) var isMultiDay = false
    private let calendar: Calendar

    /// Tomorrow evening for two hours: close to what people plan, and never in the past.
    init(now: Date = Date(), calendar: Calendar = .current) {
        self.calendar = calendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        start = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        end = start.addingTimeInterval(2 * 3600)
    }

    /// The times of an event that exists already. Without an end it gets the usual two hours.
    init(start: Date, end: Date?, calendar: Calendar = .current) {
        self.calendar = calendar
        self.start = start
        self.end = end.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(2 * 3600)
        isMultiDay = self.end.timeIntervalSince(start) >= 24 * 3600
    }

    private enum CodingKeys: String, CodingKey { case start, end, isMultiDay }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(start: try c.decode(Date.self, forKey: .start), end: try c.decode(Date.self, forKey: .end))
        isMultiDay = try c.decode(Bool.self, forKey: .isMultiDay)
    }

    var endsNextDay: Bool { !isMultiDay && !calendar.isDate(start, inSameDayAs: end) }

    func isOver(now: Date = Date()) -> Bool { end <= now }

    mutating func setDay(_ day: Date) { moveStart(to: combine(day: day, time: start)) }

    mutating func setStartTime(_ time: Date) { moveStart(to: combine(day: start, time: time)) }

    /// A time before the start means the night after it.
    mutating func setEndTime(_ time: Date) { setEnd(day: isMultiDay ? end : start, time: time) }

    mutating func setLastDay(_ day: Date) { setEnd(day: max(day, start), time: end) }

    mutating func setMultiDay(_ isOn: Bool) {
        guard isOn != isMultiDay else { return }
        isMultiDay = isOn
        setEnd(day: isOn ? dayAfter(start) : start, time: end)
    }

    private mutating func moveStart(to newStart: Date) {
        let length = end.timeIntervalSince(start)
        start = newStart
        end = newStart.addingTimeInterval(length)
    }

    private mutating func setEnd(day: Date, time: Date) {
        let moment = combine(day: day, time: time)
        end = moment > start ? moment : dayAfter(moment)
    }

    private func dayAfter(_ date: Date) -> Date { calendar.date(byAdding: .day, value: 1, to: date) ?? date }

    private func combine(day: Date, time: Date) -> Date {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: day) ?? day
    }
}

/// Everything typed into the "create event" form, and what is still missing before it can be sent.
struct EventDraft: PostingForm {
    /// What the server insists on, in the order of the page.
    enum Step: CaseIterable {
        case title, when, city, about, contact, organizer
    }

    /// The longest texts the server takes.
    enum Limit {
        static let title = 120
        static let about = 2000
        static let city = 120
        static let venue = 150
        static let address = 255
        static let price = 100
        static let contact = 255
        static let organizer = 100
    }

    static let shortestAbout = 20

    var title = ""
    var about = ""
    var category: EventCategory = .community
    var canton = APIClient.subdivisionCode
    var city = ""
    var venueName = ""
    var address = ""
    var timing = EventTiming()
    var isFree = true
    var priceInfo = ""
    var contactType: ContactType = .telegram
    var contactValue = ""
    var organizerName = ""

    func isDone(_ step: Step, now: Date = Date()) -> Bool {
        switch step {
        case .title: return title.trimmed.count >= 3
        case .when: return !timing.isOver(now: now)
        case .city: return !city.trimmed.isEmpty
        case .about: return about.trimmed.count >= Self.shortestAbout
        case .contact: return contact != nil
        case .organizer: return !organizerName.trimmed.isEmpty
        }
    }

    var isBlank: Bool { [title, about, city, venueName, address, priceInfo, contactValue, organizerName].allSatisfy { $0.trimmed.isEmpty } }

    /// The contact in a form that opens for everybody.
    var contact: String? { ContactLink.tidy(contactValue, type: contactType, country: APIClient.countryCode) }

    func missingSteps(now: Date = Date()) -> [Step] { Step.allCases.filter { !isDone($0, now: now) } }

    /// "Free", the price, or just "paid" while there is none.
    var entryText: String {
        isFree ? "events.free".localized : (priceInfo.nilIfBlank ?? "events.create.paid".localized)
    }

    var payload: EventListingCreate {
        EventListingCreate(
            title: title.trimmed,
            description: about.trimmed,
            category: category,
            canton: canton,
            // The server goes by this one. Left out, it was the region of the profile, whatever the form said.
            subdivisionCode: canton,
            city: city.trimmed,
            venueName: venueName.nilIfBlank,
            address: address.nilIfBlank,
            startsAt: timing.start,
            endsAt: timing.end,
            isFree: isFree,
            // Guests are invited from the people search, which is switched off, so every event is public.
            isPrivate: false,
            priceInfo: isFree ? nil : priceInfo.nilIfBlank,
            contactType: contactType,
            contactValue: contact ?? contactValue.trimmed,
            organizerName: organizerName.trimmed
        )
    }
}

// MARK: - Changing an event that was sent already

extension EventDraft {
    /// What the server lets the author change. Category, city and contact stay as they were sent.
    enum Part: CaseIterable {
        case title, when, place, about, entry
    }

    init(event: EventListing) {
        self.init()
        title = event.title
        about = event.description
        category = event.category
        canton = event.subdivisionCode
        city = event.city
        venueName = event.venueName ?? ""
        address = event.address ?? ""
        if let start = event.startsAt { timing = EventTiming(start: start, end: event.endsAt) }
        isFree = event.isFree
        priceInfo = event.priceInfo ?? ""
        contactType = event.contactType
        contactValue = event.contactValue ?? ""
        organizerName = event.organizerName
    }

    func changedParts(from original: EventDraft) -> [Part] {
        Part.allCases.filter { part in
            switch part {
            case .title: return title.trimmed != original.title.trimmed
            case .when: return timing != original.timing
            case .place: return venueName.trimmed != original.venueName.trimmed || address.trimmed != original.address.trimmed
            case .about: return about.trimmed != original.about.trimmed
            case .entry: return isFree != original.isFree || (!isFree && priceInfo.trimmed != original.priceInfo.trimmed)
            }
        }
    }

    /// The first change that cannot be saved. What was not touched never stands in the way: an old event
    /// can get a new name although its date has passed.
    func problem(from original: EventDraft, now: Date = Date()) -> Step? {
        let changed = changedParts(from: original)
        if changed.contains(.title), !isDone(.title) { return .title }
        if changed.contains(.when), !isDone(.when, now: now) { return .when }
        if changed.contains(.about), !isDone(.about) { return .about }
        return nil
    }

    /// Only what was changed.
    func update(from original: EventDraft) -> EventListingUpdate {
        let changed = changedParts(from: original)
        var update = EventListingUpdate()
        if changed.contains(.title) { update.title = title.trimmed }
        if changed.contains(.about) { update.description = about.trimmed }
        if changed.contains(.when) {
            update.startsAt = timing.start
            update.endsAt = timing.end
        }
        if changed.contains(.place) {
            update.venueName = venueName.trimmed
            update.address = address.trimmed
        }
        if changed.contains(.entry) {
            update.isFree = isFree
            update.priceInfo = isFree ? "" : priceInfo.trimmed
        }
        return update
    }
}

extension String {
    var nilIfBlank: String? { trimmed.isEmpty ? nil : trimmed }
}
