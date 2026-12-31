import Foundation

/// The first page of the catalogue, one copy per country, for a phone without a connection.
struct BusinessDirectoryCopy: Codable {
    let items: [BusinessSummary]
    let total: Int
    let offers: [BusinessOffer]

    private static func name(_ country: String) -> String { "businesses-\(country)" }

    static func write(_ copy: BusinessDirectoryCopy, country: String, in folder: URL = MarketCache.folder) {
        MarketCache.write([copy], name: name(country), in: folder)
    }

    static func read(country: String, in folder: URL = MarketCache.folder) -> (copy: BusinessDirectoryCopy, savedAt: Date)? {
        guard let stored = MarketCache.read(BusinessDirectoryCopy.self, name: name(country), in: folder), let copy = stored.items.first else { return nil }
        return (copy, stored.savedAt)
    }

    /// The filters of the server, for the part of the catalogue that is on the phone.
    func matching(_ query: BusinessProAPI.DirectoryQuery) -> [BusinessSummary] {
        let words = query.search.split(whereSeparator: \.isWhitespace)
        return items.filter { item in
            (query.kind == nil || item.businessKind == query.kind)
                && (query.category == nil || item.businessCategory == query.category)
                && (!query.ukrainianOnly || item.speaksUkrainian)
                && (!query.verifiedOnly || item.isVerified)
                && words.allSatisfy { word in
                    [item.displayName, item.tagline ?? "", item.city, item.businessCategory.title].contains { $0.localizedCaseInsensitiveContains(word) }
                }
        }
    }

    /// An offer that ended while the phone was offline is no longer true.
    func currentOffers(now: Date = Date()) -> [BusinessOffer] { offers.filter { $0.endsAt.map { $0 > now } ?? true } }
}

/// The business pages a person opened last. Which ones they were belongs to the person, so the file belongs to the account.
actor BusinessPageCopies {
    struct Copy: Codable {
        let savedAt: Date
        let page: PublicBusinessProfile
    }

    static let shared = BusinessPageCopies()
    static let most = 20

    private let url: @Sendable () -> URL

    init(url: @escaping @Sendable () -> URL = { AccountScopedStorage.fileURL(named: "business-pages.json") }) { self.url = url }

    func page(_ id: String) -> Copy? { read(url()).first { $0.page.userID == id } }

    func keep(_ page: PublicBusinessProfile, now: Date = Date()) {
        write([Copy(savedAt: now, page: page)] + read(url()).filter { $0.page.userID != page.userID })
    }

    /// The business is gone, so its copy goes too.
    func remove(_ id: String) {
        let copies = read(url())
        guard copies.contains(where: { $0.page.userID == id }) else { return }
        write(copies.filter { $0.page.userID != id })
    }

    private func read(_ url: URL) -> [Copy] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? ChatAPI.decoder.decode([Copy].self, from: data)) ?? []
    }

    private func write(_ copies: [Copy]) {
        let url = url()
        guard let data = try? MarketCache.encoder.encode(Array(copies.prefix(Self.most))) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}
