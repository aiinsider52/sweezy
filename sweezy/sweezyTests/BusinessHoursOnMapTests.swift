import Foundation
import Testing
@testable import sweezy

@Suite("Business hours on the map")
struct BusinessHoursOnMapTests {
    private func place(hours: String, closed: String = "[]") throws -> Place {
        let json = """
        {"user_id": "7B0C7D5E-3B1B-4C0D-9C6D-0B6D6F5E1A11", "kind": "business", "display_name": "Salon", "tagline": null,
         "category": "beauty", "country_code": "CH", "subdivision_code": "ZH", "city": "Zürich", "languages": ["uk"],
         "logo_url": null, "cover_url": null, "latitude": 47.37, "longitude": 8.54, "is_verified": true,
         "average_rating": null, "review_count": 0, "plan": "free", "is_sponsored": false, "top_offer_label": null\(hours.isEmpty ? "" : ", \"opening_hours\": \(hours), \"closed_days\": \(closed)")}
        """
        let business = try JSONDecoder().decode(BusinessSummary.self, from: Data(json.utf8))
        return try #require(Place(business: business))
    }

    private func moment(_ day: Int, _ hour: Int) throws -> Date {
        try #require(Place.localCalendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour)))
    }

    private let week = """
    [{"weekday": 0, "start_time": "09:00", "end_time": "12:00"}, {"weekday": 0, "start_time": "13:00", "end_time": "18:00"},
     {"weekday": 6, "start_time": "10:00", "end_time": "14:00"}]
    """

    @Test("Monday and Sunday land on the right days")
    func weekdays() throws {
        let place = try place(hours: week)
        // 11 January 2027 is a Monday, the 17th a Sunday.
        #expect(place.openState(at: try moment(11, 10)) == .open(until: Time(hour: 12, minute: 0)))
        #expect(place.openState(at: try moment(11, 12)) == .opensToday(at: Time(hour: 13, minute: 0)))
        #expect(place.openState(at: try moment(17, 11)) == .open(until: Time(hour: 14, minute: 0)))
        #expect(place.openState(at: try moment(17, 20)) == .opensTomorrow(at: Time(hour: 9, minute: 0)))
    }

    @Test("A day the owner closed is closed")
    func dayOff() throws {
        let place = try place(hours: week, closed: "[\"2027-01-11\"]")
        #expect(place.openState(at: try moment(11, 10)) == .closed)
        #expect(place.openState(at: try moment(17, 11)).isOpen)
    }

    @Test("An older server without hours still gives a pin")
    func olderServer() throws {
        #expect(try place(hours: "").openState(at: try moment(11, 10)) == .unknown)
    }
}
