import XCTest
@testable import sweezy

/// Changes made without a network: they show at once, survive a restart and reach the server once.
@MainActor
final class MyJobsBookTests: XCTestCase {
    /// Behaves like the server, and can lose the connection before or after it has done its work.
    private final class Server {
        var rows: [APIClient.JobApplication] = []
        var isOffline = false
        var losesAnswers = false
        var refusal: Int?
        var sent: [APIClient.JobApplicationChange] = []
        var deleted: [String] = []
        var reports: [String] = []

        var service: JobsService {
            var service = JobSamples.service()
            service.applications = { try self.check(); return self.rows }
            service.update = { id, change in
                try self.check()
                if let refusal = self.refusal { throw NSError(domain: "API", code: refusal) }
                self.sent.append(change)
                var row = self.rows.first { $0.job_id == id } ?? .init(id: "row-\(id)", job_id: id, job_title: "Lager", status: change.status)
                if change.status == "applied", row.applied_at == nil { row.applied_at = Date().ISO8601Format() }
                row.status = change.status
                row.notes = change.notes ?? row.notes
                row.cover_letter = change.coverLetter ?? row.cover_letter
                row.channel = change.channel ?? row.channel
                self.rows.removeAll { $0.job_id == id }
                self.rows.insert(row, at: 0)
                if self.losesAnswers { throw URLError(.networkConnectionLost) }
                return row
            }
            service.delete = { id in
                try self.check()
                self.deleted.append(id)
                self.rows.removeAll { $0.job_id == id }
            }
            service.report = { _, reason in try self.check(); self.reports.append(reason) }
            return service
        }

        private func check() throws { if isOffline { throw URLError(.notConnectedToInternet) } }
    }

    private var url: URL!
    private let job = JobSamples.warehouse

    override func setUp() async throws { url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json") }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: url) }

    private func book(_ server: Server) -> MyJobsBook {
        let url = url!
        return MyJobsBook(service: server.service, url: { url })
    }

    func testChangesWithoutANetworkSurviveARestartAndAreSentOnce() async throws {
        let server = Server()
        server.rows = [JobSamples.application(job, "saved")]
        let first = book(server)
        try await first.refresh()
        first.keep(job)
        server.isOffline = true
        let waits = try await first.change(job.id) { $0.notes = "Запитати про зміни" }
        XCTAssertTrue(waits)
        try await first.change(job.id) { $0.notes = "Подзвонити в понеділок" }
        try await first.change(job.id) { $0.letter = "Guten Tag" }

        let next = book(server)
        XCTAssertEqual(next.applications.first?.notes, "Подзвонити в понеділок")
        XCTAssertEqual(next.applications.first?.cover_letter, "Guten Tag")
        XCTAssertEqual(next.waiting, [job.id])
        XCTAssertNotNil(next.savedAt)
        XCTAssertEqual(next.job(job.id), job, "The vacancy opens without a network too")

        server.isOffline = false
        try await next.refresh()
        XCTAssertEqual(server.sent, [.init(status: "saved", notes: "Подзвонити в понеділок", coverLetter: "Guten Tag")])
        XCTAssertTrue(next.waiting.isEmpty)
        try await next.refresh()
        XCTAssertEqual(server.sent.count, 1)
    }

    func testAnAnswerLostOnTheWayDoesNotRepeatTheSteps() async throws {
        let server = Server()
        server.losesAnswers = true
        let book = book(server)
        try await book.change(job.id, shows: JobSamples.application(job, "saved")) { $0.set("applied", channel: "form") }
        XCTAssertEqual(server.rows.map(\.status), ["prepared"], "The first step arrived, its answer did not")
        XCTAssertEqual(book.applications.map(\.status), ["applied"])
        server.losesAnswers = false
        try await book.refresh()
        XCTAssertEqual(server.sent.map(\.status), ["prepared", "applied"])
        XCTAssertEqual(book.applications.count, 1)
        XCTAssertEqual(book.applications.first?.channel, "form")
    }

    func testSavedAndRemovedWithoutANetworkLeavesNothing() async throws {
        let server = Server()
        server.isOffline = true
        let book = book(server)
        try await book.change(job.id, shows: JobSamples.application(job, "saved")) { $0.set("saved") }
        XCTAssertEqual(book.applications.count, 1)
        try await book.change(job.id) { $0.remove() }
        XCTAssertTrue(book.applications.isEmpty)
        server.isOffline = false
        try await book.refresh()
        XCTAssertTrue(server.sent.isEmpty)
        XCTAssertTrue(server.rows.isEmpty)
    }

    func testTheDayOfTheApplicationIsTheRealOne() async throws {
        let server = Server()
        server.isOffline = true
        let book = book(server)
        let day = Date().addingTimeInterval(-3 * 86_400)
        try await book.change(job.id, shows: JobSamples.application(job, "saved")) { $0.set("applied"); $0.appliedAt = day }
        server.isOffline = false
        try await book.refresh()
        let shown = try XCTUnwrap(book.applications.first?.applied_at.flatMap(JobDate.parse))
        XCTAssertEqual(shown.timeIntervalSince(day), 0, accuracy: 1)
    }

    func testWordsAreKeptWhenTheServerRefusesForGood() async throws {
        let server = Server()
        server.isOffline = true
        let first = book(server)
        try await first.change(job.id, shows: JobSamples.application(job, "saved")) { $0.set("prepared"); $0.letter = "Guten Tag" }
        server.isOffline = false
        server.refusal = 404
        try await first.refresh()
        XCTAssertEqual(first.refused, [job.id])
        XCTAssertEqual(book(server).applications.first?.cover_letter, "Guten Tag")
        server.refusal = 500
        try await first.refresh()
        XCTAssertEqual(first.refused, [job.id], "Not sent again and again")
    }

    func testAServerInTroubleIsAskedAgainLater() async throws {
        let server = Server()
        server.isOffline = true
        let book = book(server)
        try await book.change(job.id, shows: JobSamples.application(job, "saved")) { $0.set("saved") }
        server.isOffline = false
        server.refusal = 503
        try await book.refresh()
        XCTAssertEqual(book.waiting, [job.id])
        server.refusal = nil
        try await book.refresh()
        XCTAssertEqual(server.rows.map(\.status), ["saved"])
    }

    func testANoOfTheServerIsTakenBack() async throws {
        let server = Server()
        server.rows = [JobSamples.application(job, "saved")]
        let book = book(server)
        try await book.refresh()
        server.refusal = 422
        do {
            try await book.change(job.id) { $0.notes = "x" }
            XCTFail("The server said no")
        } catch {
            XCTAssertNil(book.applications.first?.notes)
        }
    }

    func testTheShortestWay() {
        XCTAssertEqual(MyJobsBook.steps(from: nil, to: "saved"), ["saved"])
        XCTAssertEqual(MyJobsBook.steps(from: nil, to: "applied"), ["prepared", "applied"])
        XCTAssertEqual(MyJobsBook.steps(from: "withdrawn", to: "prepared"), ["saved", "prepared"])
        XCTAssertEqual(MyJobsBook.steps(from: "saved", to: "interview"), ["applied", "interview"])
        XCTAssertEqual(MyJobsBook.steps(from: "applied", to: "prepared"), [], "The server is further")
        XCTAssertEqual(MyJobsBook.steps(from: "applied", to: "applied"), [])
    }
}
