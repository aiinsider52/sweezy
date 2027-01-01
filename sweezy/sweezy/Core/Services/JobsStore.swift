import Combine
import Foundation

/// The calls the job screens make. The tests and the screens for screenshots put their own answers here.
struct JobsService {
    var search: (APIClient.JobSearchQuery) async throws -> APIClient.JobSearchResponse = { try await APIClient.searchJobs($0) }
    var stored: (APIClient.JobSearchQuery) -> (answer: APIClient.JobSearchResponse, date: Date)? = { JobSearchCache.list(for: $0) }
    var match: (CVResume, String?, String?) async throws -> [APIClient.JobItem] = { try await APIClient.matchJobs(resume: $0, region: $1, permit: $2) }
    var job: (String) async throws -> APIClient.JobItem = { try await APIClient.job(id: $0) }
    var catalog: () async throws -> Data = { try await APIClient.jobCatalogData() }
    var applications: () async throws -> [APIClient.JobApplication] = { try await APIClient.listJobApplications() }
    var update: (String, APIClient.JobApplicationChange) async throws -> APIClient.JobApplication = { try await APIClient.updateJobApplication(jobId: $0, $1) }
    var delete: (String) async throws -> Void = { try await APIClient.deleteJobApplication(jobId: $0) }
    var apply: (String, APIClient.JobApplyForm) async throws -> APIClient.JobApplication = { try await APIClient.applyToJob(id: $0, $1) }
    var report: (String, String) async throws -> Void = { try await APIClient.reportJob(id: $0, reason: $1) }
    var translate: (String, String) async throws -> String = { try await APIClient.translateJob(id: $0, language: $1).text }
    var alerts: () async throws -> [APIClient.JobAlert] = { try await APIClient.listJobAlerts() }
    var addAlert: (String, String, String?) async throws -> APIClient.JobAlert = { try await APIClient.createJobAlert(name: $0, keywords: $1, region: $2) }
    var changeAlert: (APIClient.JobAlert) async throws -> APIClient.JobAlert = { try await APIClient.updateJobAlert($0) }
    var deleteAlert: (String) async throws -> Void = { try await APIClient.deleteJobAlert(id: $0) }
    var kit: (APIClient.JobItem, CVResume, String) async throws -> CareerAPI.Kit = { try await CareerAPI.applicationKit(job: $0, cv: $1, letterLanguage: $2) }
    var translateCV: (CVResume) async throws -> CVResume = { try await APIClient.translateCVToGerman(resume: $0) }
}

/// The search, the saved and sent vacancies and the CV they are compared with. One for all job screens.
@MainActor
final class JobsStore: ObservableObject {
    enum Phase: Equatable {
        case idle, loading, ready, empty
        /// Our side cannot deliver.
        case failed
        /// No network. The date belongs to the stored list that is shown, if there is one.
        case offline(Date?)
        /// An older server shows its list only to people with an account.
        case signIn
    }

    enum Sort: String { case newest, relevance, best }

    struct Filters: Codable, Equatable {
        /// A town as typed.
        var place = ""
        /// The code of a region picked from the list.
        var region: String?
        /// none, a1 … c2: the most the vacancy may ask for.
        var germanMax: String?
        var noExperience = false
        var noDegree = false
        var remote = false
        var workload: String?
        var applyKind: String?
        var postedWithin: Int?
        var minSalary: Int?

        var hasPlace: Bool { region != nil || !place.trimmed.isEmpty }

        var activeCount: Int {
            [hasPlace, germanMax != nil, noExperience, noDegree, remote, workload != nil, applyKind != nil, postedWithin != nil, minSalary != nil]
                .filter { $0 }.count
        }
    }

    /// A vacancy opened on the page of the employer. Only the person knows what happened there.
    struct PendingApplication: Codable, Equatable, Identifiable {
        let jobID: String
        let title: String
        let company: String?
        let channel: String
        let openedAt: Date

        var id: String { jobID }
        var isFresh: Bool { Date().timeIntervalSince(openedAt) < 24 * 3_600 }
    }

    /// Something was changed with one tap and can be taken back for a few seconds.
    struct Notice: Identifiable {
        let id = UUID()
        let text: String
        var undo: (() -> Void)?
    }

    // MARK: What the screens show

    @Published var query = ""
    @Published var filters = Filters() { didSet { if filters != oldValue { keepFilters() } } }
    @Published var sort = Sort.newest

    @Published private(set) var jobs: [APIClient.JobItem] = []
    @Published private(set) var phase = Phase.idle
    @Published private(set) var isLoadingMore = false
    @Published private(set) var loadMoreFailed = false
    @Published private(set) var outsideLinks: [APIClient.JobOutsideLink] = []
    /// False after the answer of an older server. The filters it would silently ignore are not offered then.
    @Published private(set) var hasAllFilters = true
    @Published private(set) var searchedText = ""

    @Published private(set) var applications: [APIClient.JobApplication] = []
    @Published private(set) var applicationsFailed = false
    /// False until the server has answered once, so that an empty list is not claimed too early.
    @Published private(set) var hasApplications = false
    /// The server could not be reached, so the list is the one the phone keeps, from `applicationsDate`.
    @Published private(set) var isListFromPhone = false
    /// Vacancies with a change that waits for the network, and those whose words the server did not take.
    @Published private(set) var waiting: Set<String> = []
    @Published private(set) var refused: Set<String> = []
    @Published private(set) var recent: [String] = []
    @Published private(set) var draft = CVDraft()
    /// Nil until something is written in the CV.
    @Published private(set) var resume: CVResume?
    @Published private(set) var catalog = JobCatalog.bundled
    @Published var pendingOutside: PendingApplication? { didSet { if pendingOutside != oldValue { keepPending() } } }
    @Published var notice: Notice?
    /// Set to show the own vacancies after an application.
    @Published var opensMine = false
    /// False for a vacancy opened from a push: there is no list behind it to go back to.
    var hasList = false

    let service: JobsService
    private(set) var isSignedIn = false
    private(set) var email = ""
    private var name = ""
    private var residence: String?

    private let defaults: UserDefaults
    private let book: MyJobsBook
    private var bookChanges: Set<AnyCancellable> = []
    private var candidate: JobFit.Candidate?
    private var fits: [String: JobFit] = [:]
    private var pages = 1
    private var shown: APIClient.JobSearchQuery?
    /// A number for each search. Answers of an older one are thrown away.
    private var searchNumber = 0
    private var draftChanges: AnyCancellable?
    private var isScreenshot = false

    /// Without a book the own vacancies live in the memory only, as samples and tests need it.
    init(service: JobsService = JobsService(), defaults: UserDefaults = .standard, book: MyJobsBook? = nil) {
        self.service = service
        self.defaults = defaults
        self.book = book ?? MyJobsBook(service: service)
        restore()
        self.book.$applications.sink { [weak self] in self?.applications = $0 }.store(in: &bookChanges)
        self.book.$savedAt.sink { [weak self] in self?.hasApplications = $0 != nil }.store(in: &bookChanges)
        self.book.$waiting.sink { [weak self] in self?.waiting = $0 }.store(in: &bookChanges)
        self.book.$refused.sink { [weak self] in self?.refused = $0 }.store(in: &bookChanges)
    }

    // MARK: Opening

    /// Called when a job screen appears and when somebody signs in or out.
    func open(email: String, name: String, isSignedIn: Bool, residence: String?) {
        guard !isScreenshot else { return }
        let isOther = self.email != email || self.isSignedIn != isSignedIn
        self.email = email
        self.name = name
        self.isSignedIn = isSignedIn
        self.residence = residence
        if isOther {
            applicationsFailed = false
            isListFromPhone = false
            alerts = nil
            restore()
        }
        reloadResume()
    }

    private var country: String { APIClient.countryCode }
    private var filtersKey: String { AccountScopedStorage.jobsKey("filters.\(country)") }
    private var recentKey: String { AccountScopedStorage.jobsKey("recent") }
    private var pendingKey: String { AccountScopedStorage.jobsKey("pendingOutside") }

    private func restore() {
        func value<Value: Decodable>(_ key: String) -> Value? {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
        }
        filters = value(filtersKey) ?? Filters()
        recent = defaults.stringArray(forKey: recentKey) ?? []
        let pending: PendingApplication? = value(pendingKey)
        pendingOutside = pending?.isFresh == true ? pending : nil
    }

    private func keepFilters() {
        defaults.set(try? JSONEncoder().encode(filters), forKey: filtersKey)
    }

    private func keepPending() {
        defaults.set(pendingOutside.flatMap { try? JSONEncoder().encode($0) }, forKey: pendingKey)
    }

    /// Newer words and switches, at most once a day. The bundled copy is good enough when this fails.
    func refreshCatalog() async {
        guard let data = try? await service.catalog(), let fresh = JobCatalog(server: data) else { return }
        catalog = fresh
        renewCandidate()
    }

    // MARK: Search

    /// The profession whose name stands in the search field, typed or picked. The server searches for all its words then.
    var searchedOccupation: JobCatalog.Occupation? { occupation(named: query) }

    private func occupation(named text: String) -> JobCatalog.Occupation? {
        let text = JobWords.fold(text.trimmed)
        guard !text.isEmpty else { return nil }
        return catalog.occupations.first { [$0.uk, $0.en, $0.de].contains { JobWords.fold($0) == text } }
    }

    private func currentQuery(page: Int = 1) -> APIClient.JobSearchQuery {
        var search = APIClient.JobSearchQuery()
        // An older server does not know the names of professions and would answer with everything.
        search.occupation = hasAllFilters ? searchedOccupation?.id : nil
        search.text = search.occupation == nil ? query.trimmed : ""
        search.region = filters.region
        search.place = filters.region == nil ? filters.place.trimmed : nil
        search.germanMax = filters.germanMax
        search.noExperience = filters.noExperience
        search.noDegree = filters.noDegree
        search.workplaceType = filters.remote ? "remote" : nil
        search.workload = filters.workload
        search.applyKind = filters.applyKind
        search.postedWithin = filters.postedWithin
        search.minSalary = filters.minSalary
        search.sort = sort == .best ? nil : sort.rawValue
        search.page = page
        return search
    }

    var canSortByCV: Bool { isSignedIn && resume.map { CareerProfileSnapshot(resume: $0).canMatchJobs } ?? false }

    func search() async {
        searchNumber += 1
        let number = searchNumber
        if sort == .best, !canSortByCV { sort = .newest }
        if sort == .relevance, query.trimmed.isEmpty { sort = .newest }
        let search = currentQuery()
        phase = .loading
        loadMoreFailed = false
        isLoadingMore = false
        remember(query.trimmed)
        do {
            let list: [APIClient.JobItem]
            var status: String?
            if sort == .best, let resume {
                let filters = filters
                list = try await service.match(resume, filters.region, residence.flatMap { $0.count == 1 ? $0 : nil })
                    .filter { filters.allow($0, words: search.text, occupation: search.occupation) }
                pages = 1
            } else {
                let answer = try await service.search(search)
                guard number == searchNumber else { return }
                list = answer.items
                pages = answer.pages ?? 1
                status = answer.catalog_status
                outsideLinks = answer.outside_links ?? []
                hasAllFilters = answer.outside_links != nil
                if !hasAllFilters, search.occupation != nil {
                    await self.search()
                    return
                }
            }
            guard number == searchNumber, !Task.isCancelled else { return }
            show(list, of: search)
            phase = !list.isEmpty ? .ready : status == "source_unavailable" ? .failed : .empty
        } catch {
            guard number == searchNumber, !Self.isCancelled(error) else { return }
            failed(error, search)
        }
    }

    private func failed(_ error: Error, _ search: APIClient.JobSearchQuery) {
        let problem = error as NSError
        if problem.code == 401, problem.domain == "API" {
            show([], of: search)
            phase = isSignedIn ? .failed : .signIn
            return
        }
        let isOffline = problem.domain == NSURLErrorDomain
        if let stored = service.stored(search) {
            show(stored.answer.items, of: search)
            outsideLinks = stored.answer.outside_links ?? []
            pages = 1
            phase = .offline(stored.date)
        } else {
            show([], of: search)
            phase = isOffline ? .offline(nil) : .failed
        }
    }

    private func show(_ list: [APIClient.JobItem], of search: APIClient.JobSearchQuery) {
        var seen = Set<String>()
        jobs = list.filter { seen.insert($0.id).inserted }
        shown = search
        searchedText = query.trimmed
    }

    /// The next page is asked for before the person reaches the end.
    func loadMoreIfNeeded(after job: APIClient.JobItem) async {
        guard let index = jobs.firstIndex(where: { $0.id == job.id }), index >= jobs.count - 5 else { return }
        await loadMore()
    }

    func loadMore() async {
        guard phase == .ready, !isLoadingMore, var next = shown, next.page < pages else { return }
        let number = searchNumber
        next.page += 1
        isLoadingMore = true
        loadMoreFailed = false
        do {
            let answer = try await service.search(next)
            guard number == searchNumber else { return }
            let known = Set(jobs.map(\.id))
            jobs += answer.items.filter { !known.contains($0.id) }
            pages = answer.pages ?? pages
            shown = next
        } catch {
            guard number == searchNumber else { return }
            loadMoreFailed = !Self.isCancelled(error)
        }
        isLoadingMore = false
    }

    private static func isCancelled(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    private func remember(_ text: String) {
        guard text.count >= 2 else { return }
        recent = Array(([text] + recent.filter { $0.caseInsensitiveCompare(text) != .orderedSame }).prefix(5))
        defaults.set(recent, forKey: recentKey)
    }

    func forgetRecent() {
        recent = []
        defaults.removeObject(forKey: recentKey)
    }

    // MARK: The CV

    /// The CV builder and the application change the same file, so it is read again when a screen comes back.
    func reloadResume() {
        guard !isScreenshot else { return }
        let fresh = CVDraft()
        fresh.load(email: email, name: name)
        use(fresh, isWritten: CVDraft.isSaved(email: email) || fresh.other != nil)
    }

    private func use(_ fresh: CVDraft, isWritten: Bool) {
        draft = fresh
        resume = isWritten ? fresh.resume : nil
        draftChanges = fresh.$resume.dropFirst().removeDuplicates().sink { [weak self] changed in
            self?.resume = changed
            self?.renewCandidate(changed)
        }
        renewCandidate()
    }

    private func renewCandidate(_ changed: CVResume? = nil) {
        fits = [:]
        candidate = (changed ?? resume).map { JobFit.Candidate(resume: $0, residence: residence, catalog: catalog) }
    }

    /// Nil without a CV.
    func fit(for job: APIClient.JobItem) -> JobFit? {
        guard let candidate else { return nil }
        if let known = fits[job.id] { return known }
        let fit = JobFit.check(job, candidate)
        fits[job.id] = fit
        return fit
    }

    /// The language the person writes the CV in.
    private var writesUkrainian: Bool {
        CVLocalTerms.needsTranslation(draft.resume) || draft.resume.languages.contains { $0.name.hasCyrillic }
    }

    func addSkill(uk: String, de: String) {
        changeCV { $0.skills.append(self.writesUkrainian ? uk : de) } german: { $0.skills.append(de) }
    }

    func setGerman(_ level: CVLanguageLevel) {
        func put(_ level: String, named name: String, in resume: inout CVResume) {
            if let index = resume.languages.firstIndex(where: { CVLanguageCatalog.code(for: $0.name) == "de" }) {
                resume.languages[index].level = level
            } else {
                resume.languages.append(CVLanguage(name: name, level: level))
            }
        }
        let name = CVLanguageCatalog.name("de", in: writesUkrainian ? "uk" : "de")
        changeCV { put(level.stored, named: name, in: &$0) } german: { put(level == .native ? "Muttersprache" : level.code, named: "Deutsch", in: &$0) }
    }

    func setTitle(uk: String, de: String) {
        changeCV { $0.personal.title = self.writesUkrainian ? uk : de } german: { $0.personal.title = de }
    }

    /// One tap in the comparison changes the CV and can be taken back. A German version made earlier gets the same change,
    /// so that nobody has to translate again because of one word.
    private func changeCV(_ change: (inout CVResume) -> Void, german: (inout CVResume) -> Void) {
        let before = draft.resume
        let translated = draft.isTranslated ? draft.document(in: .german) : nil
        var after = before
        change(&after)
        guard after != before else { return }
        put(after, translated: translated.map { var copy = $0; german(&copy); return copy })
        let draft = draft
        notice = Notice(text: "jobs.fit.added".localized) { [weak self] in
            // Changed again in the meantime: then taking back would lose more than this one word.
            guard let self, self.draft === draft, draft.resume == after else { return }
            self.put(before, translated: translated)
        }
    }

    private func put(_ resume: CVResume, translated: CVResume?) {
        draft.resume = resume
        if let translated { _ = draft.keep(german: translated, of: resume) }
        draft.save()
    }

    // MARK: Saved and sent

    func application(for jobID: String) -> APIClient.JobApplication? {
        applications.first { $0.job_id == jobID }
    }

    /// Nil for vacancies that are in no list any more.
    func visibleStatus(of job: APIClient.JobItem) -> String? {
        application(for: job.id).map(\.status).flatMap { ["withdrawn", "rejected"].contains($0) ? nil : $0 }
    }

    func isSaved(_ job: APIClient.JobItem) -> Bool {
        application(for: job.id).map { !["withdrawn", "rejected"].contains($0.status) } ?? false
    }

    /// The list of the phone is there at once. The server brings it up to date and gets what was changed without a network.
    func reloadApplications() async {
        guard isSignedIn else { return }
        do {
            try await book.refresh()
            applicationsFailed = false
            isListFromPhone = false
        } catch {
            guard !Self.isCancelled(error) else { return }
            applicationsFailed = applications.isEmpty && book.savedAt == nil
            isListFromPhone = (error as NSError).domain == NSURLErrorDomain
        }
    }

    var applicationsDate: Date? { book.savedAt }

    /// Shows a change at once and sends it. Only a "no" of the server is an error: without a network the change waits.
    private func change(_ jobID: String, of job: APIClient.JobItem? = nil, isQuiet: Bool = false, _ edit: (inout MyJobsBook.Change) -> Void) async throws {
        let waits = try await book.change(jobID, shows: job.map(Self.row), edit)
        if let job { book.keep(job) }
        if waits, !isQuiet { notice = Notice(text: "jobs.offline.kept".localized) }
    }

    private nonisolated static func row(of job: APIClient.JobItem) -> APIClient.JobApplication {
        APIClient.JobApplication(
            id: "local.\(job.id)", job_id: job.id, job_title: job.title, company: job.company, location: job.location,
            source: job.source, job_url: job.url, status: "saved", apply_kind: job.apply_kind
        )
    }

    /// The bookmark changes at once and goes back when the server says no. A sent application is not removed here.
    func toggleSaved(_ job: APIClient.JobItem) async {
        guard isSignedIn else { return }
        if let known = application(for: job.id), !["withdrawn", "rejected"].contains(known.status) {
            guard ["saved", "prepared"].contains(known.status) else { return }
            await remove(known)
            return
        }
        do { try await change(job.id, of: job) { $0.set("saved") } } catch { say(error) }
    }

    /// Takes a vacancy off the list. A letter or notes written for it come back with "Undo".
    func remove(_ application: APIClient.JobApplication) async {
        do {
            try await change(application.job_id, isQuiet: true) { $0.remove() }
            guard application.cover_letter?.trimmed.isEmpty == false || application.notes?.trimmed.isEmpty == false else { return }
            notice = Notice(text: "jobs.mine.removed".localized) { [weak self] in
                Task { await self?.bringBack(application) }
            }
        } catch {
            say(error)
        }
    }

    private func bringBack(_ application: APIClient.JobApplication) async {
        do {
            try await book.change(application.job_id, shows: application) {
                $0.set(application.status == "prepared" ? "prepared" : "saved")
                $0.notes = application.notes
                $0.letter = application.cover_letter
            }
        } catch {
            say(error)
        }
    }

    /// The server knows the way from one status to the next. A vacancy it has not seen yet starts as "prepared".
    func setStatus(_ status: String, channel: String? = nil, for jobID: String, of job: APIClient.JobItem? = nil) async throws {
        try await change(jobID, of: job) { $0.set(status, channel: channel) }
    }

    /// Opening the application is a step of its own, so that an unfinished one can be found again.
    func startApplication(for job: APIClient.JobItem) async {
        guard isSignedIn, ["saved", "withdrawn", "rejected"].contains(application(for: job.id)?.status ?? "saved") else { return }
        try? await change(job.id, of: job, isQuiet: true) { $0.set("prepared") }
    }

    func saveLetter(_ text: String, for jobID: String) async throws {
        try await change(jobID) { $0.letter = text }
    }

    func saveNotes(_ text: String, for jobID: String) async throws {
        try await change(jobID) { $0.notes = text }
    }

    func apply(_ job: APIClient.JobItem, _ form: APIClient.JobApplyForm) async throws {
        book.received(try await service.apply(job.id, form))
        book.keep(job)
    }

    /// The vacancy as it was last seen on this phone, or the little the list knows about it.
    func vacancy(of row: APIClient.JobApplication) -> APIClient.JobItem { book.job(row.job_id) ?? row.job }

    func storedVacancy(_ id: String) -> APIClient.JobItem? { book.job(id) }

    func keep(_ job: APIClient.JobItem) { book.keep(job) }

    // MARK: Alerts

    /// Nil until they were loaded.
    @Published private(set) var alerts: [APIClient.JobAlert]?
    @Published private(set) var alertsFailed = false

    static let mostAlerts = 10

    /// The word and the place of the search on the screen. Without a word an alert would report everything.
    var canAddAlert: Bool { isSignedIn && phase == .ready && searchedText.count >= 2 }
    var hasAlertForSearch: Bool {
        (alerts ?? []).contains { $0.enabled && alertWords == $0.keywords.trimmed && $0.canton == filters.region }
    }

    /// The name of a profession is short for a list of words. One of them is what the server compares with.
    private var alertWords: String {
        occupation(named: searchedText)?.words.first.map(JobWords.bare) ?? searchedText
    }

    func reloadAlerts() async {
        guard isSignedIn else { return }
        do {
            alerts = try await service.alerts()
            alertsFailed = false
        } catch {
            alertsFailed = alerts == nil && !Self.isCancelled(error)
        }
    }

    /// False when it did not work. The reason stands in the notice.
    func addAlert() async -> Bool {
        do {
            let fresh = try await service.addAlert(String(searchedText.prefix(100)), String(alertWords.prefix(200)), filters.region)
            alerts = [fresh] + (alerts ?? []).filter { $0.id != fresh.id }
            // The same alert existed and was switched off: the server gives that one back.
            if !fresh.enabled { await setAlert(fresh, enabled: true) }
            return true
        } catch {
            if (error as NSError).domain == "API", (error as NSError).code == 409 {
                notice = Notice(text: "jobs.alert.limit".localized)
            } else {
                say(error)
            }
            return false
        }
    }

    func setAlert(_ alert: APIClient.JobAlert, enabled: Bool) async {
        let before = alerts
        var changed = alert
        changed.enabled = enabled
        alerts = alerts?.map { $0.id == alert.id ? changed : $0 }
        do {
            _ = try await service.changeAlert(changed)
        } catch {
            alerts = before
            say(error)
        }
    }

    func deleteAlert(_ alert: APIClient.JobAlert) async {
        let before = alerts
        alerts?.removeAll { $0.id == alert.id }
        do {
            try await service.deleteAlert(alert.id)
            notice = Notice(text: "jobs.alert.deleted".localized) { [weak self] in
                Task { await self?.bringBack(alert) }
            }
        } catch {
            alerts = before
            say(error)
        }
    }

    private func bringBack(_ alert: APIClient.JobAlert) async {
        do {
            let fresh = try await service.addAlert(alert.name, alert.keywords, alert.canton)
            alerts = [fresh] + (alerts ?? [])
        } catch {
            say(error)
        }
    }

    // MARK: Coming back from the page of an employer

    private var askedAbout: PendingApplication?

    /// True once for every visit to such a page. Swiping the question away is an answer too: the next start asks again.
    func shouldAskAboutPending() -> Bool {
        guard let pendingOutside, pendingOutside != askedAbout else { return false }
        askedAbout = pendingOutside
        return true
    }

    func answerPending(_ answer: PendingAnswer) async {
        guard let pending = pendingOutside else { return }
        pendingOutside = nil
        let job = book.job(pending.jobID) ?? APIClient.JobItem(id: pending.jobID, title: pending.title, company: pending.company)
        do {
            switch answer {
            case .sent: try await setStatus("applied", channel: pending.channel, for: pending.jobID, of: job)
            case .notYet: break
            case .closed:
                try await change(pending.jobID, of: job) {
                    $0.tellsClosed = true
                    $0.set("withdrawn")
                }
            }
        } catch {
            // The question comes again, so that the answer is not lost.
            if answer == .sent { pendingOutside = pending }
            say(error)
        }
    }

    enum PendingAnswer { case sent, notYet, closed }

    func say(_ error: Error) {
        guard !Self.isCancelled(error) else { return }
        notice = Notice(text: JobsStore.text(of: error))
    }

    /// Server errors come with a text in the app language already. The system writes about the network in its own words.
    nonisolated static func text(of error: Error) -> String {
        (error as NSError).domain == "API" ? error.localizedDescription : APIErrorText.statusMessage(0)
    }
}

extension JobsStore.Filters {
    /// The list "Best for me" comes sorted from the server, without the filters. The phone applies them.
    func allow(_ job: APIClient.JobItem, words: String = "", occupation: String? = nil, now: Date = Date()) -> Bool {
        if let occupation, job.occupation != occupation { return false }
        if let region, job.canton != region { return false }
        let town = JobWords.fold(place.trimmed)
        if region == nil, !town.isEmpty, !JobWords.fold(job.location ?? "").contains(town) { return false }
        if let germanMax, let asked = job.german_level, Self.levels.firstIndex(of: asked) ?? 0 > Self.levels.firstIndex(of: germanMax) ?? 0 { return false }
        if noExperience, job.no_experience_required != true { return false }
        if noDegree, job.degree_required == true { return false }
        if remote, job.workplace_type != "remote" { return false }
        if let applyKind, applyKind == "email" ? job.apply_email == nil : job.apply_kind != applyKind { return false }
        if let postedWithin {
            guard let date = job.postedAt, now.timeIntervalSince(date) <= Double(postedWithin) * 24 * 3_600 else { return false }
        }
        if let minSalary, (job.salary_max ?? job.salary_min ?? 0) < minSalary { return false }
        if let workload, !job.isWorkload(workload) { return false }
        let wanted = JobWords.fold(words).split(separator: " ")
        let text = JobWords.fold([job.title, job.company ?? "", job.location ?? "", job.description ?? job.snippet ?? ""].joined(separator: " "))
        return wanted.allSatisfy { text.contains($0) }
    }

    static let levels = ["none", "a1", "a2", "b1", "b2", "c1", "c2"]
}

extension APIClient.JobItem {
    var postedAt: Date? { posted_at.flatMap(JobDate.parse) }

    /// The same reading of the words as on the server.
    func isWorkload(_ kind: String) -> Bool {
        let type = JobWords.fold(employment_type ?? "")
        func has(_ words: [String]) -> Bool { words.contains { type.contains($0) } }
        let isPart = has(["part", "teilzeit"]) || (workload_max ?? 100) < 100
        switch kind {
        case "part": return isPart
        case "mini": return has(["minijob", "geringfügig", "aushilf", "stundenlohn"])
        default: return has(["full", "vollzeit", "permanent"]) && !has(["part"])
        }
    }
}

enum JobDate {
    /// SQLite servers and older rows send times without a zone. They mean UTC.
    static func parse(_ text: String) -> Date? {
        ServerDate.parse(text) ?? ServerDate.parse(text + "Z")
    }
}

#if DEBUG
extension JobsStore {
    /// A CV that belongs to nobody, for tests and pictures of the screens. Nil: no CV yet.
    func useSample(_ fill: ((CVDraft) -> Void)?, isSignedIn: Bool = true, residence: String? = "S") {
        isScreenshot = true
        self.isSignedIn = isSignedIn
        self.residence = residence
        let sample = CVDraft()
        fill?(sample)
        use(sample, isWritten: fill != nil)
    }
}
#endif
