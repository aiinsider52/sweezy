import XCTest
@testable import sweezy

@MainActor
final class CVDraftTests: XCTestCase {
    private let email = "cv-unit-test@example.com"

    override func setUp() async throws { clean() }
    override func tearDown() async throws { clean() }

    private func clean() {
        for owner in [email, "guest"] {
            for key in ["cv_saved_data_\(owner)", "cv_german_\(owner)"] { ProtectedLocalStore.remove(key) }
            try? FileManager.default.removeItem(at: photoFile(owner))
        }
    }

    private func photoFile(_ owner: String) -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("CVPhotos/\(owner == "guest" ? owner : "cv_unit_test_example_com").jpg")
    }

    private func opened(_ email: String) -> CVDraft {
        let draft = CVDraft()
        draft.load(email: email, name: "")
        return draft
    }

    private func write(title: String, email: String) {
        let draft = opened(email)
        draft.resume.personal.title = title
        draft.save()
    }

    func testNewCVStartsWithTheAccountAndIsNotSavedUntilSomethingIsTyped() {
        let draft = CVDraft()
        draft.load(email: email, name: "Olena Kovalenko")
        XCTAssertEqual(draft.resume.personal.fullName, "Olena Kovalenko")
        XCTAssertEqual(draft.resume.personal.email, email)
        draft.save()
        XCTAssertNil(ProtectedLocalStore.data(for: "cv_saved_data_\(email)"))

        draft.resume.personal.title = "Koch"
        draft.save()
        let again = CVDraft()
        again.load(email: email, name: "")
        XCTAssertEqual(again.resume, draft.resume)
    }

    func testAChangeThatIsTakenBackIsSavedToo() {
        write(title: "Koch", email: email)
        let draft = opened(email)
        let own = draft.resume

        draft.resume.personal.summary = "AI"
        draft.put(CVExperience(role: "Fahrer"))
        draft.save()
        XCTAssertEqual(opened(email).resume, draft.resume)

        draft.resume = own
        draft.save()
        XCTAssertEqual(opened(email).resume, own)
    }

    func testSigningInWhileWritingTakesTheCVAlong() throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 50)).image { $0.fill(CGRect(x: 0, y: 0, width: 40, height: 50)) }
        try FileManager.default.createDirectory(at: photoFile("guest").deletingLastPathComponent(), withIntermediateDirectories: true)
        try XCTUnwrap(picture.jpegData(compressionQuality: 0.9)).write(to: photoFile("guest"))
        let draft = opened("")
        XCTAssertNotNil(draft.photo)
        draft.resume.personal.title = "Кухар"
        var german = draft.resume
        german.personal.title = "Koch"
        XCTAssertTrue(draft.keep(german: german, of: draft.resume))

        draft.signIn(email: email, name: "Olena Kovalenko")
        XCTAssertNil(draft.other)
        XCTAssertTrue(draft.isOfAccount)
        XCTAssertEqual(draft.resume.personal.title, "Кухар")
        XCTAssertTrue(draft.isTranslated)
        XCTAssertNotNil(draft.photo)

        let again = opened(email)
        XCTAssertEqual(again.resume, draft.resume)
        XCTAssertTrue(again.isTranslated)
        XCTAssertNotNil(again.photo)
        XCTAssertNil(ProtectedLocalStore.data(for: "cv_saved_data_guest"))
        XCTAssertNil(ProtectedLocalStore.data(for: "cv_german_guest"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: photoFile("guest").path))
    }

    func testSigningInBeforeTheFirstWordOpensTheCVOfTheAccount() {
        write(title: "Koch", email: email)
        let draft = opened("")
        draft.signIn(email: email, name: "")
        XCTAssertNil(draft.other)
        XCTAssertEqual(draft.resume.personal.title, "Koch")
    }

    func testTwoCVsAreBothKeptUntilThePersonDecides() {
        write(title: "Koch", email: email)
        let draft = opened("")
        draft.resume.personal.title = "Fahrer"
        draft.signIn(email: email, name: "")
        XCTAssertNotNil(draft.other)
        XCTAssertEqual(draft.resume.personal.title, "Fahrer", "what is being written stays on the screen")

        let later = opened(email)
        XCTAssertNotNil(later.other, "without an answer the question comes back")
        XCTAssertEqual(later.resume.personal.title, "Koch")
        later.showOther()
        XCTAssertEqual(later.resume.personal.title, "Fahrer")
        XCTAssertFalse(later.isOfAccount)
        later.resume.personal.location = "Zürich"
        later.showOther()
        XCTAssertEqual(later.resume.personal.title, "Koch")
        later.showOther()
        XCTAssertEqual(later.resume.personal.location, "Zürich")

        later.keepShown()
        XCTAssertNil(later.other)
        XCTAssertTrue(later.isOfAccount)
        let again = opened(email)
        XCTAssertNil(again.other)
        XCTAssertEqual(again.resume, later.resume)
        XCTAssertNil(ProtectedLocalStore.data(for: "cv_saved_data_guest"))
    }

    func testKeepingTheCVOfTheAccountDeletesTheOther() {
        write(title: "Koch", email: "")
        XCTAssertEqual(opened(email).resume.personal.title, "Koch", "an account without a CV takes the one of the guest")
        XCTAssertNil(ProtectedLocalStore.data(for: "cv_saved_data_guest"))
        write(title: "Fahrer", email: "")

        let draft = opened(email)
        XCTAssertNotNil(draft.other)
        draft.keepShown()
        XCTAssertNil(ProtectedLocalStore.data(for: "cv_saved_data_guest"))
        XCTAssertEqual(opened(email).resume.personal.title, "Koch")
    }

    func testACVWithNothingInItAsksNothing() {
        write(title: "Koch", email: email)
        write(title: "Fahrer", email: "")
        write(title: "", email: "")
        let draft = opened(email)
        XCTAssertNil(draft.other)
        XCTAssertEqual(draft.resume.personal.title, "Koch")
    }

    func testBetterWordingReachesAJobWhoseSheetIsClosed() {
        let draft = opened(email)
        var job = CVExperience(role: "Koch", achievements: "Gekocht")
        draft.put(job)
        XCTAssertTrue(draft.improve(job, to: "Für 80 Gäste gekocht"))
        XCTAssertEqual(draft.resume.experience.map(\.achievements), ["Für 80 Gäste gekocht"])

        XCTAssertFalse(draft.improve(job, to: "Zu spät"), "the text has changed since")
        job.achievements = "Neu"
        draft.resume.experience = []
        XCTAssertFalse(draft.improve(job, to: "Zu spät"), "the job is gone")
        XCTAssertTrue(draft.resume.experience.isEmpty)
    }

    func testForwardingAddressIsNotPutOnTheCV() {
        let draft = CVDraft()
        draft.load(email: "abc123@privaterelay.appleid.com", name: "")
        XCTAssertEqual(draft.resume.personal.email, "")
    }

    func testEmptyRowsOfEarlierVersionsDisappear() throws {
        var old = CVResume.empty
        old.personal.title = "Koch"
        old.experience = [CVExperience(), CVExperience(role: "Koch", company: "Adler", period: "літо 2021")]
        old.education = [CVEducation()]
        try ProtectedLocalStore.write(JSONEncoder().encode(old), for: "cv_saved_data_\(email)")
        let draft = CVDraft()
        draft.load(email: email, name: "")
        XCTAssertEqual(draft.resume.experience.map(\.role), ["Koch"])
        XCTAssertEqual(draft.resume.experience[0].period, "літо 2021")
        XCTAssertTrue(draft.resume.education.isEmpty)
    }

    func testJobsAreSortedOnlyWhenEveryDateCanBeRead() {
        let draft = CVDraft()
        draft.load(email: email, name: "")
        draft.put(CVExperience(role: "B", period: "03.2022 – дотепер"))
        draft.put(CVExperience(role: "A", period: "2015 – 2018"))
        XCTAssertEqual(draft.resume.experience.map(\.role), ["B", "A"])
        draft.put(CVExperience(role: "C", period: "колись"))
        XCTAssertEqual(draft.resume.experience.map(\.role), ["C", "B", "A"])
        draft.put(CVExperience())
        XCTAssertEqual(draft.resume.experience.count, 3)
    }

    func testTranslationComesBackAndEndsWithTheNextChange() {
        let draft = CVDraft()
        draft.load(email: email, name: "")
        draft.resume.personal.title = "Кухар"
        var german = draft.resume
        german.personal.title = "Koch"
        XCTAssertTrue(draft.keep(german: german, of: draft.resume))
        XCTAssertEqual(draft.document(in: .german).personal.title, "Koch")
        XCTAssertEqual(draft.document(in: .ukrainian).personal.title, "Кухар")
        draft.save()

        let again = CVDraft()
        again.load(email: email, name: "")
        XCTAssertTrue(again.isTranslated)
        let source = again.resume
        again.resume.personal.title = "Шеф-кухар"
        XCTAssertFalse(again.isTranslated)
        XCTAssertEqual(again.document(in: .german).personal.title, "Шеф-кухар")
        XCTAssertFalse(again.keep(german: german, of: source), "a translation of an older text is refused")
    }

    func testProfileDraftRepeatsFactsOnly() throws {
        var resume = CVResume.empty
        XCTAssertNil(CVProfileDraft.text(from: resume))
        resume.personal.title = "Кухар"
        resume.experience = [CVExperience(role: "Кухар", company: "Adler", period: "01.2021 – 12.2025")]
        resume.skills = ["HACCP"]
        resume.languages = [CVLanguage(name: "Німецька", level: "B1"), CVLanguage(name: "Без рівня", level: "")]
        XCTAssertEqual(CVProfileDraft.text(from: resume, language: .uk), "Кухар, 5 років досвіду, зокрема в Adler. Сильні сторони: HACCP. Мови: Німецька (B1).")
        XCTAssertEqual(CVProfileDraft.text(from: resume, language: .de), "Кухар mit 5 Jahren Berufserfahrung, unter anderem bei Adler. Stärken: HACCP. Sprachen: Німецька (B1).")
        resume.experience = []
        resume.skills = []
        resume.languages = []
        XCTAssertEqual(CVProfileDraft.text(from: resume, language: .en), "Кухар.")
        XCTAssertEqual([1, 2, 5, 11, 21, 22, 112].map(CVProfileDraft.yearWord), ["рік", "роки", "років", "років", "рік", "роки", "років"])
    }

    func testPhotoIsCutAroundTheFaceAndStaysInsideThePicture() {
        for (size, face) in [
            (CGSize(width: 3000, height: 2000), CGRect(x: 1400, y: 500, width: 300, height: 300)),
            (CGSize(width: 1000, height: 2000), CGRect(x: 10, y: 20, width: 400, height: 400)),
            (CGSize(width: 500, height: 500), CGRect(x: 0, y: 0, width: 500, height: 500)),
            (CGSize(width: 1200, height: 1600), nil)
        ] as [(CGSize, CGRect?)] {
            let frame = CVPhoto.frame(in: size, face: face)
            XCTAssertTrue(CGRect(origin: .zero, size: size).contains(frame), "\(size)")
            XCTAssertEqual(frame.height / frame.width, 1.25, accuracy: 0.02)
        }
        let centred = CVPhoto.frame(in: CGSize(width: 3000, height: 2000), face: CGRect(x: 1400, y: 500, width: 300, height: 300))
        XCTAssertEqual(centred.midX, 1550, accuracy: 2)
    }
}
