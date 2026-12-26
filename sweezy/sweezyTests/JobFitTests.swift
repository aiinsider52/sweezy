import XCTest
@testable import sweezy

/// The comparison of a CV and a vacancy: every criterion on its own, and the limits that keep the number honest.
@MainActor
final class JobFitTests: XCTestCase {
    private func requirement(_ code: String, kind: String? = nil, wish: Bool? = nil, group: Int? = nil) -> APIClient.JobRequirement {
        let known = JobCatalog.bundled.requirements[code]
        return .init(code: code, kind: kind ?? known?.kind ?? "skill", uk: known?.uk ?? code, en: known?.en ?? code, de: known?.de ?? code, words: nil, wish: wish, group: group)
    }

    private func job(german: String? = nil, stated: Bool = true, requirements: [APIClient.JobRequirement] = [], noExperience: Bool? = nil, permits: [String]? = nil,
                     occupation: String? = nil, degree: Bool? = nil) -> APIClient.JobItem {
        APIClient.JobItem(id: "job", title: "Küchenhilfe", permit_requirements: permits, no_experience_required: noExperience, degree_required: degree, occupation: occupation,
                          german_level: german, german_level_stated: german == nil ? nil : stated, requirements: requirements)
    }

    private func cv(german: String? = nil, skills: [String] = [], title: String = "", works: Bool = false, school: Bool = false, languages: [CVLanguage] = []) -> CVResume {
        var cv = CVResume.empty
        cv.personal.title = title
        cv.skills = skills
        cv.languages = languages + (german.map { [CVLanguage(name: "Deutsch", level: $0)] } ?? [])
        if works { cv.experience = [CVExperience(role: "Küchenhilfe", company: "Beispiel", period: "03.2019 – 02.2022", location: "", achievements: "")] }
        if school { cv.education = [CVEducation(school: "Schule", degree: "Koch", period: "2015 – 2018")] }
        return cv
    }

    private func fit(_ job: APIClient.JobItem, _ cv: CVResume, residence: String? = nil, catalog: JobCatalog = .bundled) -> JobFit {
        JobFit.check(job, .init(resume: cv, residence: residence, catalog: catalog))
    }

    private func state(_ fit: JobFit, _ id: String) -> JobFit.State? { fit.rows.first { $0.id == id }?.state }

    private var scoredCatalog: JobCatalog {
        get throws {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "job_catalog", withExtension: "json"))
            var file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            file["occupation_scored"] = true
            return try XCTUnwrap(JobCatalog(server: JSONSerialization.data(withJSONObject: file)))
        }
    }

    func testGermanLevel() {
        for (asked, own, expected) in [("a2", "B1", JobFit.State.yes), ("b1", "B1", .yes), ("b1", "A2", .almost), ("b2", "A2", .missing), ("c1", "C1", .yes)] {
            XCTAssertEqual(state(fit(job(german: asked), cv(german: own)), "german"), expected, "\(asked) and \(own)")
        }
        XCTAssertEqual(state(fit(job(german: "none"), cv()), "german"), .yes)
        XCTAssertEqual(state(fit(job(), cv(german: "B1")), "german"), .unknown)
        let absent = fit(job(german: "a1"), cv())
        XCTAssertEqual(state(absent, "german"), .missing)
        XCTAssertEqual(absent.rows.first { $0.id == "german" }?.fix, .setGerman)
    }

    func testGuessedGermanCountsHalf() {
        // 20 of 25 + 20 points against 25 of 25 + 10 points.
        let skill = [requirement("teamwork")]
        let own = cv(german: "A1", skills: ["Teamarbeit"])
        XCTAssertEqual(fit(job(german: "a2", requirements: skill), own).score, 78)
        XCTAssertNil(fit(job(german: "a2", stated: false, requirements: skill), own).score, "35 possible points are too few")
        let experience = fit(job(german: "a2", stated: false, requirements: skill, noExperience: true), own)
        XCTAssertEqual(experience.score, 89)
    }

    func testNoNumberWithoutEnoughInformation() {
        let fit = fit(job(german: "b1"), cv(german: "B1"))
        XCTAssertNil(fit.score)
        XCTAssertNil(fit.verdict)
        XCTAssertEqual(fit.found, 1)
        XCTAssertEqual(fit.judged, 1)
    }

    func testGermanTwoLevelsShortIsNeverEasy() {
        let wanted = [requirement("teamwork"), requirement("cooking")]
        let far = fit(job(german: "c1", requirements: wanted, noExperience: true), cv(german: "A2", skills: ["Teamarbeit", "Kochen"]))
        XCTAssertLessThanOrEqual(far.score ?? 100, 49)
        XCTAssertEqual(far.verdict, .hard)
    }

    func testMissingSchoolLimitsTheNumber() {
        let wanted = [requirement("teamwork")]
        let without = fit(job(german: "b1", requirements: wanted, noExperience: true, degree: true), cv(german: "C1", skills: ["Teamarbeit"]))
        XCTAssertEqual(without.score, 59)
        let with = fit(job(german: "b1", requirements: wanted, noExperience: true, degree: true), cv(german: "C1", skills: ["Teamarbeit"], school: true))
        XCTAssertEqual(with.score, 100)
    }

    func testPermitIsComparedOnlyWithKnownLetters() {
        let asked = job(german: "a2", requirements: [requirement("teamwork")], permits: ["B", "C"])
        let own = cv(german: "B1", skills: ["Teamarbeit"])
        XCTAssertEqual(state(fit(asked, own, residence: "B"), "permit"), .yes)
        XCTAssertEqual(state(fit(asked, own, residence: "S"), "permit"), .missing)
        XCTAssertLessThanOrEqual(fit(asked, own, residence: "S").score ?? 100, 49)
        XCTAssertEqual(state(fit(asked, own), "permit"), .unknown)
        XCTAssertEqual(state(fit(asked, own, residence: "section_24"), "permit"), .unknown)
        XCTAssertEqual(state(fit(job(), own, residence: "S"), "permit"), .unknown)
    }

    func testWishesConditionsAndPreparationsCostNothing() {
        let wanted = [requirement("teamwork"), requirement("excel", wish: true), requirement("shifts"), requirement("hygiene", kind: "prepare")]
        let fit = fit(job(german: "a1", requirements: wanted), cv(german: "A1", skills: ["Teamarbeit"]))
        XCTAssertEqual(fit.score, 100)
        XCTAssertEqual(state(fit, "excel"), .wish)
        XCTAssertEqual(state(fit, "shifts"), .fact)
        XCTAssertEqual(state(fit, "hygiene"), .fact)
    }

    func testOneOfAGroupIsEnough() {
        let wanted = [requirement("driving_b", group: 1), requirement("forklift", group: 1)]
        let has = fit(job(german: "a1", requirements: wanted), cv(german: "A1", skills: ["Staplerausweis"]))
        XCTAssertEqual(has.score, 100)
        XCTAssertEqual(has.judged, 2)
        let none = fit(job(german: "a1", requirements: wanted), cv(german: "A1"))
        XCTAssertEqual(none.rows.first?.title.contains(" / "), true)
    }

    func testSkillsAreFoundInUkrainianToo() {
        let wanted = [requirement("teamwork"), requirement("cooking")]
        let fit = fit(job(german: "a1", requirements: wanted), cv(german: "A1", skills: ["Робота в команді", "Приготування їжі"]))
        XCTAssertEqual(state(fit, "teamwork"), .yes)
        XCTAssertEqual(state(fit, "cooking"), .yes)
    }

    func testMissingRowsComeFirstAndOfferTheRightFix() {
        let wanted = [requirement("teamwork"), requirement("forklift"), requirement("vocational"), requirement("english")]
        let fit = fit(job(german: "a1", requirements: wanted), cv(german: "B1", skills: ["Teamarbeit"]))
        XCTAssertEqual(fit.rows.map(\.state.rawValue), fit.rows.map(\.state.rawValue).sorted())
        guard case .addSkill("forklift", _, _, _) = fit.rows.first(where: { $0.id == "forklift" })?.fix else { return XCTFail("No skill to add") }
        XCTAssertEqual(fit.rows.first { $0.id == "vocational" }?.fix, .openCV(.education))
        XCTAssertEqual(fit.rows.first { $0.id == "english" }?.fix, .openCV(.skills))
        XCTAssertNil(fit.rows.first { $0.id == "teamwork" }?.fix)
    }

    func testProfessionIsNoReasonUntilTheServerSaysSo() throws {
        let asked = job(german: "a1", occupation: "kitchen_help")
        let own = cv(german: "A1", title: "Küchenhilfe")
        XCTAssertNil(state(fit(asked, own), "profession"))
        let scored = fit(asked, own, catalog: try scoredCatalog)
        XCTAssertEqual(state(scored, "profession"), .yes)
        XCTAssertEqual(scored.score, 100)
        let empty = fit(asked, cv(german: "A1"), catalog: try scoredCatalog)
        guard case .addTitle = empty.rows.first(where: { $0.id == "profession" })?.fix else { return XCTFail("No title to add") }
    }

    func testExperience() {
        let asked = job(german: "a1", requirements: [requirement("experience")])
        XCTAssertEqual(state(fit(asked, cv(german: "A1", works: true)), "experience"), .almost, "Years are not guessed")
        XCTAssertEqual(state(fit(asked, cv(german: "A1")), "experience"), .missing)
        XCTAssertEqual(state(fit(job(noExperience: true), cv()), "experience"), .yes)
    }

    func testCatalogReadsTitlesLikeTheServer() {
        let catalog = JobCatalog.bundled
        for (title, id) in [("Küchenhilfe (m/w/d)", "kitchen_help"), ("Chauffeur Kat. C", "driver"), ("Lagermitarbeiter", "warehouse"), ("Gebäudereiniger/in", "cleaning")] {
            XCTAssertEqual(catalog.occupation(ofTitle: title)?.id, id, title)
        }
        XCTAssertNil(catalog.occupation(ofTitle: " "))
        XCTAssertEqual(catalog.suggestions(for: "вод").first?.id, "driver")
        XCTAssertTrue(catalog.suggestions(for: "в").isEmpty)
        XCTAssertNil(JobCatalog(server: Data("{}".utf8)))
    }
}
