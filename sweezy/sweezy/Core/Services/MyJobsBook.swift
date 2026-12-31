import Combine
import UIKit

/// The vacancies a person keeps, with letters and notes, on the server and in a protected file of the account.
/// A change shows at once and is written down before it is sent. Without a network it waits here and goes out later.
@MainActor
final class MyJobsBook: ObservableObject {
    /// Everything still to be told about one vacancy. A later wish replaces an earlier one, so nothing is sent twice.
    struct Change: Codable, Equatable {
        let jobID: String
        var isRemoved = false
        var status: String?
        var channel: String?
        var notes: String?
        var letter: String?
        /// The person said that the vacancy is gone.
        var tellsClosed = false
        /// The day the person applied, which may be earlier than the day the server hears of it.
        var appliedAt: Date?
        /// It could not be sent at once.
        var hasWaited = false
        /// The server refuses it for good. The words of the person stay on this phone.
        var isRefused = false
        /// What the list shows while the server has no row.
        var row: APIClient.JobApplication?

        var hasWords: Bool { [notes, letter].contains { $0?.trimmed.isEmpty == false } }

        mutating func remove() {
            self = Change(jobID: jobID, isRemoved: true, tellsClosed: tellsClosed)
        }

        mutating func set(_ status: String, channel: String? = nil) {
            isRemoved = false
            self.status = status
            if let channel { self.channel = channel }
            if status == "applied" { appliedAt = appliedAt ?? Date() } else if ["saved", "prepared"].contains(status) { appliedAt = nil }
        }
    }

    private struct File: Codable {
        var rows: [APIClient.JobApplication] = []
        /// When the rows last came from the server.
        var savedAt: Date?
        var changes: [Change] = []
        /// The vacancies themselves, for reading them again on the way to the interview.
        var jobs: [String: APIClient.JobItem] = [:]
        /// Real days of applications that the server heard of later.
        var appliedAt: [String: Date] = [:]
    }

    static let shared = MyJobsBook(service: JobsService(), isKept: true)

    @Published private(set) var applications: [APIClient.JobApplication] = []
    @Published private(set) var savedAt: Date?
    /// Vacancies with a change that waits for the network, and those the server refused.
    @Published private(set) var waiting: Set<String> = []
    @Published private(set) var refused: Set<String> = []

    private let service: JobsService
    private let url: (() -> URL)?
    /// Where the rows below came from. The key of the account may change a moment before the notice about it arrives.
    private var home: URL?
    private var file = File()
    /// Another account or an erased phone. Answers that were asked for before belong to nobody then.
    private var generation = 0
    /// The file is there and cannot be read before the phone is unlocked. Writing now would destroy it.
    private var isLocked = false
    /// A request may have reached the server without an answer, so the list is asked for before anything else is sent.
    private var isUnsure = false
    private var line: Task<Void, Never>?
    private var isSendingWaiting = false
    private var askedJobs: Set<String> = []
    private var events: Set<AnyCancellable> = []

    /// `isKept` is false for samples and tests, which live in the memory only. `url` puts the file somewhere else.
    init(service: JobsService, isKept: Bool = false, url: (() -> URL)? = nil) {
        self.service = service
        self.url = url ?? (isKept ? { AccountScopedStorage.fileURL(named: "my-jobs.json") } : nil)
        reload()
        guard isKept else { return }
        let center = NotificationCenter.default
        center.publisher(for: .accountScopeDidChange).sink { [weak self] _ in
            MainActor.assumeIsolated {
                self?.reload()
                self?.sendWaiting()
            }
        }.store(in: &events)
        center.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { if self?.isLocked == true { self?.reload() } }
        }.store(in: &events)
        center.publisher(for: UIApplication.didBecomeActiveNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.sendWaiting() }
        }.store(in: &events)
        GlobalNetworkMonitor.shared.$isOnline.removeDuplicates().filter { $0 }.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.sendWaiting() }
        }.store(in: &events)
    }

    // MARK: The file

    private func reload() {
        generation += 1
        askedJobs = []
        file = File()
        isLocked = false
        home = url?()
        if let home, FileManager.default.fileExists(atPath: home.path) {
            if let data = try? Data(contentsOf: home) {
                file = (try? JSONDecoder().decode(File.self, from: data)) ?? File()
            } else {
                isLocked = true
            }
        }
        isUnsure = !file.changes.isEmpty
        publish()
    }

    private func keep() {
        publish()
        guard let home, !isLocked, let data = try? JSONEncoder().encode(file) else { return }
        try? FileManager.default.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: home, options: [.atomic, .completeFileProtection])
    }

    private func publish() {
        var list = file.rows
        for index in list.indices {
            guard let day = file.appliedAt[list[index].job_id], let known = list[index].applied_at.flatMap(JobDate.parse), day < known else { continue }
            list[index].applied_at = day.ISO8601Format()
        }
        for change in file.changes {
            let index = list.firstIndex { $0.job_id == change.jobID }
            if change.isRemoved {
                if let index { list.remove(at: index) }
            } else if let index {
                list[index].apply(change)
            } else if var row = change.row {
                row.apply(change)
                list.insert(row, at: 0)
            }
        }
        if applications != list { applications = list }
        if savedAt != file.savedAt { savedAt = file.savedAt }
        let waits = Set(file.changes.filter { $0.hasWaited && !$0.isRefused }.map(\.jobID))
        if waiting != waits { waiting = waits }
        let refusals = Set(file.changes.filter(\.isRefused).map(\.jobID))
        if refused != refusals { refused = refusals }
    }

    // MARK: Changing

    /// Returns true when the change waits for the network. A "no" of the server is taken back and thrown.
    @discardableResult
    func change(_ jobID: String, shows row: APIClient.JobApplication? = nil, _ edit: (inout Change) -> Void) async throws -> Bool {
        let before = file.changes.first { $0.jobID == jobID }
        var change = before ?? Change(jobID: jobID)
        change.row = applications.first { $0.job_id == jobID } ?? row ?? change.row
        change.isRefused = false
        edit(&change)
        if change.status == nil, !change.isRemoved, change.row == nil { change.status = change.letter == nil ? "saved" : "prepared" }
        let wanted = change
        put(wanted)
        keep()
        let number = generation
        return try await inTurn {
            guard number == self.generation else { return false }
            do {
                try await self.send(jobID)
                return self.waiting.contains(jobID)
            } catch {
                guard number == self.generation else { throw error }
                // Changed once more in the meantime: that newer change is next in line and has an answer of its own.
                if self.file.changes.first(where: { $0.jobID == jobID }) == wanted {
                    self.file.changes.removeAll { $0.jobID == jobID }
                    if let before { self.file.changes.append(before) }
                    self.keep()
                }
                throw error
            }
        }
    }

    /// An application sent inside Sweezy. The server has the letter and the status already.
    func received(_ row: APIClient.JobApplication) {
        if let index = file.changes.firstIndex(where: { $0.jobID == row.job_id }) {
            file.changes[index].status = nil
            file.changes[index].channel = nil
            file.changes[index].letter = nil
            file.changes[index].isRemoved = false
            if file.changes[index].notes == nil { file.changes.remove(at: index) }
        }
        store(row)
        keep()
    }

    private func put(_ change: Change) {
        if let index = file.changes.firstIndex(where: { $0.jobID == change.jobID }) {
            file.changes[index] = change
        } else {
            file.changes.append(change)
        }
    }

    private func store(_ row: APIClient.JobApplication) {
        if let index = file.rows.firstIndex(where: { $0.job_id == row.job_id }) { file.rows[index] = row } else { file.rows.insert(row, at: 0) }
    }

    // MARK: Sending

    /// The list of the server, and after it everything that waits here.
    func refresh() async throws {
        let number = generation
        try await inTurn {
            guard number == self.generation else { return }
            try await self.askForRows()
            guard number == self.generation else { return }
            for id in self.file.changes.filter({ !$0.isRefused }).map(\.jobID) {
                do {
                    try await self.send(id)
                } catch {
                    guard number == self.generation else { return }
                    if Self.mayWorkLater(error) { break }
                    self.refuse(id)
                }
                guard number == self.generation else { return }
                // Still waiting: the network is gone again.
                if self.waiting.contains(id) { break }
            }
        }
        if url != nil, number == generation { Task { await fetchJobs() } }
    }

    /// Called at the start of the app, when it comes back and when the network does.
    func sendWaiting() {
        guard file.changes.contains(where: { !$0.isRefused }), !isSendingWaiting, AccountScopedStorage.currentAccountKey() != "guest" else { return }
        isSendingWaiting = true
        Task {
            try? await refresh()
            isSendingWaiting = false
        }
    }

    private func askForRows() async throws {
        let number = generation
        let rows = try await service.applications()
        guard number == generation else { return }
        file.rows = rows
        file.savedAt = Date()
        isUnsure = false
        let known = Set(rows.map(\.job_id) + file.changes.filter { !$0.isRemoved }.map(\.jobID))
        file.jobs = file.jobs.filter { known.contains($0.key) }
        file.appliedAt = file.appliedAt.filter { known.contains($0.key) }
        keep()
    }

    private func send(_ jobID: String) async throws {
        let number = generation
        do {
            if isUnsure { try await askForRows() }
            guard number == generation, let change = file.changes.first(where: { $0.jobID == jobID }), !change.isRefused else { return }
            let row = try await deliver(change)
            guard number == generation else { return }
            if let row {
                if change.hasWaited, let day = change.appliedAt { file.appliedAt[jobID] = day }
                store(row)
            } else {
                file.rows.removeAll { $0.job_id == jobID }
            }
            if file.changes.first(where: { $0.jobID == jobID }) == change { file.changes.removeAll { $0.jobID == jobID } }
            keep()
        } catch {
            guard number == generation, Self.waits(error) else {
                // The list here is older than the one of the server.
                if (error as NSError).code == 409 { isUnsure = true }
                throw error
            }
            isUnsure = true
            if let index = file.changes.firstIndex(where: { $0.jobID == jobID }) { file.changes[index].hasWaited = true }
            keep()
        }
    }

    /// Every call may be repeated without harm: the server writes the same values again. Nil: the row is gone.
    private func deliver(_ change: Change) async throws -> APIClient.JobApplication? {
        let number = generation
        let known = file.rows.first { $0.job_id == change.jobID }
        if change.tellsClosed {
            do { try await service.report(change.jobID, "closed") } catch where (error as NSError).code == 404 {}
            guard number == generation else { throw CancellationError() }
        }
        if change.isRemoved {
            try await service.delete(change.jobID)
            return nil
        }
        var steps = change.status.map { Self.steps(from: known?.status, to: $0) } ?? []
        if steps.isEmpty, known == nil || change.notes != nil || change.letter != nil || change.channel != nil { steps = [known?.status ?? "saved"] }
        var answer = known
        for (index, status) in steps.enumerated() {
            // The next request would be signed by whoever is here now.
            guard number == generation else { throw CancellationError() }
            let isLast = index == steps.count - 1
            answer = try await service.update(change.jobID, .init(
                status: status, notes: isLast ? change.notes : nil, coverLetter: isLast ? change.letter : nil, channel: isLast ? change.channel : nil
            ))
        }
        return answer
    }

    private func refuse(_ jobID: String) {
        guard let index = file.changes.firstIndex(where: { $0.jobID == jobID }) else { return }
        if file.changes[index].hasWords { file.changes[index].isRefused = true } else { file.changes.remove(at: index) }
        keep()
    }

    /// No network, or a session that has to be renewed first.
    private static func waits(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == NSURLErrorDomain || (error.domain == "API" && error.code == 401)
    }

    private static func mayWorkLater(_ error: Error) -> Bool {
        let error = error as NSError
        guard error.domain == "API" else { return true }
        return [401, 403, 408, 425, 429].contains(error.code) || error.code >= 500
    }

    /// One after the other, so that two quick taps cannot overtake each other on the way. A closed screen does not stop them.
    private func inTurn<Value: Sendable>(_ work: @escaping @MainActor () async throws -> Value) async throws -> Value {
        let before = line
        let task = Task { @MainActor in
            await before?.value
            return try await work()
        }
        line = Task { _ = await task.result }
        return try await task.value
    }

    // MARK: Statuses

    /// The ways the server knows. A new row starts as saved or prepared.
    private nonisolated static let next = [
        "saved": ["prepared", "applied", "withdrawn"], "prepared": ["saved", "applied", "withdrawn"], "applied": ["interview", "rejected", "withdrawn"],
        "interview": ["offer", "rejected", "withdrawn"], "offer": ["withdrawn"], "rejected": ["saved"], "withdrawn": ["saved"]
    ]

    /// The shortest way. Empty when nothing is left to do, or when the server is further already: then its status stays.
    nonisolated static func steps(from: String?, to: String) -> [String] {
        guard from != to else { return [] }
        var ways = (from.map { next[$0] ?? [] } ?? ["prepared", "saved"]).map { [$0] }
        var seen = Set(ways.compactMap(\.last))
        while !ways.isEmpty {
            if let way = ways.first(where: { $0.last == to }) { return way }
            ways = ways.flatMap { way -> [[String]] in
                // Nobody withdraws only to come back to an earlier step.
                guard let last = way.last, !["withdrawn", "rejected"].contains(last) else { return [] }
                return (next[last] ?? []).filter { seen.insert($0).inserted }.map { way + [$0] }
            }
        }
        return []
    }

    // MARK: The vacancies

    func job(_ id: String) -> APIClient.JobItem? { file.jobs[id] }

    /// Only for vacancies on the list. The full text is not replaced by the short one of a search.
    func keep(_ job: APIClient.JobItem) {
        guard !job.url.isEmpty, applications.contains(where: { $0.job_id == job.id }), file.jobs[job.id] != job else { return }
        if let known = file.jobs[job.id], known.description?.isEmpty == false, job.description?.isEmpty != false { return }
        file.jobs[job.id] = job
        keep()
    }

    /// The ones still needed, a few at a time, so that they open without a network as well.
    private func fetchJobs() async {
        let number = generation
        let missing = applications.filter { row in
            !["rejected", "withdrawn"].contains(row.status) && !["closed", "expired"].contains(row.job_status ?? "")
                && file.jobs[row.job_id]?.description?.isEmpty != false && !askedJobs.contains(row.job_id)
        }
        for row in missing.prefix(8) {
            askedJobs.insert(row.job_id)
            guard let job = try? await service.job(row.job_id) else { continue }
            guard number == generation else { return }
            keep(job)
        }
    }
}

private extension APIClient.JobApplication {
    mutating func apply(_ change: MyJobsBook.Change) {
        if let wanted = change.status, wanted != status, !MyJobsBook.steps(from: status, to: wanted).isEmpty { status = wanted }
        if let notes = change.notes { self.notes = notes }
        // A letter that was sent inside Sweezy is what the company reads, so it stays.
        if let letter = change.letter, !(isSent && channel == "in_app") { cover_letter = letter }
        if let channel = change.channel { self.channel = channel }
        if isSent, applied_at == nil, let day = change.appliedAt { applied_at = day.ISO8601Format() }
    }
}
