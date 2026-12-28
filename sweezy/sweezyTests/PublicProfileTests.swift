import Foundation
import Testing
@testable import sweezy

@Suite("Public profile page")
struct PublicProfileTests {
    private func profile(_ listings: [[String: Any]], month: String = "2026-10") throws -> PublicUserProfile {
        let base: [String: Any] = [
            "listing_type": "service", "title": "T", "category": "other", "canton": "TG", "is_free": false,
            "image_urls": [String](), "is_verified": false
        ]
        let fields: [String: Any] = [
            "user_id": "u", "display_name": "A", "initials": "A", "registered_month": month, "is_verified": true,
            "trust_badges": [String](), "review_count": 0, "viewer_has_blocked": false,
            "active_listings": listings.enumerated().map { index, more in base.merging(["id": "\(index)"]) { $1 }.merging(more) { $1 } }
        ]
        return try JSONDecoder().decode(PublicUserProfile.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    @Test func aPriceKeepsItsCurrency() throws {
        let page = try profile([
            ["country_code": "DE", "subdivision_code": "DE-BE", "currency_code": "EUR", "price_minor": 25000, "price_chf": 250],
            ["currency_code": "EUR", "price_chf": 80],
            ["price_info": "120", "currency_code": "CHF"],
            ["price_info": "35 CHF/год"]
        ])
        let prices = page.activeListings.map(\.priceText)
        #expect(prices[0].contains("€") && prices[0].contains("250"))
        #expect(prices[1] == "EUR 80")
        #expect(prices[2] == "CHF 120")
        #expect(prices[3] == "35 CHF/год")
        let amounts = page.activeListings.map(\.hasAmount)
        #expect(amounts == [true, true, true, true])
    }

    @Test func noAmountIsSaidInWords() throws {
        let page = try profile([["price_info": "За домовленістю"], [:]])
        #expect(page.activeListings.map(\.hasAmount) == [false, false])
        #expect(page.activeListings.map(\.priceText.isEmpty) == [false, false])
    }

    @Test func onePlaceIsAFactAndSeveralStandOnTheOffers() throws {
        let one = try profile([["subdivision_code": "TG"], ["subdivision_code": "TG"]])
        #expect(one.placeText != nil && !one.hasSeveralPlaces)
        let two = try profile([["subdivision_code": "TG"], ["subdivision_code": "ZH"]])
        #expect(two.placeText == nil && two.hasSeveralPlaces)
        let none = try profile([])
        #expect(none.placeText == nil)
    }

    @Test func theMonthIsReadable() throws {
        let page = try profile([])
        #expect(page.memberSince(locale: Locale(identifier: "en")) == "Oct 2026")
        #expect(page.memberSince(locale: Locale(identifier: "uk"))?.contains("2026-10") == false)
        for broken in ["2026-13", ""] {
            let page = try profile([], month: broken)
            #expect(page.memberSince(locale: Locale(identifier: "en")) == nil)
        }
    }

    @Test func filtersNeedBothKinds() throws {
        let mixed = try profile([["listing_type": "service"], ["listing_type": "item"]])
        let items = try profile([["listing_type": "item"], ["listing_type": "item"]])
        #expect(mixed.offersBothKinds && !items.offersBothKinds)
    }
}
