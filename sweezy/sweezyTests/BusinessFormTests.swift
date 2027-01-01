import Foundation
import Testing
@testable import sweezy

/// The forms of a business: what they suggest, what is still missing, what the server gets.
@MainActor
struct BusinessFormTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich") ?? .current
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    private func made<Item: Decodable>(_ row: [String: Any]) throws -> Item {
        let common: [String: Any] = ["id": "x", "business_user_id": "o", "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-01T10:00:00Z", "notes": "", "currency": "CHF"]
        return try ChatAPI.decoder.decode(Item.self, from: JSONSerialization.data(withJSONObject: common.merging(row) { _, own in own }))
    }

    private func booking(_ from: Date, _ to: Date, status: String = "confirmed") throws -> BusinessBooking {
        let formatter = ISO8601DateFormatter()
        return try made(["customer_name": "Анна", "starts_at": formatter.string(from: from), "ends_at": formatter.string(from: to), "status": status, "reminder_minutes": 60])
    }

    private func rule(_ weekday: Int, _ start: String, _ end: String, isActive: Bool = true) -> BusinessAvailabilityRule {
        BusinessAvailabilityRule(id: "\(weekday)-\(start)", weekday: weekday, startTime: start, endTime: end, isActive: isActive)
    }

    private func sent<Payload: Encodable>(_ payload: Payload) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(payload)) as? [String: Any])
    }

    // MARK: - Booking

    /// 5 January 2027 is a Tuesday.
    @Test func bookingOpensOnTheFirstFreeTime() throws {
        let rules = [rule(1, "13:30", "18:00"), rule(1, "08:30", "12:00"), rule(0, "07:00", "12:00"), rule(1, "06:00", "07:00", isActive: false)]
        let monday = date(4, 15, 20)
        #expect(BusinessBookingDraft(day: date(5, 0), rules: rules, now: monday, calendar: calendar).start == date(5, 8, 30))
        #expect(BusinessBookingDraft(day: date(6, 0), rules: rules, now: monday, calendar: calendar).start == date(6, 9), "no hours that day: nine is a guess")
        #expect(BusinessBookingDraft(day: nil, rules: rules, now: monday, calendar: calendar).start == date(4, 16), "today: the next full hour")
        #expect(BusinessBookingDraft(day: date(1, 0), rules: rules, now: monday, calendar: calendar).start == date(4, 16), "a day that is over becomes today")
        let taken = [
            try booking(date(5, 9), date(5, 10, 15)), try booking(date(5, 8, 30), date(5, 9)), try booking(date(5, 10, 15), date(5, 12), status: "cancelled")
        ]
        #expect(BusinessBookingDraft(day: date(5, 0), rules: rules, bookings: taken, now: monday, calendar: calendar).start == date(5, 10, 15))
    }

    @Test func bookingSeesWhoIsAlreadyThere() throws {
        var draft = BusinessBookingDraft(day: date(5, 0), now: date(4, 8), calendar: calendar)
        draft.setTime(date(1, 10), calendar: calendar)
        #expect(draft.start == date(5, 10), "only the time changes")
        let before = try booking(date(5, 9), date(5, 10)), during = try booking(date(5, 10, 45), date(5, 12))
        let over = try booking(date(5, 10), date(5, 11), status: "completed")
        #expect(draft.clash(with: [before, over]) == nil, "one after the other is fine")
        #expect(draft.clash(with: [before, during])?.customerName == "Анна")
        draft.setDay(date(6, 0), calendar: calendar)
        #expect(draft.start == date(6, 10), "only the day changes")
    }

    @Test func bookingTakesWhatTheServiceAndTheClientBring() throws {
        let service: BusinessServiceItem = try made([
            "id": "s", "title": "Манікюр", "description": "", "category": "beauty", "duration_minutes": 90, "price_cents": 7950,
            "delivery_mode": "onsite", "buffer_minutes": 0, "is_active": true
        ])
        let client: BusinessClientItem = try made(["id": "c", "display_name": "Марія Коваль", "tags": [], "booking_count": 0, "completed_count": 0, "total_spend_cents": 0])
        var draft = BusinessBookingDraft(day: date(5, 0), now: date(4, 8), calendar: calendar)
        draft.pick(service)
        draft.pick(client)
        #expect(draft.minutes == 90 && draft.price == "79,50" && draft.name == "Марія Коваль")
        let payload = draft.payload(currency: "EUR")
        #expect(payload.clientID == "c" && payload.serviceID == "s" && payload.priceCents == 7950 && payload.currency == "EUR")
        #expect(payload.endsAt.timeIntervalSince(payload.startsAt) == 5400 && payload.location == nil)
        draft.name = "Марія К."
        draft.checkClient(in: [client])
        #expect(draft.clientID == nil, "another name is another person")
        draft.pick(client)
        draft.pick(client)
        #expect(draft.clientID == nil && draft.name.isEmpty)
    }

    // MARK: - Client and team

    @Test func contactsAreRightOrLeftOut() {
        for email in ["a@b.ch", " olena.k@salon-olena.com "] { #expect(BusinessClientDraft.isEmail(email)) }
        for email in ["", "a@b", "a b@c.ch", "a@b.c", "@b.ch", "a@@b.ch"] { #expect(!BusinessClientDraft.isEmail(email), "\(email)") }
        var draft = BusinessClientDraft(phone: PhoneNumber(nil, home: "CH"))
        #expect(draft.isPhoneRight && draft.isEmailRight && draft.payload.phone == nil && draft.payload.email == nil)
        draft.email = "a@b"
        #expect(!draft.isEmailRight)
        #expect(BusinessTeamDraft(name: " Ірина ", email: " Iryna@Salon.CH ", role: .viewer).payload.email == "iryna@salon.ch")
    }

    // MARK: - Ready answers

    @Test func readyAnswersAreFilledForEveryCustomer() {
        var draft = BusinessReplyDraft(title: "Вільний час", text: "Вітаю,")
        draft.add(.client)
        #expect(draft.text == "Вітаю, " + BusinessReplyWord.client.shown)
        draft.text += "! Чекаю на тебе"
        draft.add(.date)
        #expect(draft.payload.body == "Вітаю, {client_name}! Чекаю на тебе {date}")
        #expect(BusinessReplyTemplate.shown(draft.payload.body) == draft.text)
        let filled = BusinessReplyTemplate.filled(draft.payload.body) { $0 == .client ? "Марія" : nil }
        #expect(filled == "Вітаю, Марія! Чекаю на тебе …", "what is not known stays open instead of {date}")
        #expect(BusinessReplyTemplate.filled("Привіт") { _ in "x" } == "Привіт")
    }

    // MARK: - Working hours

    @Test func workingHoursGoThereAndBack() {
        let rules = [rule(0, "09:00:00", "12:30"), rule(0, "13:30", "18:00"), rule(2, "10:00", "16:00"), rule(3, "08:00", "20:00", isActive: false)]
        let draft = BusinessHoursDraft(rules: rules)
        #expect(draft.open == [0, 2] && !draft.isEven && draft.problem == nil)
        #expect(draft.days[0].rest == 750..<810 && draft.days[2].rest == nil)
        #expect(draft.weekMinutes == 480 + 360)
        #expect(draft.payload.map { "\($0.weekday) \($0.startTime)-\($0.endTime)" } == ["0 09:00-12:30", "0 13:30-18:00", "2 10:00-16:00"])
        #expect(BusinessHoursDraft().open == [0, 1, 2, 3, 4], "a usual week to start with")
    }

    @Test func oneChangeCountsForEveryDayUntilTheyDiffer() {
        var draft = BusinessHoursDraft()
        draft.change(0) { $0.start = 600 }
        draft.toggle(5)
        #expect(draft.open == [0, 1, 2, 3, 4, 5] && draft.open.allSatisfy { draft.days[$0].start == 600 }, "a new day takes the same hours")
        draft.setEven(false)
        draft.change(5) { $0.end = 840 }
        #expect(draft.days[0].end == 1080 && draft.days[5].end == 840)
        draft.setEven(true)
        #expect(draft.days[5].end == 1080)
        draft.change(0) { $0.end = 540 }
        #expect(draft.problem == .hours && draft.weekMinutes == 0)
        draft.change(0) { $0.end = 1080; $0.rest = 1050..<1110 }
        #expect(draft.problem == .hours, "a break ends before the day does")
        for day in 0..<6 { draft.toggle(day) }
        #expect(draft.problem == .noDays && draft.payload.isEmpty)
    }

    // MARK: - Document

    @Test func documentAddsUpAndSkipsEmptyLines() throws {
        var draft = BusinessDocumentDraft(title: " Весілля ")
        let first = draft.lines[0].id
        #expect(draft.openLine == .lineTitle(first) && draft.total == 0)
        draft.lines[0].title = "Макіяж"
        #expect(draft.openLine == .linePrice(first))
        draft.lines[0].price = "120,50"
        draft.lines[0].quantity = 3
        #expect(draft.openLine == nil && draft.total == 36_150)
        draft.lines.append(.init())
        #expect(draft.openLine == nil, "an empty line at the end is not a mistake")
        draft.lines.append(.init(price: "10"))
        #expect(draft.openLine == .lineTitle(draft.lines[2].id))
        draft.remove(draft.lines[2].id)
        let json = try sent(draft.payload(currency: "CHF"))
        let lines = try #require(json["line_items"] as? [[String: Any]])
        #expect(lines.count == 1 && lines[0]["unit_price_cents"] as? Int == 12_050 && lines[0]["quantity"] as? Int == 3)
        #expect(json["title"] as? String == "Весілля" && json["document_type"] as? String == "quote")
        draft.remove(first)
        draft.remove(draft.lines[0].id)
        #expect(draft.lines.count == 1 && draft.lines[0].isEmpty, "there is always a line to type in")
    }

    // MARK: - Receptionist

    @Test func receptionistKeepsWhatWasTypedLast() throws {
        var draft = BusinessReceptionistDraft(settings: .empty)
        #expect(draft.mode == .drafts)
        draft.mode = .answers
        #expect(draft.settings.aiEnabled && draft.settings.aiAutoReply)
        draft.mode = .off
        #expect(!draft.settings.aiEnabled && !draft.settings.aiAutoReply)
        draft.topic = " Алергія "
        draft.question = "Є паркінг?"
        #expect(draft.isHalfAnswered && draft.finished.aiFAQ.isEmpty)
        draft.answer = "Так, у дворі"
        #expect(!draft.isHalfAnswered)
        #expect(draft.finished.aiFAQ == [["question": "Є паркінг?", "answer": "Так, у дворі"]])
        #expect(draft.finished.aiHandoffTopics == ["refund", "complaint", "legal", "Алергія"])
        draft.toggle(language: "de")
        draft.toggle(language: "uk")
        #expect(draft.settings.aiAllowedLanguages == ["uk"], "one language always stays")
        draft.greeting = ""
        #expect(draft.settings.aiGreeting == nil)
        #expect(try sent(draft.settings)["ai_greeting"] is NSNull, "left out, the server would keep the old one")
    }

    // MARK: - Offer

    @Test func offerTakesAwayItsCodeAndItsEnd() throws {
        var draft = BusinessOfferDraft(BusinessOffer(
            id: "o", businessUserID: "b", title: "Перший візит", description: "", discountLabel: "−10%", promoCode: "SWEEZY10",
            endsAt: date(20, 12), isActive: false, createdAt: date(1, 0), business: nil
        ))
        #expect(draft.hasEnd && draft.code == "SWEEZY10")
        #expect(draft.end.map { Calendar.current.component(.hour, from: $0) } == 23, "the last day counts to its end")
        draft.code = " "
        draft.hasEnd = false
        let json = try sent(draft.payload)
        #expect(json["promo_code"] is NSNull && json["ends_at"] is NSNull, "left out, the server would keep the old ones")
        #expect(json["is_active"] as? Bool == false)
    }
}
