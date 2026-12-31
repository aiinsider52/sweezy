import XCTest
@testable import sweezy

/// The files in the app share ids across languages, and the server has only a few German and English guides.
/// The directory of a language must still hold every guide the app ships in it.
@MainActor
final class GuideLoadingTests: XCTestCase {
    private var folder: URL!
    private var savedLocale: String?
    private let localeKey = "selected_locale"
    private var defaults: UserDefaults!
    private let suite = "GuideLoadingTests"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        savedLocale = UserDefaults.standard.string(forKey: localeKey)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        GuideServer.install()
        for language in ["uk", "en", "de"] {
            GuideServer.answers[language] = try GuideServer.seededGuides(in: language)
        }
    }

    override func tearDown() async throws {
        GuideServer.uninstall()
        defaults.removePersistentDomain(forName: suite)
        UserDefaults.standard.set(savedLocale, forKey: localeKey)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - Every guide of the language

    func testGermanAndEnglishKeepEveryGuideWhenTheServerAnswers() async throws {
        for language in ["de", "en"] {
            let bundled = try bundledGuides(in: language), server = try serverIDs(in: language)
            XCTAssertFalse(server.isEmpty)
            let service = await launch(in: language)

            let shown = service.getGuidesForLocale(language)
            XCTAssertEqual(shown.count, bundled.count, language)
            XCTAssertEqual(Set(shown.map(\.title)), Set(bundled.map(\.title)), language)
            XCTAssertEqual(Set(shown.map(\.id)), Set(bundled.map(\.id)), language)
            XCTAssertEqual(service.guides.count, Set(service.guides.map(\.id)).count, "A guide shows twice")
            // The answer of the server was used.
            XCTAssertTrue(server.allSatisfy { service.guideSlug(for: $0) != nil })
        }
    }

    func testGuidesOfTheServerGetTheDetailsOfTheApp() async throws {
        for language in ["de", "en"] {
            let server = try serverIDs(in: language)
            let service = await launch(in: language)
            for own in try bundledGuides(in: language) where server.contains(own.id) {
                let guide = try XCTUnwrap(service.getGuide(by: own.id))
                XCTAssertNotNil(guide.source, own.title)
                XCTAssertEqual(guide.source, own.source)
                XCTAssertFalse(guide.links.isEmpty, own.title)
                XCTAssertEqual(guide.links.map(\.url), own.links.map(\.url))
                XCTAssertGreaterThan(guide.priority, 0, own.title)
                XCTAssertEqual(guide.priority, own.priority)
            }
        }
    }

    func testServerAndOfflineGiveTheSameGermanList() async throws {
        let answer = GuideServer.answers["de"]
        GuideServer.answers["de"] = nil
        let offline = await launch(in: "de").getGuidesForLocale("de")
        GuideServer.answers["de"] = answer
        let online = await launch(in: "de").getGuidesForLocale("de")
        // The last answer is kept for a launch without a connection.
        GuideServer.answers["de"] = nil
        let cached = await launch(in: "de").getGuidesForLocale("de")

        XCTAssertFalse(offline.isEmpty)
        XCTAssertEqual(Set(online.map(\.id)), Set(offline.map(\.id)))
        XCTAssertEqual(online.map(\.priority), offline.map(\.priority))
        XCTAssertEqual(cached.map(\.id), online.map(\.id))
    }

    // MARK: - Changing the language

    func testChangingTheLanguageLoadsItsGuides() async throws {
        let service = await launch(in: "uk")
        let ukrainian = Set(service.getGuidesForLocale("uk").map(\.title))
        for language in ["de", "en"] {
            await service.loadLocalizedContent(for: language)
            XCTAssertEqual(service.getGuidesForLocale(language).count, try bundledGuides(in: language).count, language)
        }
        await service.loadLocalizedContent(for: "uk")
        XCTAssertEqual(Set(service.getGuidesForLocale("uk").map(\.title)), ukrainian)
    }

    func testLateUkrainianAnswerDoesNotReplaceTheGermanList() async throws {
        GuideServer.delays["uk"] = 0.6
        let service = makeService(in: "uk")
        let start = Task { await service.loadContent() }
        try await Task.sleep(for: .seconds(0.2))
        await service.loadLocalizedContent(for: "de")
        await start.value
        XCTAssertEqual(service.getGuidesForLocale("de").count, try bundledGuides(in: "de").count)
    }

    /// The Ukrainian list is the server's, untouched, and then the files in the app.
    func testUkrainianListStaysAsItWas() async throws {
        let server = try serverIDs(in: "uk")
        let service = await launch(in: "uk")
        let shown = service.getGuidesForLocale("uk")
        XCTAssertEqual(shown.count, 77)
        XCTAssertTrue(shown.filter { server.contains($0.id) }.allSatisfy { $0.priority == 0 && $0.links.isEmpty })

        GuideServer.answers["uk"] = nil
        try FileManager.default.removeItem(at: folder)
        let offline = await launch(in: "uk")
        XCTAssertEqual(offline.getGuidesForLocale("uk").count, 87)
    }

    // MARK: - Without waiting for the server

    func testContentOfThePhoneIsThereBeforeTheServerAnswers() async throws {
        GuideServer.delays["uk"] = 5
        let service = makeService(in: "uk")
        let loading = Task { await service.loadContent() }
        for _ in 0..<400 where service.news.isEmpty || service.guides.isEmpty || service.places.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNil(service.lastUpdated, "The server has answered already, so this proves nothing")
        XCTAssertFalse(service.guides.isEmpty)
        XCTAssertFalse(service.places.isEmpty)
        XCTAssertFalse(service.checklists.isEmpty)
        XCTAssertFalse(service.templates.isEmpty)
        XCTAssertFalse(service.news.isEmpty)
        XCTAssertFalse(service.isLoading)
        await loading.value
        XCTAssertNotNil(service.lastUpdated)
    }

    func testOneLoadIsSharedInEveryCountry() async throws {
        for country in ["CH", "DE"] {
            GuideServer.forgetRequests()
            let service = makeService(in: "uk")
            service.configureCountry(country)
            async let first: Void = service.loadContent()
            async let second: Void = service.refreshContent()
            async let third: Void = service.loadLocalizedContent(for: "uk")
            _ = await (first, second, third)
            await service.loadLocalizedContent(for: "uk")
            for list in ["guides", "checklists", "templates", "news"] {
                XCTAssertEqual(GuideServer.requests(for: list), 1, "\(country) \(list)")
            }
        }
    }

    func testHiddenContentStaysHiddenOnALaunchWithoutConnection() async throws {
        let all = await launch(in: "uk").guides
        let hidden = try XCTUnwrap(all.last)
        GuideServer.config = try JSONSerialization.data(withJSONObject: [
            "app_version": "2.6", "flags": [String: Bool](), "hidden_content_slugs": [hidden.contentSlug]
        ] as [String: Any])
        let online = await launch(in: "uk")
        XCTAssertFalse(online.guides.contains { $0.contentSlug == hidden.contentSlug })

        GuideServer.config = nil
        GuideServer.answers = [:]
        let offline = await launch(in: "uk")
        XCTAssertFalse(offline.guides.isEmpty)
        XCTAssertFalse(offline.guides.contains { $0.contentSlug == hidden.contentSlug })
    }

    /// A link has the name the website gives a guide. The app knows it from the last answer.
    func testASharedLinkDoesNotWaitForTheServer() async throws {
        _ = await launch(in: "uk")
        GuideServer.delays["uk"] = 5
        let service = makeService(in: "uk")
        await service.prepare(for: .guide(id: "seed-uk-3"))
        XCTAssertNil(service.lastUpdated, "The server has answered already, so this proves nothing")
        XCTAssertNotNil(service.guide(matchingLink: "seed-uk-3"))
        await service.loadContent()
    }

    /// The app was opened without a connection, and the push is tapped when it is back.
    func testALinkAsksTheServerAgainAfterAStartWithoutConnection() async throws {
        let answer = GuideServer.answers["uk"]
        GuideServer.answers = [:]
        let service = await launch(in: "uk")
        XCTAssertNil(service.guide(matchingLink: "seed-uk-3"))
        GuideServer.answers["uk"] = answer
        await service.prepare(for: .guide(id: "seed-uk-3"))
        XCTAssertNotNil(service.guide(matchingLink: "seed-uk-3"))
    }

    func testGoingBackToACountryDuringItsLoadFillsTheListsAgain() async throws {
        GuideServer.delays["uk"] = 5
        let service = makeService(in: "uk")
        let first = Task { await service.loadContent() }
        for _ in 0..<400 where service.news.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        service.configureCountry("DE")
        service.configureCountry("CH")
        XCTAssertTrue(service.benefitRules.isEmpty)
        let second = Task { await service.loadContent() }
        for _ in 0..<400 where service.news.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(service.lastUpdated, "The server has answered already, so this proves nothing")
        XCTAssertFalse(service.guides.isEmpty)
        XCTAssertFalse(service.benefitRules.isEmpty)
        await first.value
        await second.value
    }

    // MARK: - Search

    func testTheIndexFindsWhatTheGuidesFind() throws {
        let guides = try ["uk", "de", "en"].flatMap { try bundledGuides(in: $0) }
        let index = GuideSearchIndex(guides)
        for query in ["страхув", "Ausweis", "КАНТОН", "health", "довідк", "Steuererklärung", "ch.ch", "qwertz"] {
            let expected = Set(guides.filter { $0.searchRelevance(for: query) > 0 }.map(\.id))
            XCTAssertEqual(index.ids(matching: query), expected, query)
        }
        // "й" typed as two characters.
        XCTAssertEqual(index.ids(matching: "першии\u{306}"), index.ids(matching: "перший"))
        XCTAssertFalse(index.ids(matching: "перший").isEmpty)
    }

    /// Several words need not stand next to each other, and a guide that has them in its title comes before the rest.
    func testTheSearchGoesByWordsAndPutsTitlesFirst() throws {
        let index = GuideSearchIndex(try bundledGuides(in: "uk"))
        let statusS = Guide.stableUUID(from: "doc-uk-002")
        // The letter of the permit is typed in Cyrillic by most.
        for query in ["статус s", "статус с", "s статус", "Статус "] {
            XCTAssertLessThanOrEqual(try XCTUnwrap(index.ranks(matching: query)[statusS], query), 1, query)
        }
        XCTAssertTrue(index.ids(matching: "статус qwertz").isEmpty)
        XCTAssertFalse(index.ids(matching: "квартира договір").isEmpty)
    }

    // MARK: - Status S

    /// `ContentSafetyPolicy` hides guides by their words. The guides on status S explain trips abroad,
    /// so a careless word would take them out of the app, and out of 2.5 as soon as the server sends them.
    func testStatusSGuidesAreShownWithTheRulesOfSEM() throws {
        let expected: [(language: String, id: String, facts: [String])] = [
            ("uk", "doc-uk-002", ["4 березня 2028", "за 3 місяці", "за 14 днів", "до 15 днів за півріччя", "Härtefall"]),
            ("en", "doc-en-002", ["4 March 2028", "3 months", "14 days", "15 days per half-year", "Hardship permit"]),
            ("de", "doc-de-002", ["4. März 2028", "3 Monate", "14 Tage", "15 Tage pro Halbjahr", "Härtefallbewilligung"]),
            ("uk", "transport-uk-004", ["15 днів за півріччя", "соціальну службу"])
        ]
        for item in expected {
            let id = Guide.stableUUID(from: item.id)
            let guide = try XCTUnwrap(bundledGuides(in: item.language).first { $0.id == id }, "\(item.id) is missing or hidden")
            for fact in item.facts { XCTAssertTrue(guide.bodyMarkdown.contains(fact), "\(item.id): \(fact)") }
            XCTAssertNotNil(guide.verifiedAt, item.id)
            XCTAssertEqual(guide.source.flatMap(URL.init(string:))?.host(), "www.sem.admin.ch", item.id)
        }
    }

    // MARK: - Putting the list together

    func testTextChangedOnTheServerWins() {
        let own = guide("Alt", language: "de", links: [GuideLink(title: "ch.ch", url: "https://www.ch.ch", type: .website)], priority: 9, source: "https://www.ch.ch")
        let server = guide("Neu", id: own.id, language: "de")
        let list = GuideCatalog.assemble(server: [server], shipped: [own])
        XCTAssertEqual(list.map(\.title), ["Neu"])
        XCTAssertEqual(list[0].bodyMarkdown, server.bodyMarkdown)
        XCTAssertEqual(list[0].source, own.source)
        XCTAssertEqual(list[0].links, own.links)
        XCTAssertEqual(list[0].priority, 9)
        XCTAssertEqual(list[0].lastUpdated, own.lastUpdated)

        let sourced = guide("Neu", id: own.id, language: "de", source: "https://www.sem.admin.ch")
        XCTAssertEqual(GuideCatalog.assemble(server: [sourced], shipped: [own])[0].source, sourced.source)
    }

    func testDetailsDoNotComeFromAnotherLanguage() {
        let own = guide("Стара", language: "uk", priority: 9, source: "https://www.ch.ch")
        let list = GuideCatalog.assemble(server: [guide("Neu", id: own.id, language: "de")], shipped: [own])
        XCTAssertEqual(list.map(\.title), ["Neu"])
        XCTAssertNil(list[0].source)
    }

    func testImportedGuideReplacesTheOneWithItsTitle() {
        let shipped = [guide("Steuern", language: "de"), guide("Wohnung", language: "de"), guide("Wohnung", language: "de")]
        let server = [guide("steuern ", language: "de"), guide("Wohnung", id: shipped[1].id, language: "de")]
        let list = GuideCatalog.assemble(server: server, shipped: shipped)
        // Two guides in the app share a title: both stay.
        XCTAssertEqual(list.map(\.id), [server[0].id, shipped[1].id, shipped[2].id])
    }

    // MARK: - Helpers

    private func makeService(in language: String) -> ContentService {
        UserDefaults.standard.set(language, forKey: localeKey)
        return ContentService(bundle: .main, cacheDirectory: folder, defaults: defaults, autoLoad: false)
    }

    /// What the app does when it starts.
    private func launch(in language: String) async -> ContentService {
        let service = makeService(in: language)
        await service.loadContent()
        await service.loadLocalizedContent(for: language)
        return service
    }

    /// Every guide file in the app, read without the service, less what the safety policy hides.
    private func bundledGuides(in language: String) throws -> [Guide] {
        let files = try XCTUnwrap(Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil))
            .filter { $0.lastPathComponent.hasPrefix("guides") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try files
            .flatMap { try decoder.decode([Guide].self, from: Data(contentsOf: $0)) }
            .filter { $0.language == language && ContentSafetyPolicy().allows($0) }
    }

    private func serverIDs(in language: String) throws -> Set<UUID> {
        let rows = try JSONSerialization.jsonObject(with: XCTUnwrap(GuideServer.answers[language])) as? [[String: Any]]
        return Set(try XCTUnwrap(rows).compactMap { ($0["id"] as? String).map(Guide.stableUUID(from:)) })
    }

    private func guide(
        _ title: String, id: UUID = UUID(), language: String, links: [GuideLink] = [], priority: Int = 0, source: String? = nil
    ) -> Guide {
        Guide(id: id, title: title, bodyMarkdown: "Text: \(title)", category: .documents, links: links, priority: priority, language: language, source: source)
    }
}

/// Answers every request of `URLSession.shared` on the device, so no test talks to the real server.
private final class GuideServer: URLProtocol {
    nonisolated(unsafe) static var answers: [String: Data] = [:]
    nonisolated(unsafe) static var delays: [String: TimeInterval] = [:]
    nonisolated(unsafe) static var config: Data?
    nonisolated(unsafe) private static var paths: [String] = []
    private static let lock = NSLock()

    static func requests(for list: String) -> Int { lock.withLock { paths.count { $0 == list } } }
    static func forgetRequests() { lock.withLock { paths = [] } }

    static func install() {
        forgetRequests()
        config = nil
        answers = [:]
        delays = [:]
        URLProtocol.registerClass(GuideServer.self)
    }

    static func uninstall() { URLProtocol.unregisterClass(GuideServer.self) }

    /// What the server sends after migration 0050: its seed files, each guide with its own language,
    /// and without source, links and priority.
    static func seededGuides(in language: String) throws -> Data {
        let files = [
            "guides_uk", "guides_comprehensive_uk", "guides_documents_all", "guides_housing_all", "guides_health_insurance_all",
            "guides_work_finance_all", "guides_education_integration_all", "guides_legal_emergency_all", "guides_transport_banking_all",
            "guides_lifestyle_uk", "guides_extra"
        ]
        var rows: [[String: Any]] = []
        for name in files {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "json"))
            let seeds = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
            for seed in seeds where seed["language"] as? String ?? "uk" == language {
                rows.append([
                    "id": seed["id"] ?? "", "title": seed["title"] ?? "", "slug": "seed-\(language)-\(rows.count)",
                    "description": seed["subtitle"] ?? "", "content": seed["bodyMarkdown"] ?? "", "category": seed["category"] ?? "",
                    "country_code": "CH", "language": language, "source_title": seed["sourceTitle"] ?? "", "is_published": true
                ])
            }
        }
        return try JSONSerialization.data(withJSONObject: rows)
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.scheme?.hasPrefix("http") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let language = query.first { $0.name == "language" }?.value ?? ""
        let path = request.url?.lastPathComponent ?? ""
        Self.lock.withLock { Self.paths.append(path) }
        let isGuides = path == "guides"
        let body = isGuides ? Self.answers[language] : path == "remote-config" ? Self.config : nil
        let finish = { [self] in
            let response = HTTPURLResponse(url: request.url!, statusCode: body == nil ? 503 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body ?? Data())
            client?.urlProtocolDidFinishLoading(self)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + (isGuides ? Self.delays[language] ?? 0 : 0), execute: finish)
    }

    override func stopLoading() {}
}
