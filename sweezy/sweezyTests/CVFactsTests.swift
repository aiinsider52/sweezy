import XCTest
@testable import sweezy

final class CVFactsTests: XCTestCase {
    func testPeriodReadsWhatPeopleTypedBefore() {
        XCTAssertEqual(CVPeriod("01.2022 – 12.2024")?.text(.german), "01.2022 – 12.2024")
        XCTAssertEqual(CVPeriod("1/2022-12/2024")?.text(.ukrainian), "01.2022 – 12.2024")
        XCTAssertEqual(CVPeriod("2022–2025")?.text(.german), "2022 – 2025")
        XCTAssertEqual(CVPeriod("2020")?.text(.german), "2020")
        XCTAssertEqual(CVPeriod("03.2022 - зараз")?.text(.german), "03.2022 – heute")
        XCTAssertEqual(CVPeriod("03.2022 – heute")?.text(.ukrainian), "03.2022 – дотепер")
    }

    func testPeriodInWordsIsKeptAsTyped() {
        for text in ["літо 2021", "13.2022 – 2023", "", "2019 – 2020 – 2021"] {
            XCTAssertNil(CVPeriod(text), text)
            XCTAssertEqual(CVPeriod.text(text, in: .german), text)
        }
    }

    func testYearsCountOverlappingJobsOnce() throws {
        let today = try XCTUnwrap(Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 24)))
        func years(_ texts: [String]) -> Int { CVPeriod.years(in: texts.compactMap { CVPeriod($0) }, today: today) }
        XCTAssertEqual(years(["01.2022 – 12.2024"]), 3)
        XCTAssertEqual(years(["01.2020 – 12.2022", "01.2021 – 12.2023"]), 4)
        XCTAssertEqual(years(["2015 – 2018", "2022 – 2024"]), 5)
        XCTAssertEqual(years(["12.2024 – heute"]), 2)
        XCTAssertEqual(years(["2020"]), 0)
        XCTAssertEqual(years([]), 0)
    }

    func testNewestJobComesFirst() {
        let sorted = ["2015 – 2018", "03.2022 – heute", "2019 – 2022"].compactMap { CVPeriod($0) }.sorted { $0.order > $1.order }
        XCTAssertEqual(sorted.map { $0.text(.german) }, ["03.2022 – heute", "2019 – 2022", "2015 – 2018"])
    }

    func testLevelsReadEveryStoredForm() {
        XCTAssertEqual(CVLanguageLevel("B1"), .b1)
        XCTAssertEqual(CVLanguageLevel(" c1 "), .c1)
        for native in ["Рідна", "Muttersprache", "Native"] { XCTAssertEqual(CVLanguageLevel(native), .native) }
        XCTAssertNil(CVLanguageLevel("добре"))
    }

    func testPassportSpelling() {
        XCTAssertEqual(PassportSpelling.latin("Олена Коваленко"), "Olena Kovalenko")
        XCTAssertEqual(PassportSpelling.latin("Юлія Згурська"), "Yuliia Zghurska")
        XCTAssertEqual(PassportSpelling.latin("Єгор Щербань"), "Yehor Shcherban")
        XCTAssertEqual(PassportSpelling.latin("Мар'яна Григорів-Їжак"), "Mariana Hryhoriv-Yizhak")
        XCTAssertEqual(PassportSpelling.latin("Anna Schmidt"), "Anna Schmidt")
    }

    func testListsNeedNoTranslator() {
        var resume = CVResume.empty
        resume.personal.title = "Koch"
        resume.experience = [CVExperience(role: "Koch", company: "Adler", period: "05.2023 – дотепер")]
        resume.skills = ["Приготування страв", "Excel"]
        resume.languages = [CVLanguage(name: "Українська", level: "Рідна"), CVLanguage(name: "Німецька", level: "B1")]

        let german = CVLocalTerms.apply(to: resume, in: .german)
        XCTAssertEqual(german.experience[0].period, "05.2023 – heute")
        XCTAssertEqual(german.skills, ["Zubereitung von Speisen", "Excel"])
        XCTAssertEqual(german.languages.map(\.name), ["Ukrainisch", "Deutsch"])
        XCTAssertEqual(german.languages.map(\.level), ["Muttersprache", "B1"])
        XCTAssertFalse(CVLocalTerms.needsTranslation(resume))

        resume.languages = [CVLanguage(name: "Deutsch", level: "Native")]
        let ukrainian = CVLocalTerms.apply(to: resume, in: .ukrainian)
        XCTAssertEqual(ukrainian.languages[0].name, "Німецька")
        XCTAssertEqual(ukrainian.languages[0].level, "Рідна")
        XCTAssertEqual(ukrainian.skills, resume.skills)

        resume.experience[0].achievements = "Готував 120 обідів на день"
        XCTAssertTrue(CVLocalTerms.needsTranslation(resume))
    }

    func testSkillCatalogIsCompleteAndMatchesTitles() {
        let catalog = CVSkillCatalog.current
        XCTAssertEqual(catalog.professions.count, 12)
        for skill in catalog.professions.flatMap(\.skills) + catalog.common {
            XCTAssertFalse(skill.uk.isEmpty || skill.de.isEmpty || skill.en.isEmpty)
            XCTAssertFalse(skill.de.hasCyrillic || skill.en.hasCyrillic, skill.uk)
        }
        let expected = ["Медсестра": "care", "Koch EFZ": "kitchen", "Покоївка": "cleaning", "Електрик": "building", "Кур’єр": "logistics",
                        "Продавчиня": "sales", "Бухгалтерка": "office", "iOS Developer": "it", "SMM-менеджер": "marketing",
                        "UX/UI Designer": "design", "Вчителька": "teaching", "Перукарка": "beauty"]
        for (title, id) in expected { XCTAssertEqual(catalog.profession(for: [title])?.id, id, title) }
        XCTAssertNil(catalog.profession(for: ["Астронавт"]))
        XCTAssertFalse(catalog.suggestions(for: ["Koch"], without: ["Приготування страв"]).contains { $0.uk == "Приготування страв" })
    }
}
