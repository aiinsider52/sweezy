import XCTest
@testable import sweezy

/// The files in the app share ids across languages, and the server has only a few German and English guides.
/// The directory of a language must still hold every guide the app ships in it.
@MainActor
final class GuideLoadingTests: XCTestCase {
    private var folder: URL!
    private var savedLocale: String?
    private let localeKey = "selected_locale"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        savedLocale = UserDefaults.standard.string(forKey: localeKey)
        GuideServer.install()
        for language in ["uk", "en", "de"] {
            GuideServer.answers[language] = try GuideServer.seededGuides(in: language)
        }
    }

    override func tearDown() async throws {
        GuideServer.uninstall()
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
        XCTAssertEqual(shown.count, 76)
        XCTAssertTrue(shown.filter { server.contains($0.id) }.allSatisfy { $0.priority == 0 && $0.links.isEmpty })

        GuideServer.answers["uk"] = nil
        try FileManager.default.removeItem(at: folder)
        let offline = await launch(in: "uk")
        XCTAssertEqual(offline.getGuidesForLocale("uk").count, 87)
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
        return ContentService(bundle: .main, cacheDirectory: folder, autoLoad: false)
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
        return try files
            .flatMap { try JSONDecoder().decode([Guide].self, from: Data(contentsOf: $0)) }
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

    static func install() {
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
        let isGuides = request.url?.lastPathComponent == "guides"
        let body = isGuides ? Self.answers[language] : nil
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
