import Foundation
import Testing
@testable import sweezy

/// The parts of the business mode that decide something: whose turn it is, which days are offered to close, how an address is read.
@MainActor
struct BusinessModeTests {
    private func lead(status: String, mine: Bool?, desiredAt: Date? = nil) throws -> BusinessLead {
        let now = ISO8601DateFormatter().string(from: Date())
        var json: [String: Any] = [
            "id": "lead", "business_user_id": "owner", "customer_name": "Марія К.", "status": status, "source": "chat",
            "notes": "", "created_at": now, "updated_at": now
        ]
        json["last_message_mine"] = mine
        if let desiredAt { json["desired_at"] = ISO8601DateFormatter().string(from: desiredAt) }
        return try ChatAPI.decoder.decode(BusinessLead.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func leadSaysWhoseTurnItIs() throws {
        #expect(BusinessLeadState(try lead(status: "new", mine: false), booking: nil).text == nil)
        #expect(BusinessLeadState(try lead(status: "replied", mine: true), booking: nil).text == "bm.lead.their_turn".localized)
        #expect(BusinessLeadState(try lead(status: "replied", mine: false), booking: nil).text == "bm.lead.your_turn".localized)
        let date = Date().addingTimeInterval(86_400)
        #expect(BusinessLeadState(try lead(status: "booked", mine: true, desiredAt: date), booking: nil).text?.contains(BusinessText.time(date)) == true)
    }

    @Test func oneLineOfAddressIsSplit() {
        let full = BusinessRegistration.split("Musterstrasse 14, 8004 Zürich")
        #expect(full.street == "Musterstrasse 14")
        #expect(full.city == "Zürich")
        let townOnly = BusinessRegistration.split("8004 Zürich")
        #expect(townOnly.street == nil)
        #expect(townOnly.city == "Zürich")
        #expect(BusinessRegistration.split("Zürich").city == "Zürich")
        #expect(BusinessRegistration.split("Hof 3, Musterstrasse 1, 10115 Berlin Mitte").street == "Hof 3, Musterstrasse 1")
        #expect(BusinessRegistration.split("Hof 3, Musterstrasse 1, 10115 Berlin Mitte").city == "Berlin Mitte")
    }

    @Test func contactIsAPhoneOrAnAddress() {
        #expect(BusinessRegistration.contact(" 044 555 01 23 ").phone == "044 555 01 23")
        #expect(BusinessRegistration.contact("+41 (0)44 555-01-23").phone != nil)
        #expect(BusinessRegistration.contact("salon@example.com").email == "salon@example.com")
        for wrong in ["", "12", "salon", "salon@", "salon@example", "a b@example.com", "@example.com"] {
            let found = BusinessRegistration.contact(wrong)
            #expect(found.phone == nil && found.email == nil)
        }
    }

    @Test func houseNumberHangsByTheDoor() {
        #expect(BusinessShop.houseNumber(in: "Musterstrasse 14, 8004 Zürich") == "14")
        #expect(BusinessShop.houseNumber(in: "Musterstrasse 14a") == "14a")
        #expect(BusinessShop.houseNumber(in: "Musterstrasse") == nil)
        #expect(BusinessShop.houseNumber(in: "8004 Zürich") == nil)
        #expect(BusinessShop.houseNumber(in: nil) == nil)
    }

    @Test func christmasDaysAreOfferedOnceAndInOrder() throws {
        let now = try #require(HolidayCatalog.dayFormatter.date(from: "2026-12-22"))
        for country in ResidenceCountry.allCases {
            let days = BusinessHolidayCard.upcoming(country: country, region: country == .switzerland ? "ZH" : nil, now: now)
            #expect(days.map { Calendar.current.component(.day, from: $0.date) } == [24, 25, 26])
        }
        let summer = try #require(HolidayCatalog.dayFormatter.date(from: "2026-07-02"))
        #expect(BusinessHolidayCard.upcoming(country: .germany, region: nil, now: summer).isEmpty)
    }

    @Test func answersFollowTheCustomersLanguage() {
        #expect(BusinessReply.language(of: "Guten Tag, haben Sie morgen einen Termin für einen Haarschnitt frei?") == .de)
        #expect(BusinessReply.language(of: "Добрий день! Чи є вільний час на стрижку завтра?") == .uk)
        #expect(BusinessReply.language(of: "Hi", known: "de") == .de)
        #expect(BusinessReply.text("bm.say.later", in: .de).hasPrefix("Danke"))
        #expect(BusinessReply.text("bm.say.slot", in: .uk, "Маріє", "ср 23.12, 10:00").contains("ср 23.12, 10:00"))
    }

    @Test func pricesAndHoursReadNaturally() throws {
        let now = ISO8601DateFormatter().string(from: Date())
        func service(_ cents: Int?, to upper: Int? = nil) throws -> BusinessServiceItem {
            var json: [String: Any] = [
                "id": "s", "business_user_id": "o", "title": "Стрижка", "description": "", "category": "beauty", "duration_minutes": 60,
                "currency": "CHF", "delivery_mode": "onsite", "buffer_minutes": 0, "is_active": true, "created_at": now, "updated_at": now
            ]
            json["price_cents"] = cents
            json["price_to_cents"] = upper
            return try ChatAPI.decoder.decode(BusinessServiceItem.self, from: JSONSerialization.data(withJSONObject: json))
        }
        #expect(BusinessText.price(try service(7500)) == "75 CHF")
        #expect(BusinessText.price(try service(7500, to: 9000)) == "75–90 CHF")
        #expect(BusinessText.price(try service(nil)) == "")
        func rule(_ day: Int, _ start: String = "09:00", _ end: String = "18:00") -> BusinessAvailabilityRule {
            BusinessAvailabilityRule(id: "\(day)-\(start)", weekday: day, startTime: start, endTime: end, isActive: true)
        }
        #expect(BusinessText.hours((0...4).map { rule($0) }).hasSuffix("9–18"))
        #expect(BusinessText.hours((0...4).map { rule($0) }).contains("–"))
        #expect(BusinessText.hours([rule(0), rule(1, "10:00", "14:30")]).contains("9") == false)
        #expect(BusinessText.hours([]) == "")
    }

    /// A key without a translation would show up on the screen as "bm.something".
    @Test func everyTextExistsInEveryLanguage() throws {
        var keys: [String: Set<String>] = [:]
        for language in ["uk", "de", "en"] {
            let path = try #require(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language))
            let table = try #require(NSDictionary(contentsOfFile: path) as? [String: String])
            keys[language] = Set(table.keys.filter { $0.hasPrefix("bm.") })
            #expect(table.filter { $0.key.hasPrefix("bm.") }.allSatisfy { !$0.value.isEmpty })
        }
        #expect(keys["uk"] == keys["de"])
        #expect(keys["uk"] == keys["en"])
        for tab in BusinessTab.allCases { #expect(tab.title.hasPrefix("bm.") == false) }
        for category in BusinessCategory.allCases { #expect(keys["uk"]?.contains("bm.category.\(category.rawValue)") == true) }
    }

    /// Someone signed out never lands on the owner's side, and the mode belongs to one account.
    @Test func modeBelongsToTheAccount() {
        let store = BusinessModeStore()
        let id = "test-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "business.mode.\(id)") }
        store.follow(account: nil)
        #expect(store.isBusiness == false)
        UserDefaults.standard.set(true, forKey: "business.mode.\(id)")
        store.follow(account: "somebody-else")
        #expect(store.isBusiness == false)
        store.follow(account: id)
        #expect(store.isBusiness)
        store.follow(account: nil)
        #expect(store.isBusiness == false)
    }
}
