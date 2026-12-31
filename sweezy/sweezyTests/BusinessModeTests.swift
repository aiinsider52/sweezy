import Foundation
import Testing
import UIKit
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

    @Test func savedAddressComesBackInParts() {
        let full = PostalAddress(line: "Musterstrasse 14, 8004 Zürich", town: "Zürich")
        #expect(full == PostalAddress(street: "Musterstrasse 14", postcode: "8004", town: "Zürich"))
        #expect(full.line == "Musterstrasse 14, 8004 Zürich")
        let townOnly = PostalAddress(line: "8004 Zürich", town: "Zürich")
        #expect(townOnly == PostalAddress(postcode: "8004", town: "Zürich"))
        #expect(townOnly.line == "8004 Zürich")
        let yard = PostalAddress(line: "Hof 3, Musterstrasse 1, 10115 Berlin", town: "Berlin")
        #expect(yard.street == "Hof 3, Musterstrasse 1" && yard.postcode == "10115")
        // Pages saved before the postcode had a field of its own keep their line.
        let old = PostalAddress(line: "Musterstrasse 14", town: "Zürich")
        #expect(old.line == "Musterstrasse 14")
        #expect(old.full == "Musterstrasse 14, Zürich")
        #expect(full.full == "Musterstrasse 14, 8004 Zürich")
        #expect(PostalAddress(line: nil, town: "").line == nil)
    }

    @Test func addressNamesWhatIsMissing() {
        var address = PostalAddress()
        #expect(address.missing(in: .switzerland, needsStreet: true) == .postcode)
        address.postcode = PostalAddress.postcode("CH-9320 7", in: .switzerland)
        #expect(address.postcode == "9320")
        #expect(address.missing(in: .germany, needsStreet: true) == .postcode, "a German postcode has five digits")
        #expect(address.missing(in: .switzerland, needsStreet: true) == .town)
        address.town = "Arbon"
        #expect(address.missing(in: .switzerland, needsStreet: true) == .street)
        #expect(address.missing(in: .switzerland, needsStreet: false) == nil)
        address.street = "Teststrasse 3"
        #expect(address.missing(in: .switzerland, needsStreet: true) == nil)
        #expect(address.line == "Teststrasse 3, 9320 Arbon")
        #expect(BusinessShop.houseNumber(in: address.line) == "3")
    }

    @Test func savedNumbersAreUnderstood() {
        for text in ["044 555 01 23", "+41 (0)44 555-01-23", "0041 44 555 01 23", "+41445550123"] {
            let phone = PhoneNumber(text, home: "CH")
            #expect(phone.country.region == "CH")
            #expect(phone.isValid)
            #expect(phone.line == "+41 44 555 01 23")
        }
        #expect(PhoneNumber("+380 67 123 45 67", home: "CH").country.region == "UA")
        #expect(PhoneNumber("+423 660 12 34", home: "CH").country.region == "LI")
        #expect(PhoneNumber("0664 1234567", home: "AT").line == "+43 664 1234567")
        #expect(PhoneNumber("+39 06 1234567", home: "CH").line == "+39 06 1234567", "in Italy the zero stays")
        #expect(PhoneNumber(nil, home: "DE").line == nil)
        #expect(PhoneNumber("", home: "DE").country.region == "DE")
    }

    @Test func numberIsCheckedForItsCountry() throws {
        var phone = PhoneNumber(nil, home: "CH")
        phone.enter("0877 777 77")
        #expect(!phone.isValid)
        #expect(phone.digits.count == 8 && phone.digitsNeeded == "9")
        phone.enter("079 123 45 67")
        #expect(phone.isValid)
        phone.tidy()
        #expect(phone.national == "79 123 45 67")
        // Typing a calling code moves the flag as soon as the code is complete.
        phone.enter("+38")
        #expect(phone.country.region == "CH" && !phone.isValid)
        phone.enter("+380")
        #expect(phone.country.region == "UA" && phone.national.isEmpty)
        phone.country = try #require(DialCountry.find("DE"))
        phone.enter("1512 3456789")
        #expect(phone.line == "+49 1512 3456789")
    }

    @Test func callingCodesAreComplete() {
        #expect(DialCountry.common.map(\.code) == ["41", "49", "43", "423", "380"])
        #expect(Set(DialCountry.all.map(\.region)).count == DialCountry.all.count)
        for country in DialCountry.all {
            #expect(country.region.count == 2 && !country.code.isEmpty && country.code.allSatisfy(\.isASCIIDigit))
            // Otherwise the first match while typing would be the wrong country.
            #expect(!DialCountry.all.contains { $0.code != country.code && $0.code.hasPrefix(country.code) })
        }
    }

    @Test func emailNeedsBothSides() {
        #expect(BusinessRegistration.isEmail(" salon@example.com "))
        for wrong in ["", "salon", "salon@", "salon@example", "a b@example.com", "@example.com"] { #expect(!BusinessRegistration.isEmail(wrong)) }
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

    /// The next account on this phone sees nothing of the business before it.
    @Test func anotherAccountSeesNothingOfTheLastOne() {
        let store = BusinessModeStore()
        defer { store.follow(account: nil) }
        store.follow(account: "test-\(UUID().uuidString)")
        var settings = BusinessAISettings.empty
        settings.aiBusinessFacts = "Only for the owner"
        store.model.aiSettings = settings
        store.model.error = "x"
        store.growth.error = "x"
        store.follow(account: "test-\(UUID().uuidString)")
        #expect(store.model.aiSettings == .empty)
        #expect(store.model.error == nil && store.growth.error == nil)
        #expect(store.model.team.isEmpty && store.model.documents.isEmpty && store.growth.plan == nil)
    }

    /// Every trade has a building of its own, in all three states.
    @Test func everyTradeHasItsShop() {
        let looks = BusinessCategory.allCases.map(BusinessShopLook.init)
        #expect(Set(looks).count == BusinessCategory.allCases.count)
        for look in looks {
            for name in [look.lit, look.dark, look.plain] {
                let picture = UIImage(named: name)
                #expect(picture?.cgImage.map { "\($0.width)x\($0.height)" } == "900x619", "\(name)")
            }
        }
        // The first five keep the names they were drawn under.
        #expect(BusinessShopLook(.retail).lit == "business-shop-on")
        #expect(BusinessShopLook(.beauty).lit == "business-shop-salon-on")
        #expect(BusinessShopLook(.food).lit == "business-shop-cafe-on")
        #expect(BusinessShopLook(.repair).lit == "business-shop-workshop-on")
        #expect(BusinessShopLook(.legal).lit == "business-shop-office-on")
    }

    /// A guest may look at the invitation, and after signing in goes on from there.
    @Test func aGuestGoesOnAfterSigningIn() {
        let store = BusinessModeStore()
        let id = "test-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "business.mode.\(id)") }
        store.follow(account: nil)
        #expect(store.isGuest)
        store.switchMode(toBusiness: true, from: .zero, animated: false)
        #expect(store.isBusiness)
        #expect(store.isOffline == false)
        store.follow(account: id)
        #expect(store.isBusiness)
        #expect(store.isGuest == false)
        #expect(store.isOffline == false, "no word about the internet before the first answer")
        store.follow(account: nil)
        store.follow(account: "test-other")
        #expect(store.isBusiness == false)
    }
}
