import Foundation
import Testing
@testable import sweezy

/// Visits and customers: what the phone keeps, whose turn it is, and what travels to the server.
@MainActor
struct BusinessBookingsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func booking(_ id: String, start: TimeInterval, length: TimeInterval = 3600, status: String = "confirmed", client: String? = nil) -> BusinessBooking {
        BusinessBooking(
            id: id, businessUserID: "b", clientID: client, leadID: nil, serviceID: "s", customerName: "Olena",
            startsAt: now.addingTimeInterval(start), endsAt: now.addingTimeInterval(start + length), status: status, location: "Bahnhofstrasse 1", notes: "",
            priceCents: 7_500, currency: "CHF", reminderMinutes: 1440, createdAt: now, updatedAt: now, businessName: "Salon", serviceTitle: "Cut"
        )
    }

    private func lead(_ status: String, updated: TimeInterval = -7200, wrote: TimeInterval? = nil, mine: Bool = false) -> BusinessLead {
        BusinessLead(
            id: "l", businessUserID: "b", conversationID: "c", customerUserID: "u", serviceID: nil, customerName: "Olena", customerLanguage: nil,
            contactValue: nil, status: status, source: "marketplace", budgetCents: nil, desiredAt: nil, notes: "", nextAction: nil, nextActionAt: nil,
            assigneeName: nil, createdAt: now.addingTimeInterval(-90_000), updatedAt: now.addingTimeInterval(updated), subject: nil, subjectPrice: nil,
            lastMessage: nil, lastMessageAt: wrote.map { now.addingTimeInterval($0) }, lastMessageMine: wrote == nil ? nil : mine
        )
    }

    // MARK: Saved copies

    @Test func savedCopyComesBackWithItsTime() throws {
        let data = try BusinessSavedCopy.encode([booking("1", start: 3600)], at: now)
        let copy: (content: [BusinessBooking], savedAt: Date)? = BusinessSavedCopy.decode(data)
        let saved = try #require(copy)
        #expect(saved.content.map(\.id) == ["1"] && saved.content[0].businessName == "Salon")
        #expect(abs(saved.savedAt.timeIntervalSince(now)) < 1)
    }

    @Test func brokenOrForeignCopiesAreIgnored() throws {
        func read(_ data: Data) -> [String]? {
            let copy: (content: [String], savedAt: Date)? = BusinessSavedCopy.decode(data)
            return copy?.content
        }
        let data = try BusinessSavedCopy.encode(["a"], at: now)
        #expect(read(data) == ["a"])
        #expect(read(Data("{".utf8)) == nil)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["version"] = 99
        let foreign = try JSONSerialization.data(withJSONObject: object)
        #expect(read(foreign) == nil)
    }

    // MARK: Free times

    @Test func aFailureIsNotAnEmptyDay() async {
        let loader = BusinessSlotLoader()
        await loader.load { throw URLError(.notConnectedToInternet) }
        #expect(loader.state == .failed)
        await loader.load { [] }
        #expect(loader.state == .loaded([]))
    }

    @Test func onlyTheLastQuestionAnswers() async {
        let loader = BusinessSlotLoader()
        let (asked, tellAsked) = AsyncStream<Void>.makeStream()
        let (answer, letAnswer) = AsyncStream<Void>.makeStream()
        let slow = Task {
            await loader.load {
                tellAsked.yield()
                for await _ in answer { break }
                throw URLError(.timedOut)
            }
        }
        for await _ in asked { break }
        await loader.load { [] }
        letAnswer.yield()
        await slow.value
        #expect(loader.state == .loaded([]))
    }

    /// Midnight in Kyiv is still the day before in Zurich.
    @Test func theTappedDayIsAskedFor() throws {
        var kyiv = Calendar(identifier: .gregorian)
        kyiv.timeZone = try #require(TimeZone(identifier: "Europe/Kyiv"))
        let day = try #require(kyiv.date(from: DateComponents(year: 2027, month: 1, day: 5)))
        #expect(BusinessProAPI.slotDay(day, calendar: kyiv) == "2027-01-05")
    }

    // MARK: Lists

    @Test func visitsAreSplitByTimeAndState() {
        let all = [
            booking("late", start: 9000), booking("soon", start: 3600, status: "requested"), booking("running", start: -600),
            booking("cancelled", start: 7200, status: "cancelled"), booking("over", start: -9000)
        ]
        #expect(MyVisitsStore.upcoming(all, now: now).map(\.id) == ["running", "soon", "late"])
        #expect(MyVisitsStore.past(all, now: now).map(\.id) == ["cancelled", "over"])
    }

    @Test func whoeverComesBackIsNotLost() {
        let over = booking("1", start: -20_000, status: "completed"), ahead = booking("2", start: 9000)
        #expect(BusinessLeadGroup(lead("lost"), booking: nil, now: now) == .closed)
        #expect(BusinessLeadGroup(lead("lost", wrote: -60), booking: nil, now: now) == .new)
        // The words that were there when the owner closed it do not open it again.
        #expect(BusinessLeadGroup(lead("lost", wrote: -9000), booking: nil, now: now) == .closed)
        #expect(BusinessLeadGroup(lead("lost", wrote: -60, mine: true), booking: nil, now: now) == .closed)
        #expect(BusinessLeadGroup(lead("completed", wrote: -60), booking: over, now: now) == .new)
        #expect(BusinessLeadGroup(lead("booked", wrote: -60), booking: ahead, now: now) == .booked)
        #expect(BusinessLeadGroup(lead("replied"), booking: ahead, now: now) == .booked)
        #expect(BusinessLeadGroup(lead("booked"), booking: booking("3", start: 9000, status: "cancelled"), now: now) == .active)
        #expect(BusinessLeadGroup(lead("booked", wrote: -60), booking: booking("3", start: 9000, status: "cancelled"), now: now) == .new)
    }

    @Test func historyKnowsTheLatestState() {
        let old = booking("1", start: -9000, client: "c"), fresh = booking("1", start: -9000, status: "no_show", client: "c")
        let list = BusinessClientCard.history(of: "c", all: [old, booking("0", start: -99_000, client: "c"), booking("x", start: 0, client: "other")], recent: [fresh])
        #expect(list.map(\.id) == ["1", "0"] && list[0].status == "no_show")
    }

    // MARK: Changes

    @Test func aBookingIsNotInItsOwnWay() {
        let mine = booking("1", start: 3600), other = booking("2", start: 9000)
        #expect(BusinessMoveSheet.clash(at: mine.startsAt.addingTimeInterval(600), moving: mine, among: [mine, other]) == nil)
        #expect(BusinessMoveSheet.clash(at: other.startsAt.addingTimeInterval(-600), moving: mine, among: [mine, other])?.id == "2")
        #expect(BusinessMoveSheet.clash(at: other.endsAt, moving: mine, among: [mine, other]) == nil)
    }

    @Test func theServerReadsTheNewTime() throws {
        let data = try BusinessProAPI.rescheduleBody(startsAt: now)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: String])
        #expect(Array(body.keys) == ["starts_at"])
        let time = try #require(body["starts_at"].flatMap { ISO8601DateFormatter().date(from: $0) })
        #expect(time == now)
    }

    @Test func anEmptiedFieldIsCleared() throws {
        let changes = BusinessClientChanges(displayName: "Olena", email: nil, phone: "+41 79 123 45 67", language: nil, notes: "")
        let data = try BusinessProAPI.encoded(changes)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["email"] is NSNull && body["language"] is NSNull)
        #expect(body["phone"] as? String == "+41 79 123 45 67")
    }

    @Test func bookingAgainKeepsTheVisit() {
        let client = BusinessClientItem(
            id: "c", businessUserID: "b", customerUserID: nil, displayName: "Olena K", email: nil, phone: nil, language: nil, notes: "", tags: [],
            bookingCount: 1, completedCount: 1, totalSpendCents: 7_500, lastActivityAt: nil, createdAt: now, updatedAt: now
        )
        var draft = BusinessBookingDraft(day: nil, rules: [], bookings: [])
        draft.repeat(client, last: booking("1", start: -90_000, length: 4500), service: nil)
        let payload = draft.payload(currency: "CHF")
        #expect(payload.clientID == "c" && payload.customerName == "Olena K")
        #expect(payload.priceCents == 7_500 && payload.location == "Bahnhofstrasse 1")
        #expect(payload.endsAt.timeIntervalSince(payload.startsAt) == 4500)
    }
}
