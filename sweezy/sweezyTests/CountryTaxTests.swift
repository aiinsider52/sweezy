import Foundation
import Testing
@testable import sweezy

private typealias Answers = CountryTaxAnswers

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    PaperworkDate.calendar.date(from: DateComponents(year: year, month: month, day: day))!
}

private func germany(_ work: Answers.Work, _ extras: Set<Answers.Extra> = [], _ arrival: Answers.Arrival = .before, _ family: Answers.Family = .single) -> CountryTaxCase {
    CountryTaxCase(country: .germany, answers: Answers(work: work, extras: extras, arrival: arrival, family: family))
}

private func austria(_ work: Answers.Work, _ extras: Set<Answers.Extra> = [], _ arrival: Answers.Arrival = .before, _ family: Answers.Family = .single) -> CountryTaxCase {
    CountryTaxCase(country: .austria, answers: Answers(work: work, extras: extras, arrival: arrival, family: family))
}

/// Every combination of answers the screens of a country can produce.
private func everyCase(_ country: ResidenceCountry) -> [CountryTaxCase] {
    var all: [CountryTaxCase] = []
    for work in Answers.Work.allCases {
        let options = CountryTaxCase(country: country, answers: Answers(work: work)).extraOptions
        for mask in 0..<(1 << options.count) {
            let extras = Set(options.indices.filter { mask & (1 << $0) != 0 }.map { options[$0] })
            for arrival in Answers.Arrival.allCases {
                for family in Answers.Family.allCases {
                    all.append(CountryTaxCase(country: country, answers: Answers(work: work, extras: extras, arrival: arrival, family: family)))
                }
            }
        }
    }
    return all
}

// MARK: - Who has to file

struct GermanTaxRouteTests {
    @Test func oneJobIsVoluntary() {
        #expect(germany(.job).route == .voluntary)
        #expect(germany(.job).stops == [.worth, .papers, .access, .filing])
    }

    @Test(arguments: [Answers.Extra.secondJob, .taxClass, .wageReplacement, .otherIncome])
    func section46MakesItADuty(_ extra: CountryTaxAnswers.Extra) {
        #expect(germany(.job, [extra]).route == .mustFile)
        #expect(germany(.job, [extra]).reasons == [extra.rawValue])
    }

    @Test func selfEmployedAlwaysFileAndNeedATaxAdviser() {
        #expect(germany(.selfEmployed).route == .mustFile)
        #expect(germany(.selfEmployed).needsTaxAdviser)
        #expect(germany(.selfEmployed).papers.contains { $0.id == "profit" })
        #expect(!germany(.job).needsTaxAdviser)
    }

    @Test func aMinijobAloneNeedsNothingAndMixedOnesGoToAnAdviser() {
        #expect(germany(.marginal).route == .notNeeded)
        #expect(germany(.marginal, [.severalMarginal]).route == .advisor)
        #expect(germany(.marginal, [.otherIncome]).route == .advisor)
    }

    @Test func benefitsAloneNeedNothing() {
        #expect(germany(.benefits).route == .notNeeded)
        #expect(germany(.benefits).stops.isEmpty)
        #expect(germany(.benefits, [], .before, .here).notes == [.spouseBenefits])
    }

    @Test func movingDuringTheYearMattersOnlyWithEarlierIncome() {
        #expect(germany(.job, [], .thisYear).route == .voluntary)
        #expect(germany(.job, [], .thisYear).notes == [.partYear])
        #expect(germany(.job, [], .thisYearWithIncome).route == .mustFile)
        #expect(germany(.job, [], .thisYearWithIncome).notes == [.partYear, .incomeBeforeMove])
        #expect(germany(.job, [], .thisYearWithIncome).papers.contains { $0.id == "ukraine" })
    }

    @Test func aSpouseInUkraineAddsAdviceButNoDuty() {
        let taxCase = germany(.job, [], .before, .abroad)
        #expect(taxCase.route == .voluntary)
        #expect(taxCase.notes == [.familyAbroad, .familySupport])
        #expect(taxCase.stops.contains(.advice))
        #expect(taxCase.papers.contains { $0.id == "transfers" })
        #expect(!germany(.job).stops.contains(.advice))
    }

    @Test func taxClassesOfMarriedCouplesLeaveOutSingle() {
        #expect(germany(.job, [.taxClass]).familyOptions == [.here, .abroad])
        #expect(germany(.job, [.taxClass], .before, .single).family == .here)
        #expect(germany(.job, [.taxClass], .before, .abroad).family == .abroad)
        #expect(germany(.job).familyOptions == Answers.Family.allCases)
        // A tick that does not count here changes nothing.
        #expect(austria(.job, [.taxClass]).familyOptions == Answers.Family.allCases)
    }

    @Test func workForACompanyAbroadGoesToAnAdviser() {
        #expect(germany(.abroad).route == .advisor)
        #expect(germany(.abroad).steps == [.work])
    }
}

struct AustrianTaxRouteTests {
    @Test func oneJobIsVoluntary() {
        #expect(austria(.job).route == .voluntary)
    }

    @Test(arguments: [Answers.Extra.secondJob, .sickPay, .otherIncome])
    func section41MakesItADuty(_ extra: CountryTaxAnswers.Extra) {
        #expect(austria(.job, [extra]).route == .mustFile)
    }

    @Test func unemploymentBenefitIsNoDutyButNeedsACalculation() {
        #expect(austria(.job, [.unemployment]).route == .voluntary)
        #expect(austria(.job, [.unemployment]).notes == [.unemployment])
        #expect(austria(.job, [.unemployment, .sickPay]).reasons == ["sickPay"])
    }

    @Test func selfEmployedFile() {
        #expect(austria(.selfEmployed).route == .mustFile)
    }

    @Test func marginalWorkBringsMoneyBackOnlyWithOwnContributions() {
        #expect(austria(.marginal).route == .notNeeded)
        #expect(austria(.marginal, [.selfInsured]).route == .voluntary)
        #expect(austria(.marginal, [.severalMarginal]).route == .voluntary)
        #expect(austria(.marginal, [.otherIncome]).route == .advisor)
        #expect(austria(.marginal, [.selfInsured, .otherIncome]).route == .advisor)
    }

    @Test func supportAloneNeedsNothing() {
        #expect(austria(.benefits).route == .notNeeded)
    }

    @Test func incomeBeforeTheMoveIsLeftOut() {
        #expect(austria(.job, [], .thisYear).route == .voluntary)
        #expect(austria(.job, [], .thisYear).notes == [.partYear, .incomeBeforeMove])
        // An answer only Germany offers must not turn into a duty here.
        #expect(austria(.job, [], .thisYearWithIncome).route == .voluntary)
        #expect(!austria(.job).arrivalOptions.contains(.thisYearWithIncome))
    }

    @Test func aSpouseInUkraineAddsAdviceButNoDuty() {
        #expect(austria(.job, [], .before, .abroad).route == .voluntary)
        #expect(austria(.job, [], .before, .abroad).notes == [.familySupport])
    }

    @Test func workForACompanyAbroadGoesToAnAdviser() {
        #expect(austria(.abroad).route == .advisor)
    }
}

struct CountryTaxCaseTests {
    @Test func answersToHiddenQuestionsDoNotCount() {
        // Ticked while "employed" was chosen, then changed to state support.
        let taxCase = germany(.benefits, [.secondJob, .otherIncome], .thisYearWithIncome)
        #expect(taxCase.route == .notNeeded)
        #expect(taxCase.extras.isEmpty)
        #expect(taxCase.arrival == .before)
        // Tax classes do not exist in Austria.
        #expect(austria(.job, [.taxClass, .wageReplacement]).route == .voluntary)
    }

    @Test(arguments: [ResidenceCountry.germany, .austria])
    func aPlanExistsExactlyWhenSomethingIsFiled(_ country: ResidenceCountry) {
        for taxCase in everyCase(country) {
            let files = taxCase.route == .mustFile || taxCase.route == .voluntary
            #expect(taxCase.stops.isEmpty != files)
            #expect(taxCase.stops.contains(.advice) == (files && !taxCase.notes.isEmpty))
            #expect((taxCase.route == .mustFile) == !taxCase.reasons.isEmpty)
            #expect(taxCase.steps.first == .work)
        }
    }

    @Test(arguments: [ResidenceCountry.germany, .austria])
    func ticksKeepTheirPlaceWhenAnswersChange(_ country: ResidenceCountry) {
        let ids = CountryTaxPapers.ids(country)
        #expect(Set(ids).count == ids.count)
        for taxCase in everyCase(country) {
            #expect(!taxCase.papers.isEmpty)
            #expect(taxCase.papers.allSatisfy { ids[$0.index] == $0.id })
        }
        // Every paper is shown to somebody.
        #expect(Set(everyCase(country).flatMap { $0.papers.map(\.id) }) == Set(ids))
    }
}

// MARK: - Facts

struct CountryTaxRulesTests {
    @Test func switzerlandHasNoSuchFile() {
        #expect(CountryTaxRules.load(.switzerland) == nil)
    }

    @Test(arguments: [ResidenceCountry.germany, .austria])
    func everyFactHasASourceAndAYear(_ country: ResidenceCountry) throws {
        let rules = try #require(CountryTaxRules.load(country))
        #expect(rules.country == country)
        #expect(rules.taxYear == 2026)
        #expect(rules.filingYear == rules.taxYear + 1)
        #expect(PaperworkDate.parse(rules.checkedOn) != nil)
        for (id, fact) in rules.deadlines {
            #expect(rules.date(id) != nil, "\(id) has a broken date")
            #expect(fact.source.scheme == "https", "\(id) needs an https source")
            #expect(fact.year == rules.taxYear)
        }
        for (id, amount) in rules.amounts {
            #expect(amount.source.scheme == "https", "\(id) needs an https source")
            #expect(amount.value > 0)
            // The ELSTER leaflet with the ten days is from 2021 and says so.
            #expect(amount.year == (id == "registrationDays" ? 2021 : rules.taxYear), "\(id) is for another year")
        }
        #expect((Array(rules.rules.values) + Array(rules.links.values)).allSatisfy { $0.scheme == "https" })
    }

    @Test func germanDates() throws {
        let rules = try #require(CountryTaxRules.load(.germany))
        // 31 July 2027 is a Saturday, so § 108 (3) AO moves the end to Monday.
        #expect(rules.date("filingByLaw") == day(2027, 7, 31))
        #expect(PaperworkDate.calendar.isDateInWeekend(day(2027, 7, 31)))
        #expect(rules.deadline(for: .mustFile) == day(2027, 8, 2))
        #expect(!PaperworkDate.calendar.isDateInWeekend(day(2027, 8, 2)))
        #expect(rules.date("withAdvisor") == day(2028, 2, 29))
        #expect(rules.deadline(for: .voluntary) == day(2030, 12, 31))
        #expect(rules.deadline(for: .notNeeded) == nil)
        #expect(rules.deadline(for: .advisor) == nil)
    }

    @Test func austrianDates() throws {
        let rules = try #require(CountryTaxRules.load(.austria))
        #expect(rules.deadline(for: .mustFile) == day(2027, 6, 30))
        #expect(rules.date("filingOnPaper") == day(2027, 4, 30))
        #expect(rules.deadline(for: .voluntary) == day(2031, 12, 31))
        #expect(!PaperworkDate.calendar.isDateInWeekend(day(2027, 6, 30)))
        #expect(!PaperworkDate.calendar.isDateInWeekend(day(2027, 4, 30)))
    }

    @Test(arguments: [ResidenceCountry.germany, .austria])
    func oldRulesStopBeingShownAsCurrent(_ country: ResidenceCountry) throws {
        let rules = try #require(CountryTaxRules.load(country))
        #expect(rules.isCurrent(on: day(2026, 12, 23)))
        #expect(rules.isCurrent(on: day(2027, 12, 31)))
        #expect(!rules.isCurrent(on: day(2028, 1, 1)))
    }

    @Test func numbersFollowTheLanguage() throws {
        let rules = try #require(CountryTaxRules.load(.austria))
        #expect(rules.number("marginalMonthly", language: .uk) == "551,10")
        #expect(rules.number("marginalMonthly", language: .en) == "551.10")
        #expect(rules.number("sideIncome", language: .de) == "730")
        #expect(rules.number("unknown") == nil)
    }
}

// MARK: - Texts

struct CountryTaxTextTests {
    /// Every sentence the screens can show, for all answers.
    private func facts(_ country: ResidenceCountry, isCurrent: Bool = true) throws -> [CountryTaxFact] {
        let rules = try #require(CountryTaxRules.load(country))
        var facts: [String: CountryTaxFact] = [:]
        for taxCase in everyCase(country) {
            let content = CountryTaxContent(taxCase: taxCase, rules: rules, isCurrent: isCurrent)
            var shown: [CountryTaxFact?] = [content.resultTitle, content.resultText, content.dateNote] + content.explanation
            shown += taxCase.steps.map { content.title($0) }
            shown += Answers.Work.allCases.flatMap { [content.title($0), content.subtitle($0)] }
            shown += taxCase.extraOptions.flatMap { [content.title($0), content.subtitle($0)] }
            shown += taxCase.arrivalOptions.flatMap { [content.title($0), content.subtitle($0)] }
            shown += Answers.Family.allCases.map { content.title($0) }
            shown += taxCase.stops.flatMap { [content.title($0), content.subtitle($0)] + content.facts(for: $0) }
            shown += (taxCase.papers.map(\.id) + content.costs).flatMap { [content.paperTitle($0), content.paperHint($0)] }
            for fact in shown.compactMap({ $0 }) { facts[fact.key] = fact }
        }
        return Array(facts.values)
    }

    private func table(_ language: String) throws -> [String: String] {
        let path = try #require(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language))
        return try #require(NSDictionary(contentsOfFile: path) as? [String: String])
    }

    /// Keys the view asks for itself, with the number of values it passes.
    private let viewKeys: [String: Int] = [
        "tax.eu.q.extras.hint": 0, "tax.eu.no_rush": 0, "tax.eu.why": 0, "tax.eu.good_to_know": 0, "tax.eu.papers.hints": 0,
        "tax.eu.outdated": 1, "tax.eu.deadline.voluntary": 1,
        "tax.de.help.button": 0, "tax.at.help.button": 0, "tax.de.access.open": 0, "tax.at.access.open": 0,
        "tax.de.more.office": 0, "tax.at.more.office": 0
    ]

    @Test(arguments: ["uk", "de", "en"])
    func everyTextExistsWithRoomForItsNumbers(_ language: String) throws {
        let table = try table(language)
        var expected = viewKeys
        for country in [ResidenceCountry.germany, .austria] {
            for fact in try facts(country) { expected[fact.key] = fact.values.count }
        }
        for (key, count) in expected {
            guard let text = table[key] else { Issue.record("\(key) is missing in \(language)"); continue }
            #expect(!text.isEmpty)
            let slots = text.components(separatedBy: "%@").count + text.components(separatedBy: "%d").count - 2
            #expect(slots == count, "\(key) in \(language) has \(slots) slots for \(count) values")
            // A lone percent sign would swallow the next word when the text is formatted.
            let rest = text.replacingOccurrences(of: "%@", with: "").replacingOccurrences(of: "%d", with: "").replacingOccurrences(of: "%%", with: "")
            #expect(!rest.contains("%"), "\(key) in \(language) has a bare percent sign")
        }
        // Nothing translated that no screen uses.
        let ours = table.keys.filter { $0.hasPrefix("tax.eu.") || $0.hasPrefix("tax.de.") || $0.hasPrefix("tax.at.") }
        #expect(Set(ours).subtracting(expected.keys).isEmpty, "unused: \(Set(ours).subtracting(expected.keys).sorted())")
    }

    @Test(arguments: [ResidenceCountry.germany, .austria])
    func numbersInAdviceCarryTheirSource(_ country: ResidenceCountry) throws {
        for fact in try facts(country) where !fact.values.isEmpty && fact.values != ["2026"] {
            #expect(!fact.sources.isEmpty, "\(fact.key) shows a number without a source")
            for value in fact.values { #expect(fact.text.contains(value), "\(fact.key) loses \(value)") }
        }
    }

    @Test(arguments: [ResidenceCountry.germany, .austria])
    func outdatedRulesShowNoDates(_ country: ResidenceCountry) throws {
        let keys = Set(try facts(country, isCurrent: false).map(\.key))
        #expect(!keys.contains("tax.de.filing.until"))
        #expect(!keys.contains("tax.at.filing.until"))
        #expect(!keys.contains("tax.eu.filing.voluntary"))
    }
}

// MARK: - Store and letters

@MainActor
struct CountryTaxStoreTests {
    @Test func eachCountryKeepsItsOwnAnswers() throws {
        let suite = "CountryTaxStoreTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = PaperworkStore(defaults: defaults)
        #expect(store.savedAnswers(in: .germany) == nil)
        let german = Answers(work: .job, extras: [.secondJob], arrival: .thisYear, family: .abroad)
        store.save(german, in: .germany)
        store.save(Answers(work: .benefits), in: .austria)

        let reopened = PaperworkStore(defaults: defaults)
        #expect(reopened.savedAnswers(in: .germany) == german)
        #expect(reopened.savedAnswers(in: .austria)?.work == .benefits)
        #expect(reopened.savedAnswers == nil, "Swiss answers must stay untouched")
    }

    @Test func papersOfDifferentCountriesDoNotShareTicks() {
        let keys = [CountryTaxPapers.storeKey(.germany, taxYear: 2026), CountryTaxPapers.storeKey(.austria, taxYear: 2026), TaxPapers.storeKey(taxYear: 2026)]
        #expect(Set(keys).count == 3)
    }
}

struct CountryTaxLetterTests {
    @Test func extensionLettersExistInThreeLanguagesWithTheSameGermanText() throws {
        let url = try #require(Bundle.main.url(forResource: "templates_dach", withExtension: "json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let all = try decoder.decode([DocumentTemplate].self, from: Data(contentsOf: url))
        for (group, country, letter) in [("tax_extension_de", "DE", PaperworkLetter.taxExtensionGermany), ("tax_extension_at", "AT", .taxExtensionAustria)] {
            let letters = all.filter { $0.tags.contains("group:\(group)") }
            #expect(Set(letters.map(\.language)) == ["uk", "de", "en"], "\(group) needs three forms")
            #expect(Set(letters.map(\.content)).count == 1, "\(group) must produce one German letter")
            #expect(letters.allSatisfy { $0.tags.contains("country:\(country)") })
            for form in letters {
                for placeholder in form.placeholders {
                    #expect(form.content.contains("{{\(placeholder.id)}}"), "\(placeholder.id) is asked for but unused")
                }
            }
            #expect(letter.template(in: all)?.tags.contains("group:\(group)") == true)
        }
    }
}
