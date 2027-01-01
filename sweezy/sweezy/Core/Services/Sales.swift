import Foundation

/// Whether the app sells anything: Sweezy Plus, plans for businesses and promotion.
///
/// Off while Apple has not finished the agreement for paid apps. Then no price, no "Plus" button and no locked
/// feature is shown, what costs nothing to give is open to everyone, and the limits on AI stay, because every
/// request is paid for. Turning `isReleased` on brings all of it back.
enum Sales {
    private static let isReleased = false

    static let isOpen: Bool = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--sales-open") { return true }
        #endif
        return isReleased
    }()
}

extension SubscriptionManager {
    /// Extras that run on the phone alone: part of Plus, and open to everyone while nothing is for sale.
    var hasFreeExtras: Bool { isPremium || !Sales.isOpen }
}
