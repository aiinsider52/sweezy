import Foundation

/// The country and language a catalogue is put together for.
struct ContentScope: Hashable, Sendable {
    let country: String
    let language: String
}

/// The content on this phone: the files in the app and the last answers of the server.
/// An actor, so hundreds of kilobytes of JSON are read, decoded and written away from the main thread.
actor ContentLibrary {
    private let bundle: Bundle
    private let folder: URL
    private let decoder = ContentLibrary.makeDecoder()
    private let encoder: JSONEncoder
    private let isoDate = ISO8601DateFormatter()
    private let isoDateWithFraction: ISO8601DateFormatter
    private let dateWithoutZone = ContentLibrary.makeDateFormatter("yyyy-MM-dd'T'HH:mm:ss")
    /// Files in the app never change while it runs, so each is decoded once.
    private var shippedFiles: [String: Any] = [:]

    init(bundle: Bundle, folder: URL) {
        self.bundle = bundle
        self.folder = folder
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .formatted(ContentLibrary.makeDateFormatter(ContentLibrary.savedDateFormat))
        self.encoder = encoder
        let fraction = ISO8601DateFormatter()
        fraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        isoDateWithFraction = fraction
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: - Guides

    /// Switzerland: the last answer of the server and the guides in the app. Germany and Austria have
    /// theirs on the server only, so it is the last answer.
    func guides(for scope: ContentScope, allowedBy policy: ContentSafetyPolicy) -> [Guide] {
        assemble(savedGuides(for: scope), for: scope).filter(policy.allows)
    }

    /// Website slugs of the guides in the last answer, keyed by guide id.
    func guideSlugs(for scope: ContentScope) -> [UUID: String] {
        let last: [String: String] = saved(slugFile(scope)) ?? [:]
        return last.reduce(into: [:]) { slugs, entry in
            if let id = UUID(uuidString: entry.key) { slugs[id] = entry.value }
        }
    }

    /// Keeps the answer for the next launch and puts the list together again.
    func adopt(
        _ answer: [APIClient.BackendGuide], for scope: ContentScope, allowedBy policy: ContentSafetyPolicy
    ) -> (guides: [Guide], slugs: [UUID: String]) {
        let server = answer.map { guide(from: $0) }
        var slugs: [UUID: String] = [:]
        for (item, guide) in zip(answer, server) where !item.slug.isEmpty { slugs[guide.id] = item.slug.lowercased() }
        save(server, as: guideFile(scope))
        save(Dictionary(uniqueKeysWithValues: slugs.map { ($0.uuidString, $1) }), as: slugFile(scope))
        return (assemble(server, for: scope).filter(policy.allows), slugs)
    }

    private func savedGuides(for scope: ContentScope) -> [Guide] {
        if scope.country == "CH", scope.language != "uk" { return saved(guideFile(scope)) ?? [] }
        // Up to 2.5 one file held the guides of a country, in whichever language was read last.
        let list: [Guide] = saved(guideFile(scope)) ?? saved("guides-\(scope.country).json") ?? []
        return list.filter { ($0.language ?? "uk") == scope.language }
    }

    private func assemble(_ server: [Guide], for scope: ContentScope) -> [Guide] {
        guard scope.country == "CH" else { return server.isEmpty ? countryFile("guides", scope) : server }
        guard scope.language == "uk" else {
            // The server has only a few English and German guides, without links and priority, so every guide in the app stays.
            return GuideCatalog.assemble(server: server, shipped: shippedGuides(GuideCatalog.files(for: scope.language)))
        }
        guard !server.isEmpty else { return shippedGuides(GuideCatalog.files(for: scope.language)) }
        let ids = Set(server.map(\.id))
        let own = shippedGuides(GuideCatalog.filesNextToServer)
        return server + own.filter { !ids.contains($0.id) }
    }

    /// Each id once: files share ids across languages, so the first file in the list wins.
    private func shippedGuides(_ files: [String]) -> [Guide] {
        var seen = Set<UUID>()
        return files.flatMap { shipped($0) as [Guide] }.filter { seen.insert($0.id).inserted }
    }

    private func guide(from item: APIClient.BackendGuide) -> Guide {
        Guide(
            id: Guide.stableUUID(from: item.id),
            title: item.title,
            subtitle: item.description,
            bodyMarkdown: item.content ?? "",
            category: GuideCategory(rawValue: item.category ?? "documents") ?? .documents,
            cantonCodes: item.subdivision_codes ?? [],
            language: item.language ?? "uk",
            verifiedAt: date(item.verified_at),
            source: item.source_url,
            sourceTitle: item.source_title,
            heroImage: item.image_url
        )
    }

    // MARK: - Checklists

    /// The server's list wins; until it answers, its last copy for this language is shown, or the lists in the app when there is none.
    func checklists(for scope: ContentScope) -> [Checklist] {
        assemble(saved(checklistFile(scope)), for: scope)
    }

    func adopt(_ answer: [APIClient.BackendChecklist], for scope: ContentScope) -> [Checklist] {
        let server = answer.map { item in
            Checklist(
                id: Checklist.stableUUID(from: item.id),
                title: item.title,
                description: item.description ?? "",
                category: .integration,
                estimatedDuration: "—",
                steps: item.items.enumerated().map { ChecklistStep(title: $1, description: $1, order: $0) },
                cantonCodes: item.subdivision_codes ?? [],
                language: item.language ?? "uk",
                verifiedAt: date(item.verified_at),
                source: item.source_url,
                sourceTitle: item.source_title
            )
        }
        save(server, as: checklistFile(scope))
        return assemble(server, for: scope)
    }

    private func assemble(_ server: [Checklist]?, for scope: ContentScope) -> [Checklist] {
        let own = shippedChecklists(for: scope)
        return ChecklistCatalog.assemble(server: server, localized: own.list, extras: own.extras, shipped: own.all)
    }

    /// The lists in the app are about Switzerland.
    private func shippedChecklists(for scope: ContentScope) -> (list: [Checklist], extras: [Checklist], all: [Checklist]) {
        guard scope.country == "CH" else { return ([], [], []) }
        let localized: [Checklist] = shipped("checklists_\(scope.language)")
        let base: [Checklist] = shipped("checklists")
        // The server is seeded with the Ukrainian file. Those of the other languages are only in the app.
        var extras: [Checklist] = shipped("checklists_extra")
        if scope.language != "uk" { extras += localized + base }
        return (localized.isEmpty ? base : localized, extras, localized + base + extras)
    }

    /// Older versions gave the steps from the server new ids on every load, so ticks made on them were lost at the next one.
    /// The copy they saved still has the last ids. `completed` holds the same steps under their lasting ids.
    func oldChecklists(for scope: ContentScope) -> (saved: [Checklist], completed: [Checklist])? {
        guard let old: [Checklist] = saved("checklists-\(scope.country).json") else { return nil }
        return (old, ChecklistCatalog.complete(old, from: shippedChecklists(for: scope).all))
    }

    /// Keeps the old copy for this language until the server answers, and removes the old file.
    func retire(_ old: [Checklist], for scope: ContentScope) {
        let sameLanguage = old.filter { ($0.language ?? "uk") == scope.language }
        if !sameLanguage.isEmpty { save(sameLanguage, as: checklistFile(scope)) }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("checklists-\(scope.country).json"))
    }

    // MARK: - Letters, benefit rules and news

    func templates(for scope: ContentScope) -> [DocumentTemplate] {
        assemble(saved(templateFile(scope)) ?? [], for: scope)
    }

    func adopt(_ answer: [APIClient.BackendTemplate], for scope: ContentScope) -> [DocumentTemplate] {
        let server = answer.map { item in
            DocumentTemplate(
                id: Guide.stableUUID(from: item.id),
                title: item.name,
                description: "",
                category: .government,
                templateType: .letter,
                content: item.content,
                placeholders: [],
                tags: ["country:\(item.country_code ?? scope.country)"],
                cantonCodes: item.subdivision_codes ?? [],
                language: item.language ?? "de"
            )
        }
        save(server, as: templateFile(scope))
        return assemble(server, for: scope)
    }

    /// The letters in the app have fields to fill in and country tags; those of the server are plain text.
    /// So the server only adds letters the app does not have.
    private func assemble(_ server: [DocumentTemplate], for scope: ContentScope) -> [DocumentTemplate] {
        let isSwiss = scope.country == "CH"
        var list: [DocumentTemplate] = isSwiss ? shipped("templates") : []
        let titles = Set(list.map { $0.title.lowercased() })
        list += server.filter { !titles.contains($0.title.lowercased()) }
        var ids = Set(list.map(\.id))
        for file in (isSwiss ? ["templates_extra", "templates_new", "templates_bilingual"] : []) + ["templates_dach"] {
            let own: [DocumentTemplate] = shipped(file)
            list += own.filter { ids.insert($0.id).inserted }
        }
        return list
    }

    func benefitRules(for scope: ContentScope) -> [BenefitRule] {
        guard scope.country == "CH" else { return countryFile("benefit_rules", scope) }
        var rules: [BenefitRule] = shipped("benefit_rules_\(scope.language)")
        if rules.isEmpty { rules = shipped("benefit_rules") }
        let new: [BenefitRule] = shipped("benefit_rules_new")
        return rules + new
    }

    func news(for scope: ContentScope) -> [NewsItem] {
        // Up to 2.5 one file held the news of a country, in whichever language was read last.
        let old: [NewsItem] = saved("news-\(scope.country).json") ?? []
        var last: [NewsItem] = saved(newsFile(scope)) ?? old.filter { $0.language == scope.language }
        if last.isEmpty { last = scope.country == "CH" ? shipped("news") : countryFile("news", scope) }
        return withExtra(last, for: scope)
    }

    func adopt(_ answer: [APIClient.BackendNewsItem], for scope: ContentScope) -> [NewsItem] {
        let server = answer.map { item in
            NewsItem(
                id: Guide.stableUUID(from: item.id),
                title: item.title,
                summary: item.summary,
                url: item.url,
                content: item.content,
                source: item.source,
                language: item.language,
                publishedAt: date(item.published_at) ?? dateWithoutZone.date(from: item.published_at) ?? Date(),
                imageURL: item.image_url
            )
        }
        save(server, as: newsFile(scope))
        return withExtra(server, for: scope)
    }

    private func withExtra(_ news: [NewsItem], for scope: ContentScope) -> [NewsItem] {
        guard scope.country == "CH" else { return news }
        let extra: [NewsItem] = shipped("news_extra")
        return news + extra
    }

    // MARK: - Places

    enum PlacePages: String {
        case community = "places_community"
        case business = "places_business"
    }

    /// The places in the app, and the last pages and tips of the server.
    /// Not isolated, so the map does not wait until the guides are decoded.
    nonisolated func places(in country: String, allowedBy policy: ContentSafetyPolicy) async -> [Place] {
        let decoder = Self.makeDecoder()
        var list = BundledPlaces.load(country: country, bundle: bundle)
        var ids = Set(list.map(\.id))
        for pages in [PlacePages.community, .business] {
            let saved = Self.read([Place].self, from: folder.appendingPathComponent("\(pages.rawValue)-\(country).json"), with: decoder) ?? []
            list += saved.filter { ids.insert($0.id).inserted }
        }
        return list.filter(policy.allows)
    }

    func save(_ places: [Place], as pages: PlacePages, in country: String) {
        save(places, as: "\(pages.rawValue)-\(country).json")
    }

    // MARK: - Files

    func removeSavedAnswers() {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func guideFile(_ scope: ContentScope) -> String {
        scope.country == "CH" && scope.language == "uk" ? "guides-CH.json" : "guides_\(scope.language)-\(scope.country).json"
    }
    private func slugFile(_ scope: ContentScope) -> String { "guide_slugs_\(scope.language)-\(scope.country).json" }
    private func checklistFile(_ scope: ContentScope) -> String { "checklists_\(scope.language)-\(scope.country).json" }
    private func templateFile(_ scope: ContentScope) -> String { "templates_server-\(scope.country).json" }
    private func newsFile(_ scope: ContentScope) -> String { "news_\(scope.language)-\(scope.country).json" }

    /// A copy an older version saved in another form counts as no copy.
    private func saved<T: Decodable>(_ filename: String) -> T? {
        Self.read(T.self, from: folder.appendingPathComponent(filename), with: decoder)
    }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL, with decoder: JSONDecoder) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    private func save(_ value: some Encodable, as filename: String) {
        do {
            try encoder.encode(value).write(to: folder.appendingPathComponent(filename), options: .atomic)
        } catch {
            AppLogger.content("Could not save \(filename): \(error)", isError: true)
        }
    }

    /// Always from the bundle, so an update of the app is never hidden by a copy on the phone.
    private func shipped<T: Decodable>(_ name: String) -> [T] {
        if let known = shippedFiles[name] as? [T] { return known }
        var list: [T] = []
        if let url = url(of: name) {
            do {
                list = try decoder.decode([T].self, from: Data(contentsOf: url))
            } catch {
                AppLogger.content("Content file \(name).json: \(error)", isError: true)
            }
        } else {
            AppLogger.content("Content file \(name).json is missing", isError: true)
        }
        shippedFiles[name] = list
        return list
    }

    /// For Germany and Austria the app may have a file of its own, and it is no error when there is none.
    private func countryFile<T: Decodable>(_ name: String, _ scope: ContentScope) -> [T] {
        let file = "\(name)-\(scope.country)"
        return url(of: file) == nil ? [] : shipped(file)
    }

    private func url(of name: String) -> URL? {
        let folders: [String?] = [nil, "AppContent/seeds", "Resources/AppContent/seeds", "seeds"]
        return folders.lazy.compactMap { self.bundle.url(forResource: name, withExtension: "json", subdirectory: $0) }.first
    }

    // MARK: - Dates

    private static let savedDateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"

    private static func makeDateFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = format
        return formatter
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .formatted(makeDateFormatter(savedDateFormat))
        return decoder
    }

    private func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        return isoDateWithFraction.date(from: raw) ?? isoDate.date(from: raw)
    }
}
