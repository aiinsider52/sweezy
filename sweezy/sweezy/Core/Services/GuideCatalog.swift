import Foundation

/// Puts the guide list together from the server's answer and the guides in the app,
/// as `ChecklistCatalog` does for checklists.
enum GuideCatalog {
    /// - Parameters:
    ///   - server: The last answer of the server, empty when there has not been one yet.
    ///   - shipped: Every guide in the app, each id once. Files share ids across languages, so the reader's language comes first.
    static func assemble(server: [Guide], shipped: [Guide]) -> [Guide] {
        let shippedByID = Dictionary(shipped.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let list = server.map { item in
            guard let own = shippedByID[item.id], own.language == item.language else { return item }
            return Guide(item, completedFrom: own)
        }
        let ids = Set(list.map(\.id))
        // Guides imported on the server have ids the app does not know. The app's own may share a title.
        let imported = Set(list.filter { shippedByID[$0.id] == nil }.map { key($0.title) })
        return list + shipped.filter { !ids.contains($0.id) && !imported.contains(key($0.title)) }
    }

    /// Every guide file in the app, the asked language first. Files named `_all` hold several languages.
    static func files(for language: String) -> [String] {
        let main = ["guides_\(language)"] + ["uk", "en", "de"].filter { $0 != language }.map { "guides_\($0)" }
        return main + [
            "guides_documents_all", "guides_housing_all", "guides_work_finance_all", "guides_health_insurance_all",
            "guides_education_integration_all", "guides_education_integration_en", "guides_education_integration_de",
            "guides_legal_emergency_all", "guides_transport_banking_all",
            "guides_comprehensive_uk", "guides_comprehensive_en", "guides_comprehensive_de",
            "guides", "guides_expanded_uk", "guides_extra",
            "guides_lifestyle_uk", "guides_lifestyle_de", "guides_lifestyle_en"
        ]
    }

    /// The files shown next to the server's Ukrainian list. The oldest one, `guides`, is there only until the server has answered once.
    static let filesNextToServer = [
        "guides_documents_all", "guides_housing_all", "guides_work_finance_all", "guides_health_insurance_all",
        "guides_education_integration_all", "guides_education_integration_en", "guides_education_integration_de",
        "guides_legal_emergency_all", "guides_transport_banking_all",
        "guides_comprehensive_uk", "guides_comprehensive_en", "guides_comprehensive_de",
        "guides_uk", "guides_en", "guides_de",
        "guides_expanded_uk", "guides_extra",
        "guides_lifestyle_uk", "guides_lifestyle_de", "guides_lifestyle_en"
    ]

    private static func key(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

private extension Guide {
    /// The server's text with the details it does not send. The dates stay the app's own:
    /// a guide from the server is dated to the moment it was loaded.
    init(_ server: Guide, completedFrom own: Guide) {
        id = server.id
        title = server.title
        subtitle = server.subtitle ?? own.subtitle
        summary = server.summary ?? own.summary
        bodyMarkdown = server.bodyMarkdown.isEmpty ? own.bodyMarkdown : server.bodyMarkdown
        tags = own.tags
        category = server.category
        cantonCodes = server.cantonCodes.isEmpty ? own.cantonCodes : server.cantonCodes
        links = server.links.isEmpty ? own.links : server.links
        priority = own.priority
        isNew = own.isNew
        isPremium = own.isPremium
        estimatedReadingTime = own.estimatedReadingTime
        lastUpdated = own.lastUpdated
        createdAt = own.createdAt
        language = server.language
        verifiedAt = server.verifiedAt ?? own.verifiedAt
        source = server.source ?? own.source
        sourceTitle = server.sourceTitle ?? own.sourceTitle
        heroImage = server.heroImage ?? own.heroImage
        relatedChecklistId = own.relatedChecklistId
        relatedTemplateIds = own.relatedTemplateIds
        relatedMarketplaceTags = own.relatedMarketplaceTags
    }
}

/// What was typed in the search field, as words. "статус с" looks for "статус": a single letter next to a word says
/// nothing, and the S of the permit is often typed as the Cyrillic letter.
struct GuideSearchQuery: Sendable {
    private let phrase: [UInt8]
    private let words: [[UInt8]]
    /// Several words without their endings: "квартира договір" has to find "договору на квартиру".
    private let stems: [[UInt8]]

    init(_ typed: String) {
        let plain = Self.plain(typed).trimmingCharacters(in: .whitespacesAndNewlines)
        phrase = Array(plain.utf8)
        let all = plain.split(whereSeparator: \.isWhitespace)
        let long = all.filter { $0.count > 1 }
        let used = long.isEmpty ? all : long
        words = used.map { Array($0.utf8) }
        stems = used.count > 1 ? used.map { Array($0.dropLast($0.count > 5 ? 2 : 0).utf8) } : []
    }

    var isEmpty: Bool { words.isEmpty }

    /// How well a text answers, the smaller the better: the title before the text, the phrase before single words.
    /// Nil when a word is missing. Both texts have to be `plain`.
    func rank(title: String, text: String) -> Int? {
        if contains(phrase, in: title) { return 0 }
        if words.allSatisfy({ contains($0, in: title) }) { return 1 }
        if contains(phrase, in: text) { return 2 }
        if words.allSatisfy({ contains($0, in: text) }) { return 3 }
        return !stems.isEmpty && stems.allSatisfy { contains($0, in: text) } ? 4 : nil
    }

    /// Bytes, not characters: comparing characters is many times slower.
    private func contains(_ needle: [UInt8], in text: String) -> Bool {
        var text = text
        return text.withUTF8 { memmem($0.baseAddress, $0.count, needle, needle.count) != nil }
    }

    /// "й" can be one character or two. Typed text and guide text have to use the same form.
    static func plain(_ text: String) -> String { text.lowercased().precomposedStringWithCanonicalMapping }
}

/// Lowercased text of a list of guides, made once, so a letter typed in the search field only compares.
struct GuideSearchIndex: Sendable {
    private let entries: [(id: UUID, title: String, text: String)]

    init(_ guides: [Guide]) {
        entries = guides.map { guide in
            let parts = [guide.title, guide.subtitle ?? "", guide.category.rawValue, guide.bodyMarkdown] + guide.tags
            return (guide.id, GuideSearchQuery.plain(guide.title), GuideSearchQuery.plain(parts.joined(separator: "\n")))
        }
    }

    /// The guides with all words of the query and how well each answers, 0 being the best.
    func ranks(matching typed: String) -> [UUID: Int] {
        let query = GuideSearchQuery(typed)
        var found: [UUID: Int] = [:]
        for entry in entries {
            if let rank = query.isEmpty ? 0 : query.rank(title: entry.title, text: entry.text) { found[entry.id] = rank }
        }
        return found
    }

    func ids(matching typed: String) -> Set<UUID> { Set(ranks(matching: typed).keys) }
}
