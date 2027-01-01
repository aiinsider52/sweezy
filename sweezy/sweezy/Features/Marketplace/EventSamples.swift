#if DEBUG
import Foundation

extension EventListing {
    /// Events in every state, for the read-only pages the UI tests look at. Never sent anywhere.
    static func samples(now: Date = Date()) -> [EventListing] {
        [
            sample("club", "Мовний клуб у Вінтертурі", .language, .approved, day: 2, from: 18, to: 20, now: now,
                   city: "Winterthur", venue: "Alte Kaserne", views: 128),
            sample("market", "Український різдвяний ярмарок", .community, .pending, day: 4, from: 11, to: 19, days: 2, now: now,
                   city: "Zürich", venue: "Bäckeranlage"),
            sample("kids", "Ранок казок для малечі", .kids, .rejected, day: 9, from: 10, to: 12, now: now,
                   city: "Bern", canton: "BE", price: "10 CHF", reason: "Додай, для якого віку подія та чи потрібен запис."),
            sample("run", "Пробіжка навколо озера", .sports, .approved, day: -12, from: 9, to: 11, now: now,
                   city: "Zug", canton: "ZG", venue: "Seepromenade", views: 46)
        ]
    }

    private static func sample(
        _ id: String, _ title: String, _ category: EventCategory, _ status: ListingStatus,
        day: Int, from: Int, to: Int, days: Int = 0, now: Date,
        city: String, canton: String = "ZH", venue: String? = nil, price: String? = nil, views: Int = 0, reason: String? = nil
    ) -> EventListing {
        let calendar = Calendar.current
        func moment(_ day: Int, _ hour: Int) -> String {
            let date = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: now)) ?? now
            return ISO8601DateFormatter().string(from: calendar.date(byAdding: .hour, value: hour, to: date) ?? date)
        }
        var fields: [String: Any] = [
            "id": id, "title": title, "category": category.rawValue, "status": status.rawValue,
            "description": "Зустрічаємось, знайомимось і говоримо. Візьми друзів і гарний настрій.",
            "canton": canton, "subdivision_code": canton, "city": city, "is_free": price == nil,
            "starts_at": moment(day, from), "ends_at": moment(day + days, to),
            "contact_type": "telegram", "contact_value": "@klub", "organizer_name": "Олена", "view_count": views
        ]
        fields["venue_name"] = venue
        fields["price_info"] = price
        fields["rejection_reason"] = reason
        // The fields above are complete, so this cannot fail.
        // swiftlint:disable:next force_try
        return try! JSONDecoder().decode(EventListing.self, from: JSONSerialization.data(withJSONObject: fields))
    }
}
#endif
