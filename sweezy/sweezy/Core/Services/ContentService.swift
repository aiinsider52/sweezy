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
    
    /// What is on the phone first, then the server. Whoever asks during a load waits for that load.
    func loadContent() async
    func refreshContent() async
    /// For a screen that finds its list empty: asks again only when the server has not just answered.
    func loadContentIfNeeded() async
    /// Waits until what a link points at can be found, and for the server only when it is not on the phone.
    func prepare(for link: DeepLink) async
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
    
    private let bundle: Bundle
    private let defaults: UserDefaults
    private let remoteConfigService: RemoteConfigService
    private let library: ContentLibrary
    // Preferred language for localized content; defaults to Ukrainian until user explicitly changes язык
    private var preferredLanguage: String = AppLanguage.current.rawValue
    private var countryCode: String = APIClient.countryCode
    private var scope: ContentScope { ContentScope(country: countryCode, language: preferredLanguage) }
    /// Website slugs of API guides, keyed by guide id. Used for share links and universal links.
    private(set) var guideSlugs: [UUID: String] = [:]
    private var safetyPolicy: ContentSafetyPolicy

    private struct Load {
        let number: Int
        let scope: ContentScope
        /// Done when the content of the phone is on screen.
        let local: Task<Void, Never>
        let all: Task<Void, Never>
    }
    private var load: Load?
    private var loadCount = 0
    /// What the lists on screen were put together for, from the files on the phone.
    private var shownScope: ContentScope?
    private var shownPlacesCountry: String?
    /// What the last finished load was for, and whether the server answered during it.
    private var loadedScope: ContentScope?
    private var didServerAnswer = false

    private enum HiddenKey {
        static let slugs = "content.hidden_slugs"
        static let categories = "content.hidden_categories"
    }

    init(
        bundle: Bundle = .main,
        remoteConfigService: RemoteConfigService? = nil,
        cacheDirectory: URL? = nil,
        defaults: UserDefaults = .standard,
        autoLoad: Bool = true
    ) {
        self.bundle = bundle
        self.defaults = defaults
        self.remoteConfigService = remoteConfigService ?? RemoteConfigService()
        library = ContentLibrary(
            bundle: bundle,
            folder: cacheDirectory
                ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("SweezyContent")
        )
        safetyPolicy = ContentSafetyPolicy(
            hiddenSlugs: defaults.stringArray(forKey: HiddenKey.slugs) ?? [],
            hiddenCategories: defaults.stringArray(forKey: HiddenKey.categories) ?? []
        )
        if autoLoad {
            Task { [weak self] in
                await self?.loadContent()
            }
        }
    }

    func configureCountry(_ countryCode: String) {
        let normalized = countryCode.uppercased()
        guard normalized != self.countryCode else { return }
        self.countryCode = normalized
        // The lists are emptied here, so a running load for the country of a moment ago has nothing to show any more.
        load = nil
        guides = []
        guideSlugs = [:]
        checklists = []
        places = []
        templates = []
        benefitRules = []
        news = []
        shownScope = nil
        shownPlacesCountry = nil
        loadedScope = nil
    }

    // MARK: - Loading

    func loadContent() async {
        await currentLoad().all.value
    }

    func refreshContent() async {
        await loadContent()
    }

    func loadContentIfNeeded() async {
        // Some countries have no checklists in some languages. An empty list alone is no reason to ask for
        // the whole catalogue each time a screen opens.
        if hasFreshAnswer { return }
        await loadContent()
    }

    private var hasFreshAnswer: Bool {
        guard load == nil, loadedScope == scope, didServerAnswer, let lastUpdated else { return false }
        return Date().timeIntervalSince(lastUpdated) < 300
    }

    func loadLocalizedContent(for language: String) async {
        preferredLanguage = normalizeLocale(language)
        guard loadedScope != scope else { return }
        await loadContent()
    }

    func prepare(for link: DeepLink) async {
        guard !canOpen(link) else { return }
        // After a start without a connection, or days later, the server may well know what the link points at.
        if hasFreshAnswer { return }
        let running = currentLoad()
        await running.local.value
        guard !canOpen(link) else { return }
        await running.all.value
    }

    private func canOpen(_ link: DeepLink) -> Bool {
        switch link {
        case .guide(let id): return guide(matchingLink: id) != nil
        case .checklist(let id): return checklists.contains { $0.id.uuidString.caseInsensitiveCompare(id) == .orderedSame }
        case .template(let id): return templates.contains { $0.id.uuidString.caseInsensitiveCompare(id) == .orderedSame }
        case .news: return !news.isEmpty
        default: return true
        }
    }

    /// The running load for the country and language of now, or a new one.
    private func currentLoad() -> Load {
        let scope = scope
        if let load, load.scope == scope { return load }
        loadCount += 1
        let number = loadCount
        // From here on the lists may be half replaced. Going back to the former language has to read them again.
        if shownScope != scope { shownScope = nil }
        if loadedScope != scope { loadedScope = nil }
        // A refresh behind a full list is not worth a skeleton.
        isLoading = shownScope != scope || guides.isEmpty
        let local = Task { await showLocalContent(for: scope) }
        let all = Task {
            await local.value
            var didAnswer = false
            if scope == self.scope { didAnswer = await loadServerContent(for: scope) }
            // Country or language changed on the way: a newer load has taken over.
            guard load?.number == number else { return }
            load = nil
            loadedScope = scope
            didServerAnswer = didAnswer
            lastUpdated = Date()
            isLoading = false
        }
        let new = Load(number: number, scope: scope, local: local, all: all)
        load = new
        return new
    }

    // MARK: What is on the phone

    private func showLocalContent(for scope: ContentScope) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.showLocalPlaces(in: scope.country) }
            group.addTask { await self.showLocalLists(for: scope) }
        }
        guard scope == self.scope else { return }
        shownScope = scope
        if !guides.isEmpty { isLoading = false }
    }

    private func showLocalPlaces(in country: String) async {
        guard shownPlacesCountry != country || places.isEmpty else { return }
        let local = await library.places(in: country, allowedBy: safetyPolicy)
        guard country == countryCode else { return }
        shownPlacesCountry = country
        places = local
    }

    /// The short lists first: the guides are most of the reading.
    private func showLocalLists(for scope: ContentScope) async {
        let isNew = shownScope != scope
        if isNew || checklists.isEmpty {
            if let old = await library.oldChecklists(for: scope) {
                JourneyPlanProgress.moveTicks(from: old.saved, to: old.completed, defaults: defaults)
                await library.retire(old.saved, for: scope)
            }
            let list = await library.checklists(for: scope)
            guard scope == self.scope else { return }
            checklists = list
        }
        if isNew || templates.isEmpty {
            let letters = await library.templates(for: scope), rules = await library.benefitRules(for: scope)
            guard scope == self.scope else { return }
            templates = letters
            benefitRules = rules
        }
        if isNew || guides.isEmpty {
            let policy = safetyPolicy
            let slugs = await library.guideSlugs(for: scope)
            let list = await library.guides(for: scope, allowedBy: policy)
            guard scope == self.scope else { return }
            guideSlugs = slugs
            show(list, checkedWith: policy)
        }
        if isNew || news.isEmpty {
            let list = await library.news(for: scope)
            guard scope == self.scope else { return }
            news = list
        }
    }

    private func show(_ list: [Guide], checkedWith policy: ContentSafetyPolicy) {
        // The server can send new rules while the list is being put together.
        let list = policy == safetyPolicy ? list : list.filter(safetyPolicy.allows)
        if list != guides { guides = list }
    }

    // MARK: What the server sends

    /// An empty answer also stands for a server error. Either way the lists on screen stay.
    /// - Returns: Whether the server could be reached.
    private func loadServerContent(for scope: ContentScope) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { await self.updateSafetyPolicy() }
            group.addTask { await self.updateGuides(for: scope) }
            group.addTask { await self.updateChecklists(for: scope) }
            group.addTask { await self.updateTemplates(for: scope) }
            group.addTask { await self.updateNews(for: scope) }
            group.addTask { await self.updateCommunityPlaces(in: scope.country) }
            group.addTask { await self.updateBusinessPlaces(in: scope.country) }
            return await group.reduce(false) { $0 || $1 }
        }
    }

    /// The list of hidden content. Kept on the phone, so nothing hidden shows up while the next start waits for the server.
    private func updateSafetyPolicy() async -> Bool {
        guard let config = try? await remoteConfigService.fetchRemoteConfig() else { return false }
        let slugs = config.hiddenContentSlugs ?? [], categories = config.hiddenContentCategories ?? []
        let policy = ContentSafetyPolicy(hiddenSlugs: slugs, hiddenCategories: categories)
        guard policy != safetyPolicy else { return true }
        safetyPolicy = policy
        defaults.set(slugs, forKey: HiddenKey.slugs)
        defaults.set(categories, forKey: HiddenKey.categories)
        let allowedGuides = guides.filter(policy.allows)
        if allowedGuides.count != guides.count { guides = allowedGuides }
        // Publishing the same list again would make the map sort and compare every place once more.
        let allowedPlaces = places.filter(policy.allows)
        if allowedPlaces.count != places.count { places = allowedPlaces }
        return true
    }

    private func updateGuides(for scope: ContentScope) async -> Bool {
        guard let answer = try? await APIClient.fetchGuides(language: scope.language), !answer.isEmpty else { return false }
        // A late answer must not replace the list of the language or country chosen in the meantime.
        guard scope == self.scope else { return true }
        let policy = safetyPolicy
        let result = await library.adopt(answer, for: scope, allowedBy: policy)
        guard scope == self.scope else { return true }
        guideSlugs = result.slugs
        show(result.guides, checkedWith: policy)
        return true
    }

    private func updateChecklists(for scope: ContentScope) async -> Bool {
        guard let answer = try? await APIClient.fetchChecklists(language: scope.language), !answer.isEmpty else { return false }
        guard scope == self.scope else { return true }
        let list = await library.adopt(answer, for: scope)
        if scope == self.scope { checklists = list }
        return true
    }

    private func updateTemplates(for scope: ContentScope) async -> Bool {
        guard let answer = try? await APIClient.fetchTemplates(), !answer.isEmpty else { return false }
        guard scope == self.scope else { return true }
        let list = await library.adopt(answer, for: scope)
        if scope == self.scope { templates = list }
        return true
    }

    private func updateNews(for scope: ContentScope) async -> Bool {
        guard let answer = try? await APIClient.fetchNews(limit: 50, language: scope.language), !answer.isEmpty else { return false }
        guard scope == self.scope else { return true }
        let list = await library.adopt(answer, for: scope)
        if scope == self.scope { news = list }
        return true
    }

    /// Places suggested by users and approved by a moderator.
    private func updateCommunityPlaces(in country: String) async -> Bool {
        guard let answer = try? await APIClient.fetchCommunityPlaces(country: country) else { return false }
        let pages = answer.map(Place.init(community:))
        await library.save(pages, as: .community, in: country)
        replacePlaces(with: pages, in: country) { $0.isCommunitySuggested }
        return true
    }

    /// Approved business pages with a location appear on the map next to official places.
    private func updateBusinessPlaces(in country: String) async -> Bool {
        var query = BusinessProAPI.DirectoryQuery()
        query.withLocation = true
        query.limit = 500
        query.country = country
        guard let answer = try? await BusinessProAPI.directory(query) else { return false }
        let pages = answer.items.compactMap(Place.init(business:))
        await library.save(pages, as: .business, in: country)
        replacePlaces(with: pages, in: country) { $0.businessID != nil }
        return true
    }

    private func replacePlaces(with pages: [Place], in country: String, where isReplaced: (Place) -> Bool) {
        guard country == countryCode else { return }
        let others = places.filter { !isReplaced($0) }
        let known = Set(others.map(\.id))
        let new = pages.filter { !known.contains($0.id) && safetyPolicy.allows($0) }
        guard new != places.filter(isReplaced) else { return }
        places = others + new
    }

    func resetContent() async {
        await library.removeSavedAnswers()
        await loadContent()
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
    
    /// A template tagged `country:XX` is shown only in that country; untagged ones everywhere.
    private func matchesCountry(_ template: DocumentTemplate) -> Bool {
        let countryTags = template.tags.filter { $0.hasPrefix("country:") }
        guard !countryTags.isEmpty else { return true }
        return countryTags.contains("country:\(countryCode)")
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
            // The server sends its rows in no fixed order.
            .sorted { $0.priority != $1.priority ? $0.priority > $1.priority : $0.title < $1.title }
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
}
