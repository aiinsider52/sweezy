import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// The file behind "export" and "import": the profile together with the guides, places and templates on this phone.
struct SweezyBackup: Codable {
    let version: String
    let createdAt: Date
    let locale: String
    let userProfile: UserProfile?
    let guides: [Guide]
    let templates: [DocumentTemplate]
    let places: [Place]
    let benefitRules: [BenefitRule]
    let news: [NewsItem]
    var integrity: String? = nil

    private static let maximumSize = 10_000_000
    private static let maximumCount = 10_000

    static var filename: String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd_HH-mm"
        return "SweezyBackup_\(format.string(from: Date())).json"
    }

    @MainActor
    init(of container: AppContainer) {
        let content = container.contentService
        version = "3"
        createdAt = Date()
        locale = container.currentLocale.identifier
        userProfile = container.userProfile
        guides = content.guides
        templates = content.templates
        places = content.places
        benefitRules = content.benefitRules
        news = content.news
    }

    func encoded() throws -> Data {
        var signed = self
        signed.integrity = Self.digest(of: try JSONEncoder().encode(self))
        return try JSONEncoder().encode(signed)
    }

    static func read(from url: URL) throws -> SweezyBackup {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0, size <= maximumSize else {
            throw CocoaError(.fileReadTooLarge)
        }
        return try SweezyBackup(checking: Data(contentsOf: url, options: [.mappedIfSafe]))
    }

    init(checking data: Data) throws {
        let backup = try JSONDecoder().decode(SweezyBackup.self, from: data)
        let counts = [backup.guides.count, backup.templates.count, backup.places.count,
                      backup.benefitRules.count, backup.news.count]
        // Files of the versions before were signed in a way that did not survive being read again, so nothing can be told from it.
        guard ["1", "2", "3"].contains(backup.version),
              Locale.availableIdentifiers.contains(backup.locale),
              counts.allSatisfy({ $0 <= Self.maximumCount }),
              backup.version != "3" || (backup.integrity != nil && backup.integrity == Self.digest(of: data)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self = backup
    }

    @MainActor
    func restore(in container: AppContainer) {
        if let service = container.contentService as? ContentService { restoreContent(in: service) }
        if let userProfile { container.userProfile = userProfile }
        container.updateLocale(Locale(identifier: locale))
    }

    /// Older files also hold checklists. They stay unread: `ContentService` puts its own list together,
    /// and the ticks on this phone belong to the steps of that list.
    @MainActor
    func restoreContent(
        in service: ContentService,
        cache folder: URL = LocalPersonalData.folder(.cachesDirectory).appendingPathComponent("SweezyContent")
    ) {
        service.guides = guides
        service.templates = templates
        service.places = places
        service.benefitRules = benefitRules
        service.news = news
        service.lastUpdated = Date()
        persistContent(in: folder)
    }

    /// Taken from the text of the file. A guide that is read and written again can come out a little different.
    private static func digest(of data: Data) -> String? {
        guard var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        fields["integrity"] = nil
        guard let plain = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return nil }
        return SHA256.hash(data: plain).map { String(format: "%02x", $0) }.joined()
    }

    /// So that the content is still there after a restart.
    private func persistContent(in folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        func write(_ value: some Encodable, _ name: String) {
            try? encoder.encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
        }
        write(guides, "guides.json")
        write(templates, "templates.json")
        write(places, "places.json")
        write(benefitRules, "benefit_rules.json")
        write(news, "news.json")
    }
}

struct SweezyBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
