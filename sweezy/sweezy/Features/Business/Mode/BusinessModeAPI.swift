import Foundation

/// Requests only the business mode makes.
extension BusinessProAPI {
    static func bookings(from start: Date, to end: Date) async throws -> [BusinessBooking] {
        let format = ISO8601DateFormatter()
        return try await request("bookings?start=\(format.string(from: start))&end=\(format.string(from: end))")
    }

    /// Days nobody can book, as "yyyy-MM-dd" in the business's own calendar.
    static func closedDays() async throws -> [String] { try await request("closed-days") }

    static func setDays(_ days: [String], closed: Bool) async throws -> [String] {
        struct Payload: Encodable { let days: [String]; let closed: Bool }
        return try await request("closed-days", method: "PUT", body: try encoded(Payload(days: days, closed: closed)))
    }

    /// The nearest free times to offer a customer.
    static func freeSlots(serviceID: String?, limit: Int = 3, perDay: Int = 2) async throws -> [BusinessBookingSlot] {
        let service = serviceID.map { "&service_id=\($0)" } ?? ""
        return try await request("free-slots?limit=\(limit)&per_day=\(perDay)\(service)")
    }
}
