import Combine
import XCTest
@testable import sweezy

/// The checklist list must be the same on every launch, whatever answers first, and ticks must stay.
@MainActor
final class ChecklistLoadingTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private let suite = "ChecklistLoadingTests"
    private var savedLocale: String?

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        // The service starts in the language of the app, and another test may have left a different one.
        savedLocale = UserDefaults.standard.string(forKey: "selected_locale")
        UserDefaults.standard.set("uk", forKey: "selected_locale")
        StubServer.install()
    }

    override func tearDown() async throws {
        StubServer.uninstall()
        UserDefaults.standard.set(savedLocale, forKey: "selected_locale")
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - The same list every time

    func testListDoesNotChangeDuringALaunch() async throws {
        StubServer.checklists = try StubServer.seededChecklists()
        StubServer.delays = ["checklists": 0.2, "news": 0.8]
        let service = makeService()
        var counts: [Int] = []
        let trace = service.$checklists.dropFirst().sink { list in
            counts.append(list.filter { ($0.language ?? "uk") == "uk" }.count)
        }
        await launch(service)
        trace.cancel()

        XCTAssertEqual(Set(counts), [12], "The list changed while it was loading: \(counts)")
        XCTAssertGreaterThan(counts.count, 1, "The answer of the server was never used")
    }

    func testServerAndOfflineGiveTheSameList() async throws {
        let offline = makeService()
        await launch(offline)
        StubServer.checklists = try StubServer.seededChecklists()
        let online = makeService()
        await launch(online)

        let expected = offline.getChecklistsForLocale("uk"), actual = online.getChecklistsForLocale("uk")
        XCTAssertEqual(actual.map(\.title), expected.map(\.title))
        XCTAssertEqual(actual.map { $0.orderedSteps.map(\.id) }, expected.map { $0.orderedSteps.map(\.id) })
        XCTAssertEqual(actual.map(\.category), expected.map(\.category))
        XCTAssertEqual(Set(actual.map { $0.title.lowercased() }).count, actual.count, "A checklist shows twice")
    }

    func testFailedRefreshKeepsTheListOfTheServer() async throws {
        StubServer.checklists = try StubServer.checklists([("server-only", "Лише на сервері", ["Крок"])])
        let service = makeService()
        await launch(service)
        XCTAssertTrue(service.checklists.contains { $0.title == "Лише на сервері" })

        StubServer.checklists = nil
        await service.refreshContent()
        XCTAssertTrue(service.checklists.contains { $0.title == "Лише на сервері" })
        let nextLaunch = makeService()
        await launch(nextLaunch)
        XCTAssertEqual(nextLaunch.checklists.map(\.title), service.checklists.map(\.title))
    }

    func testChangingTheLanguageLoadsItsList() async throws {
        StubServer.checklists = try StubServer.seededChecklists()
        let service = makeService()
        await launch(service)
        await service.loadLocalizedContent(for: "de")
        XCTAssertEqual(service.getChecklistsForLocale("de").map(\.title), ["Anmeldung in der Schweiz: Erste Schritte"])
        await service.loadLocalizedContent(for: "uk")
        XCTAssertEqual(service.getChecklistsForLocale("uk").count, 12)
    }

    // MARK: - Putting the list together

    /// Once the server gives its English lists the right language, it answers for English too.
    func testListsThatAreOnlyInTheAppStayWhenTheServerAnswers() async throws {
        StubServer.checklists = try StubServer.seededChecklists(in: "uk")
        StubServer.englishChecklists = try StubServer.seededChecklists(in: "en")
        let service = makeService()
        await launch(service)
        XCTAssertEqual(service.getChecklistsForLocale("uk").count, 12)

        await service.loadLocalizedContent(for: "en")
        let english = service.getChecklistsForLocale("en").map(\.title)
        XCTAssertEqual(english.count, 10)
        XCTAssertTrue(english.contains("First 7 Days in Switzerland"))
        XCTAssertTrue(english.contains("Registration in Switzerland: First Steps"))
    }

    func testExtraIsSkippedWhenItsTitleIsThere() {
        let server = [Checklist(title: "Податки ", description: "", category: .finance, estimatedDuration: "", steps: [])]
        let extras = ["податки", "Інтернет"].map {
            Checklist(title: $0, description: "", category: .finance, estimatedDuration: "", steps: [])
        }
        let list = ChecklistCatalog.assemble(server: server, localized: [], extras: extras, shipped: extras)
        XCTAssertEqual(list.map(\.title), ["Податки ", "Інтернет"])
    }

    func testTextChangedOnTheServerWins() {
        let kept = ChecklistStep(title: "Same", description: "Details", order: 1)
        let own = Checklist(title: "Old", description: "", category: .housing, estimatedDuration: "", steps: [kept], language: "en")
        let server = Checklist(
            id: own.id, title: "Новий", description: "", category: .integration, estimatedDuration: "",
            steps: ["New", "Same", "Same"].enumerated().map { ChecklistStep(title: $1, description: $1, order: $0) }, language: "uk"
        )
        let item = ChecklistCatalog.complete([server], from: [own])[0]
        XCTAssertEqual(item.title, "Новий")
        XCTAssertEqual(item.language, "uk")
        XCTAssertEqual(item.steps.map(\.title), ["New", "Same", "Same"])
        XCTAssertEqual(item.steps[1].id, kept.id)
        XCTAssertEqual(item.steps[1].description, "Details")
        XCTAssertEqual(Set(item.steps.map(\.id)).count, 3)
    }

    // MARK: - Ticks

    func testStepsKeepTheirIDsFromOneLoadToTheNext() async throws {
        StubServer.checklists = try StubServer.checklists([("server-only", "Лише на сервері", ["Перший", "Другий"])])
        var ids: [[UUID]] = []
        for _ in 0..<2 {
            let service = makeService()
            await launch(service)
            ids.append(try XCTUnwrap(service.checklists.first { $0.title == "Лише на сервері" }).orderedSteps.map(\.id))
        }
        XCTAssertEqual(ids[0], ids[1])
    }

    func testTicksOnTheOldRandomIDsAreMoved() async throws {
        let shipped = makeService()
        await launch(shipped)
        let plan = try XCTUnwrap(shipped.checklists.first { $0.title == "Оренда житла в Швейцарії" })
        // The copy an older version saved: the same steps under random ids.
        let old = Checklist(
            id: plan.id, title: plan.title, description: "", category: .integration, estimatedDuration: "—",
            steps: plan.orderedSteps.enumerated().map { ChecklistStep(title: $1.title, description: "", order: $0) }, language: "uk"
        )
        let key = "acct.guest.checklist.\(plan.id.uuidString).completed"
        let ticked = [old.steps[2].id, plan.orderedSteps[0].id, UUID()]
        defaults.set(ticked.map(\.uuidString), forKey: key)
        let oldFile = folder.appendingPathComponent("checklists-CH.json")
        try JSONEncoder().encode([old]).write(to: oldFile)

        await launch(makeService())

        let saved = Set(defaults.stringArray(forKey: key) ?? [])
        XCTAssertEqual(saved, Set([0, 2].map { plan.orderedSteps[$0].id.uuidString }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldFile.path))
    }

    // MARK: - Helpers

    private func makeService() -> ContentService {
        ContentService(bundle: .main, cacheDirectory: folder, defaults: defaults, autoLoad: false)
    }

    /// What the app does when it starts.
    private func launch(_ service: ContentService) async {
        await service.loadContent()
        await service.loadLocalizedContent(for: "uk")
    }
}

/// Answers every request of `URLSession.shared` on the device, so no test talks to the real server.
final class StubServer: URLProtocol {
    nonisolated(unsafe) static var checklists: Data?
    nonisolated(unsafe) static var englishChecklists: Data?
    nonisolated(unsafe) static var delays: [String: TimeInterval] = [:]

    static func install() {
        checklists = nil
        englishChecklists = nil
        delays = [:]
        URLProtocol.registerClass(StubServer.self)
    }

    static func uninstall() { URLProtocol.unregisterClass(StubServer.self) }

    static func checklists(_ items: [(id: String, title: String, steps: [String])]) throws -> Data {
        try JSONSerialization.data(withJSONObject: items.map {
            ["id": $0.id, "title": $0.title, "items": $0.steps, "language": "uk", "is_published": true] as [String: Any]
        })
    }

    /// What the server sends: the seeds of the app without step details. For uk it was all of them,
    /// marked "uk"; with a language, only those written in it.
    static func seededChecklists(in language: String? = nil) throws -> Data {
        var items: [[String: Any]] = []
        for name in ["checklists_uk", "checklists", "checklists_extra"] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: "json"))
            let seeds = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
            for seed in seeds where language == nil || seed["language"] as? String ?? "uk" == language {
                let steps = seed["steps"] as? [[String: Any]] ?? []
                items.append([
                    "id": seed["id"] ?? "", "title": seed["title"] ?? "", "description": seed["description"] ?? "",
                    "items": steps.compactMap { $0["title"] }, "country_code": "CH", "language": language ?? "uk", "is_published": true
                ])
            }
        }
        return try JSONSerialization.data(withJSONObject: items)
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.scheme?.hasPrefix("http") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let endpoint = request.url?.lastPathComponent ?? ""
        let query = request.url?.query ?? ""
        let answer = query.contains("language=uk") ? Self.checklists
            : query.contains("language=en") ? Self.englishChecklists ?? Data("[]".utf8) : Data("[]".utf8)
        let body = endpoint == "checklists" ? answer : nil
        let finish = { [self] in
            let response = HTTPURLResponse(url: request.url!, statusCode: body == nil ? 503 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body ?? Data())
            client?.urlProtocolDidFinishLoading(self)
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + (Self.delays[endpoint] ?? 0), execute: finish)
    }

    override func stopLoading() {}
}
