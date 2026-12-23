import XCTest
@testable import sweezy

/// Changing a listing that was sent already.
final class ListingDraftTests: XCTestCase {
    private func listing(_ fields: [String: Any] = [:]) throws -> ServiceListing {
        let base: [String: Any] = [
            "id": "1", "listing_type": "item", "title": "Диван IKEA", "description": "Світлий, без плям, самовивіз у Цюриху.",
            "category": "furniture", "canton": "ZH", "subdivision_code": "ZH", "price_chf": 180, "price_minor": 18000,
            "currency_code": "CHF", "negotiable": true, "condition": "used", "contact_type": "telegram", "contact_value": "@olena",
            "author_name": "Олена", "status": "approved", "image_urls": ["/media/a.jpg", "/media/b.jpg"]
        ]
        let data = try JSONSerialization.data(withJSONObject: base.merging(fields) { $1 })
        return try JSONDecoder().decode(ServiceListing.self, from: data)
    }

    private func service(_ fields: [String: Any] = [:]) throws -> ServiceListing {
        try listing(["listing_type": "service", "category": "tutoring", "price_info": "35 CHF/год", "price_chf": NSNull(),
                     "price_minor": NSNull(), "condition": NSNull(), "negotiable": false].merging(fields) { $1 })
    }

    private func json(_ update: ServiceListingUpdate) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(update)) as? [String: Any])
    }

    func testAnUntouchedListingHasNothingToSave() throws {
        for listing in [try listing(), try service()] {
            let original = ListingDraft(listing: listing)
            var draft = original
            draft.title += "  "
            XCTAssertEqual(draft.changedParts(from: original), [])
            XCTAssertNil(draft.problem(from: original))
            XCTAssertTrue(try json(draft.update(from: original)).isEmpty)
        }
    }

    /// The old form sent the price of goods as a text, which changed nothing.
    func testANewPriceOfGoodsIsSentInBothUnits() throws {
        let original = ListingDraft(listing: try listing())
        var draft = original
        draft.amountText = "150"
        XCTAssertEqual(draft.changedParts(from: original), [.price])
        let sent = try json(draft.update(from: original))
        XCTAssertEqual(sent["price_chf"] as? Int, 150)
        XCTAssertEqual(sent["price_minor"] as? Int, 15000)
        XCTAssertEqual(sent["is_free"] as? Bool, false)
        XCTAssertNil(sent["price_info"])
        XCTAssertNil(sent["title"])
    }

    func testGivingAwayRemovesTheAmount() throws {
        let original = ListingDraft(listing: try listing())
        var draft = original
        draft.isFree = true
        let sent = try json(draft.update(from: original))
        XCTAssertEqual(sent["is_free"] as? Bool, true)
        XCTAssertTrue(sent["price_chf"] is NSNull)
        XCTAssertTrue(sent["price_minor"] is NSNull)
        XCTAssertEqual(sent["negotiable"] as? Bool, false)
        XCTAssertEqual(draft.priceTag, "marketplace.price.free".localized)
        XCTAssertEqual(draft.priceNotes, [ItemCondition.used.displayName])
    }

    func testAnEmptyPriceOfAServiceIsCleared() throws {
        let original = ListingDraft(listing: try service())
        var draft = original
        draft.priceInfo = " "
        XCTAssertEqual(draft.changedParts(from: original), [.price])
        XCTAssertNil(draft.problem(from: original), "a service may go without a price")
        XCTAssertFalse(draft.isPriced)
        XCTAssertTrue(try json(draft.update(from: original))["price_info"] is NSNull)
    }

    func testOnlyAChangedPartCanStandInTheWay() throws {
        let original = ListingDraft(listing: try listing(["description": "Коротко про"]))
        var draft = original
        draft.region = "BE"
        XCTAssertNil(draft.problem(from: original), "an old short description is not touched")
        draft.about = "Зовсім"
        XCTAssertEqual(draft.problem(from: original), .about)
        draft.title = "Ді"
        XCTAssertEqual(draft.problem(from: original), .title)
        draft = original
        draft.amountText = ""
        XCTAssertEqual(draft.problem(from: original), .price)
    }

    func testPhotosAreSentInTheirNewOrder() throws {
        let original = ListingDraft(listing: try listing())
        var draft = original
        draft.photos.reverse()
        draft.condition = .likeNew
        draft.region = "BE"
        XCTAssertEqual(draft.changedParts(from: original), [.photos, .condition, .region])
        let sent = try json(draft.update(from: original))
        XCTAssertEqual(sent["image_urls"] as? [String], ["/media/b.jpg", "/media/a.jpg"])
        XCTAssertEqual(sent["condition"] as? String, "like_new")
        XCTAssertEqual(sent["subdivision_code"] as? String, "BE")
        XCTAssertNil(sent["price_chf"])
        draft.photos = []
        XCTAssertEqual(try json(draft.update(from: original))["image_urls"] as? [String], [])
    }

    func testAPickedPhotoIsMadeSmallEnoughToUpload() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 3600, height: 2400), format: format).jpegData(withCompressionQuality: 0.9) {
            UIColor.orange.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 3600, height: 2400))
        }
        let picked = await ListingPhoto.prepare(large)
        XCTAssertEqual(try XCTUnwrap(picked).image.size, CGSize(width: 1800, height: 1200))
        let nothing = await ListingPhoto.prepare(Data("not a photo".utf8))
        XCTAssertNil(nothing)
    }
}
