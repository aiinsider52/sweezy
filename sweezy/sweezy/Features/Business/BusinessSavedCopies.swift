import Foundation

/// What the phone keeps of an account's visits and of an owner's day, for a place without a connection.
/// Every account has its own file under full protection; it goes when they sign out or erase the data on this phone.
enum BusinessSavedCopy {
    /// Raise it when a saved copy of an older app must not be read any more.
    private static let version = 1

    private struct Envelope<Content: Codable>: Codable {
        let version: Int
        let savedAt: Date
        let content: Content
    }

    enum Kind: String, CaseIterable {
        /// Visits the person has booked.
        case visits = "bookings.mine"
        /// The owner's bookings, customers and services.
        case workday = "business.day"
    }

    private static func key(_ kind: Kind, _ account: String) -> String { "\(kind.rawValue).\(account)" }

    static func save<Content: Codable>(_ content: Content, as kind: Kind, for account: String, at date: Date = Date()) {
        guard !account.isEmpty, let data = try? encode(content, at: date) else { return }
        try? ProtectedLocalStore.write(data, for: key(kind, account))
    }

    static func read<Content: Codable>(_ kind: Kind, for account: String, as type: Content.Type = Content.self) -> (content: Content, savedAt: Date)? {
        guard !account.isEmpty, let data = ProtectedLocalStore.data(for: key(kind, account)) else { return nil }
        return decode(data)
    }

    static func remove(_ kind: Kind, for account: String) { ProtectedLocalStore.remove(key(kind, account)) }

    /// Signing out leaves nobody's visits or customers behind.
    static func removeAll() {
        let folder = ProtectedLocalStore.fileURL(for: Kind.visits.rawValue).deletingLastPathComponent()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where Kind.allCases.contains(where: { name.hasPrefix($0.rawValue + ".") }) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    static func encode<Content: Codable>(_ content: Content, at date: Date) throws -> Data {
        try BusinessProAPI.encoded(Envelope(version: version, savedAt: date, content: content))
    }

    /// The dates are the ones `BusinessProAPI.encoded` writes. The decoder of the chat tries two formats for each of them,
    /// which takes too long for a file that is read while the app starts.
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    /// Nothing for a file that is broken or written by another version: the server has the real one.
    static func decode<Content: Codable>(_ data: Data) -> (content: Content, savedAt: Date)? {
        guard let envelope = try? decoder.decode(Envelope<Content>.self, from: data), envelope.version == version else { return nil }
        return (envelope.content, envelope.savedAt)
    }
}

/// The owner's day as it was when the server last answered.
struct BusinessWorkday: Codable {
    var profile: BusinessProfile
    var bookings: [BusinessBooking]
    var clients: [BusinessClientItem]
    var services: [BusinessServiceItem]
    var availability: [BusinessAvailabilityRule]
    var leads: [BusinessLead]
    var closedDays: [String]?
}

extension BusinessText {
    /// "14:05" today, "вт 30.12, 14:05" before that.
    static func savedAt(_ date: Date) -> String { Calendar.current.isDateInToday(date) ? time(date) : slot(date) }

    /// What to say when a request about a booking did not work out.
    static func problem(_ error: Error) -> String {
        (error as NSError).domain == NSURLErrorDomain ? "booking.no_answer".localized : error.localizedDescription
    }
}
