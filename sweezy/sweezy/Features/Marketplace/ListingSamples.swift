#if DEBUG
import UIKit

extension ServiceListing {
    /// Listings in every state, for the read-only pages the UI tests look at. Never sent anywhere.
    static func samples() -> [ServiceListing] {
        [
            sample("tutor", .service, "Німецька для початківців онлайн", "tutoring", .approved,
                   ["price_info": "35 CHF/год", "view_count": 212]),
            sample("sofa", .item, "Диван IKEA, майже новий", "furniture", .approved,
                   ["price_chf": 180, "price_minor": 18000, "negotiable": true, "condition": "like_new", "view_count": 64,
                    "image_urls": [samplePhoto("cityhub-zurich-chinagarten"), samplePhoto("cityhub-zurich-lake")]]),
            sample("stroller", .item, "Дитячий візочок", "kids", .rejected,
                   ["is_free": true, "condition": "used", "rejection_reason": "Додай хоча б одне фото й напиши, де можна забрати."]),
            sample("moving", .service, "Допоможу з переїздом", "moving", .pending, ["subdivision_code": "BE", "canton": "BE"])
        ]
    }

    /// A picture of the app under an address that is never asked for: it is in the memory already.
    static func samplePhoto(_ asset: String) -> String {
        let address = "https://sample.invalid/\(asset).jpg"
        if let image = UIImage(named: asset), let url = URL(string: address) {
            for size in RemoteImageSize.allCases { ImageMemoryCache.shared.insert(image, for: url, size: size) }
        }
        return address
    }

    private static func sample(
        _ id: String, _ type: ListingType, _ title: String, _ category: String, _ status: ListingStatus, _ more: [String: Any]
    ) -> ServiceListing {
        let fields: [String: Any] = [
            "id": id, "listing_type": type.rawValue, "title": title, "category": category, "status": status.rawValue,
            "description": "Пиши в будь-який час, відповідаю того ж дня. Забрати можна ввечері або на вихідних.",
            "canton": "ZH", "subdivision_code": "ZH", "contact_type": "telegram", "contact_value": "@olena", "author_name": "Олена"
        ]
        // The fields above are complete, so this cannot fail.
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(ServiceListing.self, from: JSONSerialization.data(withJSONObject: fields.merging(more) { $1 }))
    }
}
#endif
