import XCTest
@testable import sweezy

@MainActor
final class JobsStoreTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: "JobsStoreTests"))
        defaults.removePersistentDomain(forName: "JobsStoreTests")
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: "JobsStoreTests") }

    private func store(_ service: JobsService, isSignedIn: Bool = true) -> JobsStore {
        let store = JobsStore(service: service, defaults: defaults)
        store.useSample({ JobSamples.fill($0) }, isSignedIn: isSignedIn)
        return store
    }

    private func problem(_ code: Int) -> NSError { NSError(domain: "API", code: code, userInfo: [NSLocalizedDescriptionKey: "server \(code)"]) }

    // MARK: Search

    func testAnOldServerGetsTheWordsAgain() async {
        var asked: [APIClient.JobSearchQuery] = []
        var service = JobSamples.service(.old)
        let answer = service.search
        service.search = { asked.append($0); return try await answer($0) }
        let store = store(service)
        store.query = "Küchenhilfe"
        await store.search()
        XCTAssertEqual(asked.first?.occupation, "kitchen_help")
        XCTAssertEqual(asked.last?.text, "Küchenhilfe")
        XCTAssertNil(asked.last?.occupation)
        XCTAssertEqual(asked.count, 2)
        XCTAssertFalse(store.hasAllFilters)
        XCTAssertEqual(store.phase, .ready)
        XCTAssertFalse(store.jobs.isEmpty)
    }

    func testANewSearchThrowsTheOldAnswerAway() async {
        var service = JobSamples.service()
        service.search = { query in
            try await Task.sleep(for: .milliseconds(query.text == "slow" ? 250 : 20))
            return .init(items: [APIClient.JobItem(id: query.text, title: query.text)], outside_links: [])
        }
        let store = store(service)
        store.query = "slow"
        async let first: Void = store.search()
        try? await Task.sleep(for: .milliseconds(60))
        store.query = "fast"
        await store.search()
        await first
        XCTAssertEqual(store.jobs.map(\.id), ["fast"])
        XCTAssertEqual(store.phase, .ready)
    }

    func testStates() async {
        let nothing = store(JobSamples.service(.nothing))
        await nothing.search()
        XCTAssertEqual(nothing.phase, .empty)
        let down = store(JobSamples.service(.down))
        await down.search()
        XCTAssertEqual(down.phase, .failed)
        XCTAssertFalse(down.outsideLinks.isEmpty, "Other sites are most useful now")
        let offline = store(JobSamples.service(.offline))
        await offline.search()
        guard case .offline(.some) = offline.phase else { return XCTFail("\(offline.phase)") }
        XCTAssertEqual(offline.jobs.count, 2)
        var closed = JobSamples.service()
        closed.search = { _ in throw self.problem(401) }
        let guest = store(closed, isSignedIn: false)
        await guest.search()
        XCTAssertEqual(guest.phase, .signIn)
    }

    func testTheNextPageComesOnceAndKeepsTheListWhenItFails() async {
        var pages: [Int] = []
        var fails = false
        var service = JobSamples.service()
        service.search = { query in
            pages.append(query.page)
            if fails { throw self.problem(500) }
            let items = (0..<20).map { APIClient.JobItem(id: "\(query.page == 1 ? $0 : $0 + 19)", title: "Job") }
            return .init(items: items, pages: 3, outside_links: [])
        }
        let store = store(service)
        await store.search()
        await store.loadMoreIfNeeded(after: store.jobs[3])
        XCTAssertEqual(pages, [1])
        await store.loadMoreIfNeeded(after: store.jobs[16])
        XCTAssertEqual(pages, [1, 2])
        XCTAssertEqual(store.jobs.count, 39, "A vacancy on both pages stands there once")
        fails = true
        await store.loadMore()
        XCTAssertTrue(store.loadMoreFailed)
        XCTAssertEqual(store.jobs.count, 39)
        XCTAssertEqual(store.phase, .ready)
    }

    func testFiltersAndSearchesAreRemembered() async {
        let first = store(JobSamples.service())
        first.filters.germanMax = "a2"
        first.filters.region = "ZH"
        XCTAssertEqual(first.filters.activeCount, 2)
        first.query = "Koch"
        await first.search()
        first.query = "koch"
        await first.search()
        let second = JobsStore(service: JobSamples.service(), defaults: defaults)
        XCTAssertEqual(second.filters.germanMax, "a2")
        XCTAssertEqual(second.filters.region, "ZH")
        XCTAssertEqual(second.recent, ["koch"])
        second.forgetRecent()
        XCTAssertTrue(second.recent.isEmpty)
    }

    func testFiltersForTheListSortedByTheServer() {
        var filters = JobsStore.Filters()
        XCTAssertTrue(filters.allow(JobSamples.hotel))
        filters.germanMax = "a2"
        XCTAssertFalse(filters.allow(JobSamples.hotel))
        XCTAssertTrue(filters.allow(JobSamples.sales), "Vacancies without a level stay, as the filter says")
        filters = .init()
        filters.applyKind = "email"
        XCTAssertTrue(filters.allow(JobSamples.hotel))
        XCTAssertFalse(filters.allow(JobSamples.warehouse))
        filters = .init()
        filters.workload = "part"
        XCTAssertTrue(filters.allow(JobSamples.kitchen))
        XCTAssertFalse(filters.allow(JobSamples.warehouse))
        filters = .init()
        filters.postedWithin = 3
        XCTAssertTrue(filters.allow(JobSamples.hotel))
        XCTAssertFalse(filters.allow(JobSamples.care))
    }

    // MARK: Saved and sent

    func testABookmarkGoesBackWhenTheServerSaysNo() async {
        var service = JobSamples.service()
        let store = store(service)
        await store.toggleSaved(JobSamples.hotel)
        XCTAssertTrue(store.isSaved(JobSamples.hotel))
        await store.toggleSaved(JobSamples.hotel)
        XCTAssertFalse(store.isSaved(JobSamples.hotel))

        service.update = { _, _ in throw self.problem(500) }
        let failing = self.store(service)
        await failing.toggleSaved(JobSamples.hotel)
        XCTAssertFalse(failing.isSaved(JobSamples.hotel))
        XCTAssertEqual(failing.notice?.text, "server 500")
    }

    func testASentApplicationIsNotRemovedByTheBookmark() async {
        let store = store(JobSamples.service(applications: [JobSamples.application(JobSamples.hotel, "applied")]))
        await store.reloadApplications()
        await store.toggleSaved(JobSamples.hotel)
        XCTAssertEqual(store.visibleStatus(of: JobSamples.hotel), "applied")
    }

    func testARemovedLetterComesBack() async throws {
        let store = store(JobSamples.service(applications: [JobSamples.application(JobSamples.hotel, "prepared", letter: "Guten Tag")]))
        await store.reloadApplications()
        await store.remove(store.applications[0])
        XCTAssertTrue(store.applications.isEmpty)
        try XCTUnwrap(store.notice?.undo)()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(store.applications.first?.cover_letter, "Guten Tag")
        XCTAssertEqual(store.applications.first?.status, "prepared")
    }

    func testANewVacancyGoesThroughPreparedFirst() async throws {
        var sent: [String] = []
        var service = JobSamples.service()
        let update = service.update
        service.update = { sent.append($1.status); return try await update($0, $1) }
        let store = store(service)
        try await store.setStatus("applied", channel: "form", for: JobSamples.warehouse.id)
        XCTAssertEqual(sent, ["prepared", "applied"])
        XCTAssertEqual(store.application(for: JobSamples.warehouse.id)?.channel, "form")
    }

    // MARK: The question after another page

    private func pending(hours: Double = 0) -> JobsStore.PendingApplication {
        .init(jobID: JobSamples.warehouse.id, title: "Lager", company: "Beispiel", channel: "form", openedAt: Date().addingTimeInterval(-hours * 3_600))
    }

    func testTheQuestionSurvivesARestart() async {
        store(JobSamples.service()).pendingOutside = pending()
        let next = JobsStore(service: JobSamples.service(), defaults: defaults)
        XCTAssertEqual(next.pendingOutside?.jobID, JobSamples.warehouse.id)
        XCTAssertTrue(next.shouldAskAboutPending())
        XCTAssertFalse(next.shouldAskAboutPending(), "Asked once per visit")
        next.pendingOutside = pending(hours: 30)
        XCTAssertNil(JobsStore(service: JobSamples.service(), defaults: defaults).pendingOutside, "After a day nobody remembers")
    }

    func testAnswers() async {
        let store = store(JobSamples.service())
        store.pendingOutside = pending()
        await store.answerPending(.notYet)
        XCTAssertNil(store.pendingOutside)
        XCTAssertNil(store.application(for: JobSamples.warehouse.id), "Nothing is claimed")
        store.pendingOutside = pending()
        await store.answerPending(.sent)
        XCTAssertEqual(store.application(for: JobSamples.warehouse.id)?.status, "applied")
        XCTAssertEqual(store.application(for: JobSamples.warehouse.id)?.channel, "form")
    }

    func testAnAnswerIsNotLostWithoutANetwork() async {
        var service = JobSamples.service()
        service.update = { _, _ in throw URLError(.notConnectedToInternet) }
        let store = store(service)
        store.pendingOutside = pending()
        await store.answerPending(.sent)
        XCTAssertNil(store.pendingOutside, "The answer waits in the list, so nobody is asked twice")
        XCTAssertEqual(store.application(for: JobSamples.warehouse.id)?.status, "applied")
        XCTAssertEqual(store.waiting, [JobSamples.warehouse.id])
        XCTAssertNotNil(store.notice)
    }

    // MARK: CV and alerts

    func testOneTapChangesTheCVAndCanBeTakenBack() throws {
        let store = store(JobSamples.service())
        let before = store.draft.resume
        store.addSkill(uk: "Права на навантажувач", de: "Staplerausweis")
        XCTAssertEqual(store.resume?.skills.last, "Права на навантажувач", "This CV is written in Ukrainian")
        XCTAssertEqual(store.fit(for: JobSamples.warehouse)?.rows.first { $0.id == "forklift" }?.state, .yes)
        try XCTUnwrap(store.notice?.undo)()
        XCTAssertEqual(store.draft.resume, before)
        XCTAssertEqual(store.fit(for: JobSamples.warehouse)?.rows.first { $0.id == "forklift" }?.state, .missing)
    }

    func testGermanLevelReplacesTheOldOne() {
        let store = store(JobSamples.service())
        store.setGerman(.b1)
        XCTAssertEqual(store.resume?.languages.filter { CVLanguageCatalog.code(for: $0.name) == "de" }.count, 1)
        XCTAssertEqual(store.fit(for: JobSamples.warehouse)?.rows.first { $0.id == "german" }?.state, .yes)
    }

    func testAnAlertUsesAWordTheServerKnows() async {
        var service = JobSamples.service()
        var words: String?
        let add = service.addAlert
        service.addAlert = { words = $1; return try await add($0, $1, $2) }
        let store = store(service)
        XCTAssertFalse(store.canAddAlert)
        let kitchen = JobCatalog.bundled.occupation("kitchen_help")
        store.query = kitchen?.de ?? ""
        await store.search()
        let isAdded = await store.addAlert()
        XCTAssertTrue(isAdded)
        XCTAssertEqual(words, kitchen?.words.first.map(JobWords.bare))
        XCTAssertTrue(store.hasAlertForSearch)

        service.addAlert = { _, _, _ in throw self.problem(409) }
        let full = self.store(service)
        full.query = "Koch"
        await full.search()
        let isRefused = await full.addAlert()
        XCTAssertFalse(isRefused)
        XCTAssertEqual(full.notice?.text, "jobs.alert.limit".localized)
    }
}
