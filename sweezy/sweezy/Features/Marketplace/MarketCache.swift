import Foundation

/// The last full list of every part of the market, one file per country, for a phone without a connection.
/// What is in it is public, so it does not belong to an account.
enum MarketCache {
    struct Copy<Item: Codable>: Codable {
        let savedAt: Date
        let items: [Item]
    }

    /// Dates the way the models read them from the server.
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MarketLists", isDirectory: true)

    static func write<Item: Codable>(_ items: [Item], name: String, savedAt: Date = Date(), in folder: URL = MarketCache.folder) {
        guard let data = try? encoder.encode(Copy(savedAt: savedAt, items: items)) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var file = folder.appendingPathComponent(name + ".json")
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        // It can be loaded again, so it has no place in the backup of the phone.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    static func read<Item: Codable>(_ type: Item.Type, name: String, in folder: URL = MarketCache.folder) -> Copy<Item>? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name + ".json")) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Copy<Item>.self, from: data)
    }

    /// Up to 2.5 the lists lay in the settings, without a word about the country or the filter they were loaded with.
    static func removeOldCopies(from defaults: UserDefaults = .standard) {
        for key in ["marketplace_cache", "marketplace_items_cache", "events_cache"] {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: key + "_ts")
        }
    }
}
