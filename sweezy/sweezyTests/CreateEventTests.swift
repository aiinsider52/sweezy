import XCTest
@testable import sweezy

final class CreateEventTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func timing() -> EventTiming { EventTiming(now: date(23, 15, 17), calendar: calendar) }

    func testStartsTomorrowEveningForTwoHours() {
        XCTAssertEqual(timing().start, date(24, 18))
        XCTAssertEqual(timing().end, date(24, 20))
    }

    func testMovingTheStartKeepsTheLength() {
        var timing = timing()
        timing.setDay(date(28, 0))
        XCTAssertEqual(timing.start, date(28, 18))
        XCTAssertEqual(timing.end, date(28, 20))
        timing.setStartTime(date(1, 10, 30))
        XCTAssertEqual(timing.start, date(28, 10, 30))
        XCTAssertEqual(timing.end, date(28, 12, 30))
    }

    func testAnEndBeforeTheStartIsTheNightAfter() {
        var timing = timing()
        timing.setEndTime(date(24, 2))
        XCTAssertEqual(timing.end, date(25, 2))
        XCTAssertTrue(timing.endsNextDay)
        timing.setEndTime(date(25, 23))
        XCTAssertEqual(timing.end, date(24, 23))
        XCTAssertFalse(timing.endsNextDay)
    }

    func testSeveralDaysAndBack() {
        var timing = timing()
        timing.setMultiDay(true)
        XCTAssertEqual(timing.end, date(25, 20))
        timing.setLastDay(date(27, 0))
        XCTAssertEqual(timing.end, date(27, 20))
        timing.setLastDay(date(20, 0))
        XCTAssertEqual(timing.end, date(24, 20), "the last day is never before the first")
        timing.setLastDay(date(27, 0))
        timing.setMultiDay(false)
        XCTAssertEqual(timing.end, date(24, 20))
    }

    // MARK: Changing an event that was sent already

    private func event(_ fields: [String: Any] = [:]) throws -> EventListing {
        let base: [String: Any] = [
            "id": "1", "title": "Мовний клуб", "description": "Говоримо німецькою за кавою щочетверга.", "category": "language",
            "canton": "ZH", "subdivision_code": "ZH", "city": "Winterthur", "venue_name": "Alte Kaserne", "address": "Technikumstrasse 8",
            "starts_at": "2026-12-24T17:00:00Z", "ends_at": "2026-12-24T19:00:00Z", "is_free": false, "price_info": "10 CHF",
            "contact_type": "telegram", "contact_value": "@klub", "organizer_name": "Олена", "status": "approved"
        ]
        let data = try JSONSerialization.data(withJSONObject: base.merging(fields) { $1 })
        return try JSONDecoder().decode(EventListing.self, from: data)
    }

    private func json(_ update: EventListingUpdate) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(update)) as? [String: Any])
    }

    func testAnUntouchedEventHasNothingToSave() throws {
        let original = EventDraft(event: try event())
        XCTAssertEqual(original.changedParts(from: original), [])
        XCTAssertEqual(original.update(from: original), EventListingUpdate())
        var draft = original
        draft.title += "  "
        XCTAssertEqual(draft.changedParts(from: original), [], "a space at the end is not a change")
    }

    func testOnlyWhatChangedIsSentAndEmptyTextsAreCleared() throws {
        let original = EventDraft(event: try event())
        var draft = original
        draft.venueName = " "
        draft.isFree = true
        XCTAssertEqual(draft.changedParts(from: original), [.place, .entry])
        let sent = try json(draft.update(from: original))
        XCTAssertEqual(Set(sent.keys), ["venue_name", "address", "is_free", "price_info"])
        XCTAssertTrue(sent["venue_name"] is NSNull)
        XCTAssertTrue(sent["price_info"] is NSNull)
        XCTAssertEqual(sent["address"] as? String, "Technikumstrasse 8")
        XCTAssertEqual(sent["is_free"] as? Bool, true)
    }

    func testOnlyAChangedPartCanStandInTheWay() throws {
        let original = EventDraft(event: try event(["description": "Коротко"]))
        var draft = original
        draft.title = "Розмовний клуб"
        XCTAssertNil(draft.problem(from: original, now: date(31, 12)), "the date is over and the text is short, but neither was touched")
        draft.about = "Теж коротко"
        XCTAssertEqual(draft.problem(from: original, now: date(23, 12)), .about)
        draft.title = "Ой"
        XCTAssertEqual(draft.problem(from: original, now: date(23, 12)), .title)
    }

    func testTimesOfAnExistingEvent() {
        XCTAssertFalse(EventTiming(start: date(24, 22), end: date(25, 2), calendar: calendar).isMultiDay)
        XCTAssertTrue(EventTiming(start: date(24, 22), end: date(25, 2), calendar: calendar).endsNextDay)
        XCTAssertTrue(EventTiming(start: date(24, 10), end: date(26, 18), calendar: calendar).isMultiDay)
        XCTAssertEqual(EventTiming(start: date(24, 10), end: nil, calendar: calendar).end, date(24, 12))
    }

    func testMyEventsShowWhatIsComingFirstAndThePastLast() throws {
        let now = date(23, 12)
        let events = EventListing.samples(now: now)
        let shelf = MyEventsShelf(events.reversed(), now: now)
        XCTAssertEqual(shelf.upcoming.map(\.id), ["club", "market", "kids"])
        XCTAssertEqual(shelf.past.map(\.id), ["run"])
        XCTAssertEqual(MyEventsShelf(events, status: .rejected, now: now).upcoming.map(\.id), ["kids"])
        XCTAssertTrue(MyEventsShelf(events, status: .rejected, now: now).past.isEmpty)
    }

    func testNamesWhatIsMissingInTheOrderOfThePage() {
        var draft = EventDraft()
        XCTAssertEqual(draft.missingSteps(), [.title, .city, .about, .contact, .organizer])
        draft.title = "  Мовний клуб "
        draft.city = "Winterthur"
        draft.about = "Коротко"
        draft.contactValue = " "
        draft.organizerName = "Олена"
        XCTAssertEqual(draft.missingSteps(), [.about, .contact])
        draft.about = "Говоримо німецькою за кавою щосереди."
        draft.contactValue = "@klub"
        XCTAssertTrue(draft.missingSteps().isEmpty)
        XCTAssertEqual(draft.missingSteps(now: draft.timing.end), [.when], "an event that is over cannot be published")
    }

    /// The server files an event under `subdivision_code`; it used to be the region of the profile.
    func testTheChosenRegionReachesTheServer() throws {
        var draft = EventDraft()
        draft.canton = "GE"
        draft.title = " Зустріч "
        draft.priceInfo = "20 CHF"
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(draft.payload)) as? [String: Any]
        XCTAssertEqual(sent?["subdivision_code"] as? String, "GE")
        XCTAssertEqual(sent?["canton"] as? String, "GE")
        XCTAssertEqual(sent?["title"] as? String, "Зустріч")
        XCTAssertNil(sent?["price_info"], "a free event has no price")
    }
}
