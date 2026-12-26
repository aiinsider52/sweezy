import Foundation

/// Dates as the server writes them. Building a formatter costs far more than reading a date with it, and a list of
/// events has hundreds of dates, so two are kept. Both are only read from after this, which is safe on any thread.
enum ServerDate {
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return iso
    }()

    nonisolated(unsafe) private static let whole: ISO8601DateFormatter = {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        return iso
    }()

    static func parse(_ raw: String) -> Date? {
        fractional.date(from: raw) ?? whole.date(from: raw)
    }
}
