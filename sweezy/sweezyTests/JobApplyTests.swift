import MessageUI
import PDFKit
import XCTest
@testable import sweezy

/// The way of an application: what leaves the phone, and what the app may say about it.
@MainActor
final class JobApplyTests: XCTestCase {
    private func model(_ job: APIClient.JobItem, _ service: JobsService = JobSamples.service()) -> JobApplyModel {
        JobApplyModel(store: JobSamples.store(service), job: job)
    }

    private func words(of url: URL) throws -> String { try XCTUnwrap(PDFDocument(url: url)?.string) }

    // MARK: Gaps in the letter

    func testGapsAreFoundLikeOnTheServer() {
        XCTAssertEqual(JobLetter.missing(in: "Ab [Datum] in [Ort], ab [Datum]"), ["Datum", "Ort"])
        for text in ["", "Ich habe [x] gewählt", "Array[]", "[\nDatum]", "[\(String(repeating: "a", count: 81))]"] { XCTAssertTrue(JobLetter.missing(in: text).isEmpty, text) }
    }

    func testKnownPlacesAreFilledOnThePhone() {
        var person = CVPersonal()
        person.fullName = "Oksana Muster"
        person.phone = "+41 79 000 00 00"
        person.email = "oksana@example.com"
        let text = """
        [Vorname Nachname]
        [Adresse]
        [Telefonnummer] · [E-Mail]

        [Firmenname]
        [Adresse der Firma]

        [Ort], [Datum]

        Sehr geehrte/r Frau/Herr [Name der Ansprechperson]

        Ich bin ab [Eintrittsdatum] verfügbar.
        """
        let day = Date(timeIntervalSince1970: 1_798_300_000)
        let result = JobLetter.fill(text, person: person, company: "Hotel Musterhof", date: day, language: "de")
        XCTAssertTrue(result.hasPrefix("Oksana Muster\n+41 79 000 00 00 · oksana@example.com"), result)
        XCTAssertTrue(result.contains("\nHotel Musterhof\n"))
        XCTAssertTrue(result.contains(JobLetter.day(day, "de")))
        XCTAssertTrue(result.contains("Sehr geehrte Damen und Herren"))
        XCTAssertFalse(result.contains("Ansprechperson"))
        XCTAssertEqual(JobLetter.missing(in: result), ["Eintrittsdatum"], "Only the person knows this")
    }

    func testALetterWithAGapNeverLeavesThePhone() async {
        var isSent = false
        var service = JobSamples.service()
        let apply = service.apply
        service.apply = { isSent = true; return try await apply($0, $1) }
        let model = model(JobSamples.kitchen, service)
        await model.write()
        XCTAssertEqual(model.gaps, ["frühestmögliches Eintrittsdatum"])
        model.hasConsent = true
        XCTAssertNotNil(model.obstacle)
        XCTAssertFalse(model.isFormReady)
        await model.send(design: CVDesign())
        XCTAssertFalse(isSent)
        XCTAssertNil(model.done)

        model.letter = model.letter.replacingOccurrences(of: "[frühestmögliches Eintrittsdatum]", with: "sofort")
        XCTAssertNil(model.obstacle)
        await model.send(design: CVDesign())
        XCTAssertTrue(isSent)
        XCTAssertEqual(model.done, .sent)
    }

    func testRemarksAboutPermitsAreLeftOut() async {
        let model = model(JobSamples.kitchen)
        await model.write()
        XCTAssertEqual(model.advice.map(\.title), ["Німецька B1"])
    }

    // MARK: Sending inside Sweezy

    func testNothingIsSentWithoutConsentAndItsVersion() async throws {
        var forms: [APIClient.JobApplyForm] = []
        var service = JobSamples.service()
        let apply = service.apply
        service.apply = { forms.append($1); return try await apply($0, $1) }
        let model = model(JobSamples.kitchen, service)
        XCTAssertFalse(model.isFormReady)
        await model.send(design: CVDesign())
        XCTAssertTrue(forms.isEmpty)
        model.hasConsent = true
        await model.send(design: CVDesign())
        let form = try XCTUnwrap(forms.first)
        XCTAssertEqual(form.consentVersion, "2026-12", "The version comes from the server")
        XCTAssertEqual(form.name, "Oksana Muster")
        XCTAssertEqual(form.email, "oksana@example.com")
        XCTAssertEqual(form.letter, "")
        XCTAssertTrue(form.resume.starts(with: Data("%PDF".utf8)))
        XCTAssertLessThan(form.resume.count, 3_000_000)
        XCTAssertEqual(model.store.application(for: JobSamples.kitchen.id)?.channel, "in_app")
    }

    func testAnErrorKeepsTheForm() async {
        var service = JobSamples.service()
        service.apply = { _, _ in throw NSError(domain: "API", code: 429, userInfo: [NSLocalizedDescriptionKey: "limit"]) }
        let model = model(JobSamples.kitchen, service)
        model.hasConsent = true
        await model.send(design: CVDesign())
        XCTAssertNil(model.done)
        XCTAssertEqual(model.sendProblem, "limit")
        XCTAssertTrue(model.isFormReady)
    }

    func testNoConsentTextMeansNoSending() async {
        var isSent = false
        var service = JobSamples.service()
        service.catalog = { throw URLError(.timedOut) }
        service.apply = { _, _ in isSent = true; throw URLError(.timedOut) }
        let model = model(JobSamples.kitchen, service)
        model.hasConsent = true
        await model.send(design: CVDesign())
        XCTAssertFalse(isSent)
        XCTAssertNotNil(model.sendProblem)
    }

    // MARK: Mail and pages

    func testWhatMailReports() async {
        XCTAssertEqual(JobMailAnswer(.sent), .handedOver)
        XCTAssertEqual(JobMailAnswer(.saved), .draft)
        XCTAssertEqual(JobMailAnswer(.cancelled), .nothing)
        XCTAssertEqual(JobMailAnswer(.failed), .failed)

        for (answer, status) in [(JobMailAnswer.draft, String?.none), (.nothing, nil), (.failed, nil), (.handedOver, "applied")] {
            let model = model(JobSamples.hotel)
            await model.mailClosed(answer)
            XCTAssertEqual(model.store.application(for: JobSamples.hotel.id)?.status, status, "\(answer)")
            XCTAssertEqual(model.done, answer == .handedOver ? .handedToMail : nil)
        }
    }

    func testAPageLeavesOnlyAQuestion() {
        let model = model(JobSamples.warehouse)
        model.leaves(by: model.way.channel)
        XCTAssertEqual(model.store.pendingOutside?.channel, "form")
        XCTAssertNil(model.done)
        XCTAssertNil(model.store.application(for: JobSamples.warehouse.id))
    }

    func testMailWordsHaveNoGaps() async {
        let model = model(JobSamples.hotel)
        XCTAssertTrue(model.mail.subject.contains(JobSamples.hotel.title))
        XCTAssertTrue(model.mail.body.contains("Oksana Muster"))
        for language in JobLetter.languages {
            let mail = JobLetter.mail(person: model.resume.personal, jobTitle: "Koch", hasLetter: true, language: language)
            XCTAssertTrue(JobLetter.gaps(in: mail.subject + mail.body).isEmpty)
            XCTAssertTrue(mail.subject.contains("Koch"))
        }
    }

    // MARK: Files

    func testTheProfileForOneVacancyDoesNotChangeTheCV() async throws {
        let model = model(JobSamples.kitchen)
        let stored = model.store.draft.resume
        await model.write()
        let profile = try XCTUnwrap(model.kit?.cvSummary)
        XCTAssertFalse(model.usesProfile, "Used only when the person says so")
        XCTAssertNotEqual(model.resume.personal.summary, profile)
        model.usesProfile = true
        model.letter = ""
        let files = try model.makeFiles(design: CVDesign())
        XCTAssertTrue(try words(of: files.cv).filter { !$0.isWhitespace }.contains("Vorbereitung"))
        XCTAssertNil(files.letter)
        XCTAssertEqual(model.store.draft.resume, stored)
        model.removeFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.cv.path))
    }

    func testTheLetterFileHasHeadAndSignatureOnce() throws {
        let model = model(JobSamples.hotel)
        model.language = "de"
        model.letter = "Die Arbeit im Hotel gefällt mir."
        let files = try model.makeFiles(design: CVDesign())
        defer { model.removeFiles() }
        let text = try words(of: XCTUnwrap(files.letter))
        for part in ["Oksana Muster", "Hotel Musterhof", "Sehr geehrte Damen und Herren", "Die Arbeit im Hotel", "+41 79 000 00 00"] { XCTAssertTrue(text.contains(part), part) }
        let full = JobLetter.page(text, person: model.resume.personal, jobTitle: "x", company: "y", language: "de")
        XCTAssertEqual(full, text.trimmingCharacters(in: .whitespacesAndNewlines), "A finished letter is not framed twice")
        XCTAssertTrue(files.letter?.lastPathComponent.hasPrefix("Oksana_Muster_") == true)
    }

    func testTheLetterIsKeptWhenLeaving() async {
        let model = model(JobSamples.hotel)
        await model.store.startApplication(for: JobSamples.hotel)
        model.letter = "Guten Tag"
        await model.keepLetter()
        XCTAssertEqual(model.store.application(for: JobSamples.hotel.id)?.cover_letter, "Guten Tag")
        XCTAssertEqual(JobApplyModel(store: model.store, job: JobSamples.hotel).letter, "Guten Tag")
    }

    // MARK: Afterwards

    func testOneNextStep() {
        func step(_ status: String, days: Double = 0, job: String = "active") -> MyJobStep? { MyJobStep(JobSamples.application(JobSamples.hotel, status, days: days, jobStatus: job)) }
        XCTAssertEqual(step("saved"), .apply)
        XCTAssertNil(step("prepared", job: "closed"))
        XCTAssertNil(step("applied", days: 9))
        XCTAssertEqual(step("applied", days: 11), .ask)
        XCTAssertNil(step("applied", days: 11, job: "closed"))
        XCTAssertEqual(step("interview"), .practise)
        XCTAssertNil(step("offer"))
        XCTAssertNil(step("rejected"))
    }

    func testStatusMenuOffersOnlyWhatTheServerTakes() {
        let allowed = ["saved": ["prepared", "applied", "withdrawn"], "prepared": ["saved", "applied", "withdrawn"], "applied": ["interview", "rejected", "withdrawn"],
                       "interview": ["offer", "rejected", "withdrawn"], "offer": ["withdrawn"], "rejected": ["saved"], "withdrawn": ["saved"]]
        for (status, next) in allowed {
            XCTAssertTrue(Set(JobSamples.application(JobSamples.hotel, status).nextStatuses).isSubset(of: next), status)
        }
    }

    // MARK: Employers

    func testWhatAnEmployerSends() {
        var draft = JobVacancyDraft(canton: "ZH")
        draft.title = " Koch "
        draft.place = "Zürich"
        XCTAssertTrue(draft.isWhereReady)
        draft.payFrom = "5'000"
        draft.payTo = "4 500"
        XCTAssertFalse(draft.isPayReady)
        draft.payTo = "5 500"
        XCTAssertTrue(draft.isPayReady)
        draft.text = "Wir suchen eine Person für unsere Küche."
        draft.german = "B1"
        draft.page = "example.ch/jobs"
        XCTAssertTrue(draft.isTextReady)
        let payload = draft.payload(country: "CH")
        XCTAssertEqual(payload.title, "Koch")
        XCTAssertEqual(payload.salary_min, 5_000)
        XCTAssertEqual(payload.salary_period, "month")
        XCTAssertNil(payload.workload_min)
        XCTAssertTrue(payload.description.hasSuffix("Deutsch: mindestens B1"))
        XCTAssertEqual(payload.apply_url, "https://example.ch/jobs")
        draft.payFrom = ""
        draft.payTo = ""
        XCTAssertNil(draft.payload(country: "CH").salary_period)
        draft.page = "kein Link"
        XCTAssertFalse(draft.isTextReady)
    }

    // MARK: Words

    func testTheThreeLanguagesHaveTheSameJobWords() throws {
        var tables: [String: [String: String]] = [:]
        for code in ["uk", "en", "de"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: code))
            tables[code] = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
        }
        let ukrainian = tables["uk"]?.filter { $0.key.hasPrefix("jobs.") } ?? [:]
        XCTAssertGreaterThan(ukrainian.count, 300)
        func marks(_ text: String) -> [String] { text.matches(of: #/%(?:\d+\$)?[@d%]/#).map { String($0.output) }.sorted() }
        for (key, text) in ukrainian {
            for code in ["en", "de"] {
                let other = try XCTUnwrap(tables[code]?[key], "\(key) in \(code)")
                XCTAssertEqual(marks(text), marks(other), "\(key) in \(code)")
                XCTAssertFalse(other.contains("—") || other.contains(" – "), key)
            }
            if key.hasPrefix("jobs.apply") || key.hasPrefix("jobs.mine") || key.hasPrefix("jobs.fit") { XCTAssertFalse(tables["de"]?[key]?.contains("ß") ?? false, key) }
        }
    }
}
