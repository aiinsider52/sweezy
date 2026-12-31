import Foundation

/// What the market tab has already loaded, kept while the app runs. The tab is built anew on every visit; with this
/// it opens with its lists in place instead of a loading screen, and brings them up to date in the background.
@MainActor
enum MarketTabData {
    @MainActor
    struct Models {
        let services = MarketplaceViewModel()
        let items = MarketplaceViewModel(listingType: .item)
        let events = EventsViewModel()
        let businesses = BusinessDirectoryModel()
    }

    /// Lists older than this are refreshed when the tab opens.
    static let freshFor: TimeInterval = 60

    private static var stored: (country: String, models: Models)?

    /// Another country starts with empty lists.
    static var current: Models {
        let country = APIClient.countryCode
        if let stored, stored.country == country { return stored.models }
        MarketCache.removeOldCopies()
        let models = Models()
        stored = (country, models)
        return models
    }

    static func isOld(_ loadedAt: Date?) -> Bool {
        guard let loadedAt else { return true }
        return Date().timeIntervalSince(loadedAt) > freshFor
    }
}
