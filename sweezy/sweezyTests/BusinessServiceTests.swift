import Foundation
import Testing
@testable import sweezy

/// The form for a new service: what is still missing, how a price is typed, what the server gets.
@MainActor
struct BusinessServiceTests {
    @Test func namesWhatIsMissing() {
        var draft = BusinessServiceDraft()
        #expect(draft.missing == [.title, .price])
        draft.title = " Стрижка "
        #expect(draft.missing == [.price] && draft.isDone(.title) && !draft.isDone(.price))
        draft.pricing = .agreed
        #expect(draft.missing.isEmpty, "a price that is agreed later is an answer too")
        draft.pricing = .range
        #expect(draft.missing == [.price, .upperPrice])
        draft.amount = "80"
        draft.upperAmount = "60"
        #expect(draft.isUpsideDown && draft.missing == [.upperPrice])
        draft.upperAmount = "120"
        #expect(draft.missing.isEmpty && draft.isDone(.price))
    }

    @Test func pricesAreTypedWithTwoDigitsAfterTheComma() {
        #expect(BusinessAmount.clean("80") == "80")
        #expect(BusinessAmount.clean("79,955") == "79,95")
        #expect(BusinessAmount.clean("79.9.5") == "79.95")
        #expect(BusinessAmount.clean("CHF 45,-") == "45,")
        #expect(BusinessAmount.clean(",5") == "5")
        #expect(BusinessAmount.clean("007") == "7")
        #expect(BusinessAmount.clean("0,50") == "0,50")
        #expect(BusinessAmount.clean("123456789") == "1000000", "the server takes no more")
        #expect(BusinessAmount.clean("ціна") == "")
        #expect(BusinessServiceDraft(amount: "79,95").cents == 7995)
        #expect(BusinessServiceDraft(amount: "45,").cents == 4500)
    }

    @Test func lengthStaysWithinADay() {
        #expect(BusinessLengthRows.changed(15, by: -15) == 15)
        #expect(BusinessLengthRows.changed(480, by: 15) == 480)
        #expect(BusinessLengthRows.changed(60, by: 15) == 75)
        #expect(BusinessText.duration(45) == "bm.duration.minutes".localized(with: "45"))
        #expect(BusinessText.duration(120) == "bm.duration.hours".localized(with: "2"))
        #expect(BusinessText.duration(135) == "bm.duration.hours".localized(with: "2") + " " + "bm.duration.minutes".localized(with: "15"))
    }

    @Test func editingStartsWithWhatIsSaved() throws {
        func service(_ price: Int?, _ upper: Int?) throws -> BusinessServiceItem {
            let json: [String: Any] = [
                "id": "s", "business_user_id": "o", "listing_id": "l", "title": "Манікюр", "description": "З покриттям", "category": "beauty",
                "duration_minutes": 600, "price_cents": price as Any? ?? NSNull(), "price_to_cents": upper as Any? ?? NSNull(), "currency": "CHF",
                "delivery_mode": "mobile", "buffer_minutes": 10, "is_active": true, "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-01T10:00:00Z"
            ]
            return try ChatAPI.decoder.decode(BusinessServiceItem.self, from: JSONSerialization.data(withJSONObject: json))
        }
        func sent(_ draft: BusinessServiceDraft) throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(draft.changes)) as? [String: Any])
        }
        var draft = BusinessServiceDraft(try service(6000, 8050))
        #expect(draft.missing.isEmpty && draft.pricing == .range && draft.cents == 6000 && draft.upperCents == 8050)
        #expect(draft.minutes == 600 && draft.place == .mobile && draft.about == "З покриттям")

        // One price instead of two: the old second one has to be taken away by name.
        draft.pricing = .exact
        let exact = try sent(draft)
        #expect(exact["price_cents"] as? Int == 6000 && exact["price_to_cents"] is NSNull)
        #expect(exact["listing_id"] == nil && exact["buffer_minutes"] == nil, "what the form does not show stays as it was")
        draft.pricing = .agreed
        #expect(try sent(draft)["price_cents"] is NSNull)

        let single = BusinessServiceDraft(try service(7505, nil)), open = BusinessServiceDraft(try service(nil, nil))
        #expect(single.amount.hasSuffix("05") && single.cents == 7505 && open.pricing == .agreed)
    }

    @Test func serverGetsWhatWasChosen() throws {
        var draft = BusinessServiceDraft(title: " Манікюр ", minutes: 90, pricing: .range, amount: "60", upperAmount: "80,50", place: .mobile, about: " З покриттям\n")
        func sent() throws -> [String: Any] {
            let data = try JSONEncoder().encode(draft.payload(category: "beauty", currency: "CHF"))
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let range = try sent()
        #expect(range["title"] as? String == "Манікюр" && range["description"] as? String == "З покриттям")
        #expect(range["price_cents"] as? Int == 6000 && range["price_to_cents"] as? Int == 8050)
        #expect(range["duration_minutes"] as? Int == 90 && range["delivery_mode"] as? String == "mobile")
        #expect(range["category"] as? String == "beauty" && range["currency"] as? String == "CHF")

        draft.pricing = .exact
        #expect(try sent()["price_to_cents"] == nil, "a second price left over from the range stays here")
        draft.pricing = .agreed
        #expect(try sent()["price_cents"] == nil)
        draft.pricing = .range
        draft.upperAmount = "60"
        #expect(try sent()["price_to_cents"] == nil, "60 to 60 is one price")
    }
}
