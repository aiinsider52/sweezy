import XCTest
@testable import sweezy

@MainActor
final class CVDraftTests: XCTestCase {
    private let email = "cv-unit-test@example.com"

    override func setUp() async throws { clean() }
    override func tearDown() async throws { clean() }

    private func clean() {
        for key in ["cv_saved_data_\(email)", "cv_german_\(email)"] { ProtectedLocalStore.remove(key) }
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
