//
//  ContentService.swift
//  sweezy
//
//  Created by Vladyslav Katash on 14.10.2025.
//

import Foundation
import Combine

/// Protocol for content management
@MainActor
protocol ContentServiceProtocol: ObservableObject {
    var guides: [Guide] { get }
    var checklists: [Checklist] { get }
    var places: [Place] { get }
    var placesPublisher: AnyPublisher<[Place], Never> { get }
    var templates: [DocumentTemplate] { get }
    var benefitRules: [BenefitRule] { get }
    var news: [NewsItem] { get }
    var isLoading: Bool { get }
    var lastUpdated: Date? { get }
    
    func loadContent() async
    func refreshContent() async
    func searchGuides(query: String, category: GuideCategory?, canton: Canton?) -> [Guide]
    func searchPlaces(query: String, type: PlaceType?, canton: Canton?) -> [Place]
    func latestNews(limit: Int, language: String?) -> [NewsItem]
    func getGuide(by id: UUID) -> Guide?
    /// Website slug of a guide loaded from the API (sweezy.world/uk/guide/<slug>), if known.
    func guideSlug(for id: UUID) -> String?
    /// Guide for a shared link: matches the guide UUID or its website slug.
    func guide(matchingLink raw: String) -> Guide?
    func getChecklist(by id: UUID) -> Checklist?
    func getPlace(by id: UUID) -> Place?
    func getTemplate(by id: UUID) -> DocumentTemplate?
    
    // Multi-language content access
    func getGuidesForLocale(_ locale: String) -> [Guide]
    func getChecklistsForLocale(_ locale: String) -> [Checklist]
    func getTemplatesForLocale(_ locale: String) -> [DocumentTemplate]
    func getBenefitRulesForLocale(_ locale: String) -> [BenefitRule]
    func loadLocalizedContent(for language: String) async
    func configureCountry(_ countryCode: String)
    /// Places of another country than the profile's, for looking around on the map: the ones shipped
    /// with the app at once, then the pages and tips from the server.
    func places(inCountry code: String) -> AsyncStream<[Place]>
}

/// Content service implementation with local JSON and remote updates
@MainActor
class ContentService: ContentServiceProtocol {
    @Published var guides: [Guide] = [] {
        didSet {
            GuideCovers.index(guides)
            guidesByLanguage.removeAll()
        }
    }
    @Published var checklists: [Checklist] = [] {
        didSet { checklistsByLanguage.removeAll() }
    }
    /// Sorted once per language: screens ask for these lists several times each time they are drawn.
    private var guidesByLanguage: [String: [Guide]] = [:]
    private var checklistsByLanguage: [String: [Checklist]] = [:]
    @Published var places: [Place] = []
    var placesPublisher: AnyPublisher<[Place], Never> { $places.eraseToAnyPublisher() }
    @Published var templates: [DocumentTemplate] = []
    @Published var benefitRules: [BenefitRule] = []
    @Published var news: [NewsItem] = []
    @Published var isLoading: Bool = false
    @Published var lastUpdated: Date?
    
    private let fileManager = FileManager.default
    private let bundle: Bundle
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    // Preferred language for localized content; defaults to Ukrainian until user explicitly changes язык
    private var preferredLanguage: String = AppLanguage.current.rawValue
    private var countryCode: String = APIClient.countryCode
    // Флаг: guides были успешно загружены з бекенду (Render). Если true — не перезаписываем их локальними JSON.
    private var didLoadRemoteGuides: Bool = false
    /// Website slugs of API guides, keyed by guide id. Used for share links and universal links.
    private(set) var guideSlugs: [UUID: String] = [:]
    private let errorHandler: any ErrorHandlingServiceProtocol
    private let remoteConfigService: RemoteConfigService
    private var safetyPolicy = ContentSafetyPolicy()

    private func cacheName(_ filename: String) -> String {
        let stem = filename.replacingOccurrences(of: ".json", with: "")
        return "\(stem)-\(countryCode).json"
    }

    func configureCountry(_ countryCode: String) {
        let normalized = countryCode.uppercased()
        guard normalized != self.countryCode else { return }
        self.countryCode = normalized
        didLoadRemoteGuides = false
        guides = []
        checklists = []
        places = []
        templates = []
        benefitRules = []
        news = []
    }
    
    private var cacheDirectory: URL {
        let urls = fileManager.urls(for: .cachesDirectory, in: .userDomainMask)
        return urls[0].appendingPathComponent("SweezyContent")
    }
    
    init(
        bundle: Bundle = .main,
        errorHandler: (any ErrorHandlingServiceProtocol)? = nil,
        remoteConfigService: RemoteConfigService? = nil,
        autoLoad: Bool = true
    ) {
        self.bundle = bundle
        self.errorHandler = errorHandler ?? ErrorHandlingService()
        self.remoteConfigService = remoteConfigService ?? RemoteConfigService()
        setupDecoder()
        createCacheDirectoryIfNeeded()
        if autoLoad {
            Task { [weak self] in
                await self?.loadContent()
            }
        }
    }
    
    private func setupDecoder() {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.current.locale
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'Z'"
        formatter.timeZone = TimeZone(abbreviation: "UTC")
        decoder.dateDecodingStrategy = .formatted(formatter)
        encoder.dateEncodingStrategy = .formatted(formatter)
    }
    
    private func createCacheDirectoryIfNeeded() {
        try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }
    
    func loadContent() async {
        isLoading = true
        // The places in the app do not have to wait for the server, which can take a minute to wake up.
        await loadBundledPlaces()
        if let config = await remoteConfigService.getRemoteConfig() {
            safetyPolicy = ContentSafetyPolicy(
                hiddenSlugs: config.hiddenContentSlugs ?? [],
                hiddenCategories: config.hiddenContentCategories ?? []
            )
        }
        // Load content in parallel for better startup time
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadGuides() }
            group.addTask { await self.loadChecklists() }
            group.addTask { await self.mergeCommunityPlaces() }
            group.addTask { await self.mergeBusinessPlaces() }
            group.addTask { await self.loadTemplates() }
            group.addTask { await self.loadBenefitRules() }
            group.addTask { await self.loadNews() }
            await group.waitForAll()
        }
        enforceSafetyPolicy()
        lastUpdated = Date()
        isLoading = false
    }
    
    func refreshContent() async {
        // Reload                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                  base content, then re‑apply localization for the preferred language
        await loadContent()
        await loadLocalizedContent(for: preferredLanguage)
    }
    
    // MARK: - Search Methods
    
    func searchGuides(query: String, category: GuideCategory? = nil, canton: Canton? = nil) -> [Guide] {
        var results = guides
        if let category = category {
            results = results.filter { $0.category == category }
        }
        if let canton = canton {
            results = results.filter { $0.appliesTo(canton: canton) }
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            return results.sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                return lhs.lastUpdated > rhs.lastUpdated
            }
        }
        return results
            .map { guide -> (Guide, Double) in
                let relevance = guide.searchRelevance(for: q)
                let priorityWeight = Double(guide.priority) * 2.0
                let days = max(1.0, Date().timeIntervalSince(guide.lastUpdated) / 86400.0)
                let freshnessWeight = max(0.0, 5.0 - log(days))
                return (guide, relevance * 10.0 + priorityWeight + freshnessWeight)
            }
            .sorted { $0.1 > $1.1 }
            .map { $0.0 }
    }
    
    func searchPlaces(query: String, type: PlaceType? = nil, canton: Canton? = nil) -> [Place] {
        var filteredPlaces = places
        
        // Filter by type
        if let type = type {
            filteredPlaces = filteredPlaces.filter { $0.type == type }
        }
        
        // Filter by canton
        if let canton = canton {
            filteredPlaces = filteredPlaces.filter { $0.canton == canton }
        }
        
        // Search by query
        if !query.isEmpty {
            let lowercaseQuery = query.lowercased()
            filteredPlaces = filteredPlaces.filter { place in
                place.name.lowercased().contains(lowercaseQuery) ||
                place.description?.lowercased().contains(lowercaseQuery) == true ||
                place.services.contains { $0.lowercased().contains(lowercaseQuery) }
            }
        }
        
        return filteredPlaces
    }
    
    // MARK: - Getter Methods
    
    func getGuide(by id: UUID) -> Guide? {
        guides.first { $0.id == id }
    }

    func guideSlug(for id: UUID) -> String? {
        guideSlugs[id]
    }

    func guide(matchingLink raw: String) -> Guide? {
        let key = raw.lowercased()
        if let match = guides.first(where: { $0.id.uuidString.lowercased() == key }) { return match }
        if let id = guideSlugs.first(where: { $0.value == key })?.key {
            return guides.first { $0.id == id }
        }
        return guides.first { $0.contentSlug == key }
    }
    
    func getChecklist(by id: UUID) -> Checklist? {
        checklists.first { $0.id == id }
    }
    
    func getPlace(by id: UUID) -> Place? {
        places.first { $0.id == id }
    }
    
    func getTemplate(by id: UUID) -> DocumentTemplate? {
        templates.first { $0.id == id }
    }
    
    func latestNews(limit: Int = 5, language: String? = nil) -> [NewsItem] {
        var items = news.sorted { $0.publishedAt > $1.publishedAt }
        if let lang = language {
            items = items.filter { $0.language == lang }
        }
        return Array(items.prefix(limit))
    }
    
    // MARK: - Private Loading Methods
    
    private func loadGuides() async {
        // Show the cached or bundled catalog right away; a cold backend can take a minute to answer.
        if guides.isEmpty, let local = try? loadCountryCacheOrBundle("guides.json", type: [Guide].self) {
            guides = local
            if countryCode == "CH" { await loadAdditionalGuides() }
            guides = guides.filter(safetyPolicy.allows)
        }
        do {
            // 1) Пробуем забрать всі гайды з бекенду (публічний ендпоінт /api/v1/guides).
            //    Якщо є access_token у Keychain — він буде доданий автоматично як Bearer.
            do {
                let remote = try await APIClient.fetchGuides(language: preferredLanguage)
                if !remote.isEmpty {
                    var slugs: [UUID: String] = [:]
                    for g in remote where !g.slug.isEmpty {
                        slugs[Guide.stableUUID(from: g.id)] = g.slug.lowercased()
                    }
                    self.guideSlugs = slugs
                    self.guides = remote.map { g in
                        Guide(
                            id: Guide.stableUUID(from: g.id),
                            title: g.title,
                            subtitle: g.description,
                            summary: nil,
                            bodyMarkdown: g.content ?? "",
                            tags: [],
                            category: GuideCategory(rawValue: g.category ?? "documents") ?? .documents,
                            cantonCodes: g.subdivision_codes ?? [],
                            links: [],
                            priority: 0,
                            isNew: false,
                            estimatedReadingTime: 5,
                            language: g.language ?? "uk",
                            verifiedAt: Self.parseBackendDate(g.verified_at),
                            source: g.source_url,
                            sourceTitle: g.source_title,
                            heroImage: g.image_url,
                            relatedChecklistId: nil,
                            relatedTemplateIds: [],
                            relatedMarketplaceTags: []
                        )
                    }
                    didLoadRemoteGuides = true
                    try? saveToCache(self.guides, filename: cacheName("guides.json"))
                } else {
                    guides = try loadCountryCacheOrBundle("guides.json", type: [Guide].self) ?? []
                }
            } catch {
                guides = try loadCountryCacheOrBundle("guides.json", type: [Guide].self) ?? []
            }
            if countryCode == "CH" { await loadAdditionalGuides() }
        } catch {
            AppLogger.content("Error loading guides: \(error)", isError: true)
            guides = []
        }
    }

    private func enforceSafetyPolicy() {
        let allowedGuides = guides.filter(safetyPolicy.allows)
        if allowedGuides.count != guides.count { guides = allowedGuides }
        // Publishing the same list again would make the map sort and compare every place once more.
        let allowed = places.filter(safetyPolicy.allows)
        if allowed.count != places.count { places = allowed }
    }
    
    private func loadChecklists() async {
        if checklists.isEmpty, let local = try? loadCountryCacheOrBundle("checklists.json", type: [Checklist].self) {
            checklists = local
            if countryCode == "CH" { await loadAdditionalChecklists() }
        }
        do {
            do {
                let remote = try await APIClient.fetchChecklists(language: preferredLanguage)
                if !remote.isEmpty {
                    self.checklists = remote.map { c in
                            let steps: [ChecklistStep] = c.items.enumerated().map { i, s in
                                ChecklistStep(
                                    title: s,
                                    description: s,
                                    estimatedTime: nil,
                                    isOptional: false,
                                    links: [],
                                    requiredDocuments: [],
                                    tips: [],
                                    order: i
                                )
                            }
                            return Checklist(
                                id: Checklist.stableUUID(from: c.id),
                                title: c.title,
                                description: c.description ?? "",
                                category: .integration,
                                estimatedDuration: "—",
                                difficulty: .medium,
                                steps: steps,
                                tags: [],
                                cantonCodes: c.subdivision_codes ?? [],
                                priority: 0,
                                isNew: false,
                                language: c.language ?? "uk",
                                verifiedAt: Self.parseBackendDate(c.verified_at),
                                source: c.source_url,
                                sourceTitle: c.source_title,
                                heroImage: nil
                            )
                    }
                    try? saveToCache(self.checklists, filename: cacheName("checklists.json"))
                } else {
                    checklists = try loadCountryCacheOrBundle("checklists.json", type: [Checklist].self) ?? []
                }
            } catch {
                checklists = try loadCountryCacheOrBundle("checklists.json", type: [Checklist].self) ?? []
            }
            if countryCode == "CH" { await loadAdditionalChecklists() }
        } catch {
            AppLogger.content("Error loading checklists: \(error)", isError: true)
            checklists = []
        }
    }
    
    private func loadBundledPlaces() async {
        let country = countryCode, bundle = bundle
        let bundled = await Task.detached(priority: .userInitiated) { BundledPlaces.load(country: country, bundle: bundle) }.value
        guard country == countryCode else { return }
        // On a refresh, pages from the server stay until their new copy arrives, so no pin blinks.
        let fromServer = places.filter { $0.businessID != nil || $0.isCommunitySuggested }
        places = (bundled + fromServer).filter(safetyPolicy.allows)
    }

    /// Places suggested by users and approved by a moderator. Falls back to the last cached copy offline.
    private func mergeCommunityPlaces() async {
        let filename = cacheName("places_community.json")
        let community: [Place]
        if let remote = try? await APIClient.fetchCommunityPlaces(country: countryCode) {
            community = remote.map(Place.init(community:))
            try? saveToCache(community, filename: filename)
        } else if let cached = try? loadFromCache(filename, type: [Place].self) {
            community = cached
        } else {
            return
        }
        let others = places.filter { !$0.isCommunitySuggested }
        let existingIDs = Set(others.map(\.id))
        let merged = others + community.filter { !existingIDs.contains($0.id) }
        if merged.count != places.count || !community.isEmpty { places = merged }
    }
    
    /// Approved business pages with a location appear on the map next to official places.
    private func mergeBusinessPlaces() async {
        let filename = cacheName("places_business.json")
        let businesses: [Place]
        var query = BusinessProAPI.DirectoryQuery()
        query.withLocation = true
        query.limit = 500
        if let remote = try? await BusinessProAPI.directory(query) {
            businesses = remote.items.compactMap(Place.init(business:))
            try? saveToCache(businesses, filename: filename)
        } else if let cached = try? loadFromCache(filename, type: [Place].self) {
            businesses = cached
        } else {
            return
        }
        let others = places.filter { $0.businessID == nil }
        let existingIDs = Set(others.map(\.id))
        let merged = others + businesses.filter { !existingIDs.contains($0.id) }
        if merged.count != places.count || !businesses.isEmpty { places = merged }
    }

    private func loadTemplates() async {
        // The bundled seed has fillable placeholders and country tags; it is always the base.
        // templates.json is the Swiss seed; DE/AT start from the country-tagged DACH letters.
        var merged = countryCode == "CH"
            ? ((try? loadFromBundle("templates.json", type: [DocumentTemplate].self)) ?? [])
            : []
        if let remote = try? await APIClient.fetchTemplates(), !remote.isEmpty {
            // Backend templates are plain text without fields. Add only letters the bundle
            // does not already have, instead of replacing the fillable versions.
            let bundledTitles = Set(merged.map { $0.title.lowercased() })
            let extra = remote
                .filter { !bundledTitles.contains($0.name.lowercased()) }
                .map { t in
                    DocumentTemplate(
                        id: UUID(uuidString: t.id) ?? UUID(),
                        title: t.name,
                        description: "",
                        category: .government,
                        templateType: .letter,
                        content: t.content,
                        placeholders: [],
                        tags: ["country:\(t.country_code ?? countryCode)"],
                        cantonCodes: t.subdivision_codes ?? [],
                        language: t.language ?? "de"
                    )
                }
            merged.append(contentsOf: extra)
        }
        templates = merged
        if countryCode == "CH" { await loadAdditionalTemplates() }
        loadDachTemplates()
    }
    
    private func loadBenefitRules() async {
        do {
            benefitRules = try loadCountryCacheOrBundle("benefit_rules.json", type: [BenefitRule].self) ?? []
            if countryCode == "CH" { await loadAdditionalBenefitRules() }
        } catch {
            AppLogger.content("Error loading benefit rules: \(error)", isError: true)
            benefitRules = []
        }
    }
    
    private func loadNews() async {
        do {
            do {
                let remote = try await APIClient.fetchNews(limit: 50, language: preferredLanguage)
                if !remote.isEmpty {
                    self.news = remote.map { n in
                            let parsedDate: Date = {
                                let iso = ISO8601DateFormatter()
                                if let d = iso.date(from: n.published_at) { return d }
                                let f = DateFormatter()
                                f.locale = AppLanguage.current.locale
                                f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
                                f.timeZone = TimeZone(abbreviation: "UTC")
                                return f.date(from: n.published_at) ?? Date()
                            }()
                            return NewsItem(
                                id: UUID(uuidString: n.id) ?? UUID(),
                                title: n.title,
                                summary: n.summary,
                                url: n.url,
                                content: n.content,
                                source: n.source,
                                language: n.language,
                                publishedAt: parsedDate,
                                tags: [],
                                imageURL: n.image_url
                            )
                    }
                    try? saveToCache(self.news, filename: cacheName("news.json"))
                } else {
                    news = try loadCountryCacheOrBundle("news.json", type: [NewsItem].self) ?? []
                }
            } catch {
                news = try loadCountryCacheOrBundle("news.json", type: [NewsItem].self) ?? []
            }
            if countryCode == "CH" { await loadAdditionalNews() }
        } catch {
            AppLogger.content("Error loading news: \(error)", isError: true)
            news = []
        }
    }

    // MARK: - Cache Management
    func clearCache() {
        try? fileManager.removeItem(at: cacheDirectory)
        createCacheDirectoryIfNeeded()
    }
    func resetContent() async {
        clearCache()
        await loadContent()
    }

    // MARK: - Additional seed loading (optional *_extra / *_ru / *_en / *_new files)
    private func loadAdditionalGuides(language: String? = nil) async {
        _ = language // reserved for future use
        
        // Load all language-specific guides to have comprehensive multilingual content
        // Order matters: category-specific guides first, then comprehensive, then basic, then extras
        let languageFiles = [
            // Category-specific comprehensive guides (6+ per category, all languages)
            "guides_documents_all.json",
            "guides_housing_all.json",
            "guides_work_finance_all.json",
            "guides_health_insurance_all.json",
            // Education & Integration - all three languages
            "guides_education_integration_all.json",
            "guides_education_integration_en.json",
            "guides_education_integration_de.json",
            // Legal & Emergency
            "guides_legal_emergency_all.json",
            // Transport & Banking
            "guides_transport_banking_all.json",
            // Comprehensive insider guides
            "guides_comprehensive_uk.json",
            "guides_comprehensive_en.json",
            "guides_comprehensive_de.json",
            // Basic guides
            "guides_uk.json",
            "guides_en.json", 
            "guides_de.json",
            // Extended/extra content
            "guides_expanded_uk.json",
            "guides_extra.json",
            // Life in Switzerland section (for settled residents)
            "guides_lifestyle_uk.json",
            "guides_lifestyle_de.json",
            "guides_lifestyle_en.json"
        ]
        
        // Collected first and published once: every change of `guides` redraws the screens that list them.
        var all = guides
        var knownIDs = Set(all.map(\.id))
        for filename in languageFiles {
            guard let found = (try? loadFromCache(filename, type: [Guide].self))
                    ?? (try? loadFromBundle(filename, type: [Guide].self)) else { continue }
            // Avoid duplicates by checking ID
            let newGuides = found.filter { !knownIDs.contains($0.id) }
            all.append(contentsOf: newGuides)
            knownIDs.formUnion(newGuides.map(\.id))
            AppLogger.content("Loaded \(newGuides.count) guides from \(filename)")
        }
        guides = all

        AppLogger.content("Total guides loaded: \(guides.count)")
    }
    private func loadAdditionalChecklists(language: String? = nil) async {
        _ = language // reserved for future language-specific extras
        for filename in ["checklists_extra.json"] {
            if let extra = try? loadFromCache(filename, type: [Checklist].self) {
                checklists.append(contentsOf: extra)
            } else if let bundled = try? loadFromBundle(filename, type: [Checklist].self) {
                checklists.append(contentsOf: bundled)
            }
        }
    }
    func places(inCountry code: String) -> AsyncStream<[Place]> {
        let country = code.uppercased(), bundle = bundle, policy = safetyPolicy
        return AsyncStream { continuation in
            let work = Task { @MainActor in
                let bundled = await Task.detached(priority: .userInitiated) { BundledPlaces.load(country: country, bundle: bundle) }.value
                    .filter(policy.allows)
                continuation.yield(bundled)
                var query = BusinessProAPI.DirectoryQuery()
                query.withLocation = true
                query.limit = 500
                query.country = country
                async let community = try? APIClient.fetchCommunityPlaces(country: country)
                async let businesses = try? BusinessProAPI.directory(query)
                let found = (await community ?? []).map(Place.init(community:))
                    + ((await businesses)?.items.compactMap(Place.init(business:)) ?? [])
                let known = Set(bundled.map(\.id))
                let new = found.filter { !known.contains($0.id) && policy.allows($0) }
                if !new.isEmpty { continuation.yield(bundled + new) }
                continuation.finish()
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    private func loadAdditionalTemplates() async {
        for filename in ["templates_extra.json", "templates_new.json", "templates_bilingual.json"] {
            if let extra = try? loadFromCache(filename, type: [DocumentTemplate].self) {
                // Avoid duplicates by ID
                let existingIDs = Set(templates.map { $0.id })
                let newTemplates = extra.filter { !existingIDs.contains($0.id) }
                templates.append(contentsOf: newTemplates)
            } else if let bundled = try? loadFromBundle(filename, type: [DocumentTemplate].self) {
                let existingIDs = Set(templates.map { $0.id })
                let newTemplates = bundled.filter { !existingIDs.contains($0.id) }
                templates.append(contentsOf: newTemplates)
            }
        }
    }
    /// Country-tagged letters for CH, DE and AT. Always read from the bundle so new releases
    /// are not shadowed by an older cached copy.
    private func loadDachTemplates() {
        guard let bundled = try? loadFromBundle("templates_dach.json", type: [DocumentTemplate].self) else { return }
        let existingIDs = Set(templates.map(\.id))
        templates.append(contentsOf: bundled.filter { !existingIDs.contains($0.id) })
    }

    /// A template tagged `country:XX` is shown only in that country; untagged ones everywhere.
    private func matchesCountry(_ template: DocumentTemplate) -> Bool {
        let countryTags = template.tags.filter { $0.hasPrefix("country:") }
        guard !countryTags.isEmpty else { return true }
        return countryTags.contains("country:\(countryCode)")
    }

    private func loadAdditionalNews() async {
        if let extra = try? loadFromCache("news_extra.json", type: [NewsItem].self) {
            news.append(contentsOf: extra)
        } else if let bundled = try? loadFromBundle("news_extra.json", type: [NewsItem].self) {
            news.append(contentsOf: bundled)
        }
    }
    private func loadAdditionalBenefitRules() async {
        for filename in ["benefit_rules_new.json"] {
            if let extra = try? loadFromCache(filename, type: [BenefitRule].self) {
                benefitRules.append(contentsOf: extra)
            } else if let bundled = try? loadFromBundle(filename, type: [BenefitRule].self) {
                benefitRules.append(contentsOf: bundled)
            }
        }
    }
    
    // MARK: - File System Helpers

    private func loadCacheOrBundle<T: Codable>(_ filename: String, type: T.Type) throws -> T? {
        if let cached = try loadFromCache(filename, type: type) {
            return cached
        }
        if let bundled = try loadFromBundle(filename, type: type) {
            try? saveToCache(bundled, filename: filename)
            return bundled
        }
        return nil
    }

    private func loadCountryCacheOrBundle<T: Codable>(_ filename: String, type: T.Type) throws -> T? {
        if let cached = try loadFromCache(cacheName(filename), type: type) {
            return cached
        }
        if countryCode != "CH" {
            let stem = filename.replacingOccurrences(of: ".json", with: "")
            return try loadFromBundle("\(stem)-\(countryCode).json", type: type)
        }
        return try loadCacheOrBundle(filename, type: type)
    }
    
    private func loadFromCache<T: Codable>(_ filename: String, type: T.Type) throws -> T? {
        let url = cacheDirectory.appendingPathComponent(filename)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        
        let data = try Data(contentsOf: url)
        return try decoder.decode(type, from: data)
    }
    
    private func loadFromBundle<T: Codable>(_ filename: String, type: T.Type) throws -> T? {
        let resourceName = filename.replacingOccurrences(of: ".json", with: "")
        
        // First: try root of bundle (where we just copied files)
        if let url = bundle.url(forResource: resourceName, withExtension: "json") {
            #if DEBUG
            print("✅ Found \(filename) in bundle root")
            #endif
            do {
                let data = try Data(contentsOf: url)
                return try decoder.decode(type, from: data)
            } catch let error as DecodingError {
                errorHandler.handle(.decodingError(error))
                throw error
            } catch {
                errorHandler.handle(.contentLoadFailed(filename))
                throw error
            }
        }
        
        // Try subdirectories as fallback
        let possiblePaths = [
            "AppContent/seeds",
            "Resources/AppContent/seeds",
            "seeds"
        ]
        
        for subdirectory in possiblePaths {
            if let url = bundle.url(forResource: resourceName, withExtension: "json", subdirectory: subdirectory) {
                #if DEBUG
                print("✅ Found \(filename) in bundle at \(subdirectory)")
                #endif
                do {
                    let data = try Data(contentsOf: url)
                    return try decoder.decode(type, from: data)
                } catch let error as DecodingError {
                    errorHandler.handle(.decodingError(error))
                    throw error
                } catch {
                    errorHandler.handle(.contentLoadFailed(filename))
                    throw error
                }
            }
        }
        
        #if DEBUG
        print("⚠️ Could not find \(filename) in bundle (searched root + subdirectories)")
        #endif
        errorHandler.handle(.fileNotFound(filename))
        return nil
    }
    
    private func saveToCache<T: Codable>(_ object: T, filename: String) throws {
        let url = cacheDirectory.appendingPathComponent(filename)
        let data = try encoder.encode(object)
        try data.write(to: url)
    }
    
    // MARK: - Multi-language Content Access
    
    /// Guides in exactly the requested language. There is deliberately no fallback to another
    /// language: a screen in German must never list Ukrainian or English articles.
    func getGuidesForLocale(_ locale: String) -> [Guide] {
        let language = normalizeLocale(locale)
        if let sorted = guidesByLanguage[language] { return sorted }
        let sorted = guides
            .filter { guide in
                // Bundled guides without a language are the original Ukrainian set.
                let lang = guide.language?.lowercased() ?? "uk"
                return lang == language || guide.tags.contains("lang:\(language)")
            }
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                return lhs.lastUpdated > rhs.lastUpdated
            }
        guidesByLanguage[language] = sorted
        return sorted
    }

    /// Checklists in exactly the requested language (no cross-language fallback).
    func getChecklistsForLocale(_ locale: String) -> [Checklist] {
        let language = normalizeLocale(locale)
        if let sorted = checklistsByLanguage[language] { return sorted }
        let sorted = checklists
            .filter { ($0.language ?? "uk") == language }
            .sorted { $0.priority > $1.priority }
        checklistsByLanguage[language] = sorted
        return sorted
    }

    /// Get templates for a specific locale with fallback
    func getTemplatesForLocale(_ locale: String) -> [DocumentTemplate] {
        let normalizedLocale = normalizeLocale(locale)
        
        let countryTemplates = templates.filter(matchesCountry)

        // Templates already have language field, use it
        let exactMatches = countryTemplates.filter { $0.language == normalizedLocale }
        if !exactMatches.isEmpty {
            return exactMatches
        }
        
        // Fallback to Ukrainian or English
        let fallbackMatches = countryTemplates.filter { $0.language == "uk" || $0.language == "en" }
        if !fallbackMatches.isEmpty {
            return fallbackMatches
        }
        
        return countryTemplates
    }
    
    /// Benefit rules in exactly the requested language (no cross-language fallback).
    func getBenefitRulesForLocale(_ locale: String) -> [BenefitRule] {
        let language = normalizeLocale(locale)
        return benefitRules.filter { ($0.language ?? "uk") == language }
    }

    // MARK: - Helpers
    
    /// Normalize locale code (e.g., "en_US" -> "en", "ru-RU" -> "ru")
    private func normalizeLocale(_ locale: String) -> String {
        AppLanguage(identifier: locale).rawValue
    }

    private static func parseBackendDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
    
    /// Sort guides by priority and date
    private func sortedByPriority(_ guides: [Guide]) -> [Guide] {
        return guides.sorted { guide1, guide2 in
            if guide1.priority != guide2.priority {
                return guide1.priority > guide2.priority
            }
            return guide1.lastUpdated > guide2.lastUpdated
        }
    }

    // MARK: - Localized content loader
    func loadLocalizedContent(for language: String) async {
        let lang = normalizeLocale(language)
        preferredLanguage = lang
        if countryCode != "CH" {
            didLoadRemoteGuides = false
            await loadContent()
            return
        }
        
        // Load ALL guides from all language files to have comprehensive multilingual content.
        // This ensures users can access any guide in their preferred language, even when the
        // backend is unavailable and we rely purely on bundled JSON.
        if !didLoadRemoteGuides {
            var allGuides: [Guide] = []
            var seenIDs = Set<UUID>()
            
            // Priority order: requested language first, then Ukrainian, then other languages,
            // then legacy/base files. Category‑specific *_all.json bundles contain guides for
            // multiple languages and are always included.
            let languageFiles = [
                // 1) Language‑specific main files
                "guides_\(lang).json",
                "guides_uk.json",
                "guides_en.json",
                "guides_de.json",
                
                // 2) Category‑specific comprehensive guides (all languages in one file)
                "guides_documents_all.json",
                "guides_housing_all.json",
                "guides_work_finance_all.json",
                "guides_health_insurance_all.json",
                "guides_education_integration_all.json",
                "guides_education_integration_en.json",
                "guides_education_integration_de.json",
                "guides_legal_emergency_all.json",
                "guides_transport_banking_all.json",
                
                // 3) Comprehensive insider guides per language
                "guides_comprehensive_uk.json",
                "guides_comprehensive_en.json",
                "guides_comprehensive_de.json",
                
                // 4) Legacy/base content
                "guides.json",
                "guides_expanded_uk.json",
                "guides_extra.json",
                // Life in Switzerland section
                "guides_lifestyle_uk.json",
                "guides_lifestyle_de.json",
                "guides_lifestyle_en.json"
            ]
            
            for filename in languageFiles {
                if let arr = try? self.loadFromCache(filename, type: [Guide].self) {
                    for guide in arr where !seenIDs.contains(guide.id) {
                        allGuides.append(guide)
                        seenIDs.insert(guide.id)
                    }
                } else if let bundled = try? self.loadFromBundle(filename, type: [Guide].self) {
                    for guide in bundled where !seenIDs.contains(guide.id) {
                        allGuides.append(guide)
                        seenIDs.insert(guide.id)
                    }
                }
            }
            
            self.guides = allGuides
        }
        enforceSafetyPolicy()
        self.preferredLanguage = lang

        // Load locale-specific checklists
        do {
            if let arr = try self.loadFromCache("checklists_\(lang).json", type: [Checklist].self) {
                self.checklists = arr
            } else if let bundled = try self.loadFromBundle("checklists_\(lang).json", type: [Checklist].self) {
                self.checklists = bundled
            } else if let cachedFallback = try self.loadFromCache("checklists.json", type: [Checklist].self) {
                self.checklists = cachedFallback
            } else if let fallback = try self.loadFromBundle("checklists.json", type: [Checklist].self) {
                // Fallback to base (Ukrainian) bundle content if locale-specific is missing
                self.checklists = fallback
            } else {
                // Keep existing content as last resort
                // (prevents empty UI if localized files are absent)
            }
        } catch {
            // Keep existing content on error to avoid blank lists
        }
        await self.loadAdditionalChecklists(language: lang)

        // Benefit rules (optional per language; missing file is not treated as error)
        if let cached = try? self.loadFromCache("benefit_rules_\(lang).json", type: [BenefitRule].self) {
            self.benefitRules = cached
        } else if let bundled = try? self.loadFromBundle("benefit_rules_\(lang).json", type: [BenefitRule].self) {
            self.benefitRules = bundled
        } else {
            // Keep existing benefitRules loaded from base files to avoid empty state and noisy errors
        }
        await self.loadAdditionalBenefitRules()
    }
}
