import Foundation

/// Tax return facts for Germany and Austria, bundled as `tax_rules_de.json` and `tax_rules_at.json`.
///
/// Every date and amount was read on an official page. The page and the year the value is for stand next to
/// it in the file. A value that was not found is absent, and the screens then leave the sentence out.
struct CountryTaxRules: Decodable {
    struct DateFact: Decodable {
        let date: String
        let year: Int
        let source: URL
    }

    struct Amount: Decodable {
        let value: Double
        let year: Int
        let source: URL
    }

    let country: ResidenceCountry
    let taxYear: Int
    let filingYear: Int
    let checkedOn: String
    let validUntil: String
    let deadlines: [String: DateFact]
    let amounts: [String: Amount]
    /// The page each rule was read on, by the name of the reason or note that uses it.
    let rules: [String: URL]
    let links: [String: URL]

    static func load(_ country: ResidenceCountry, from bundle: Bundle = .main) -> CountryTaxRules? {
        guard country != .switzerland,
              let url = bundle.url(forResource: "tax_rules_\(country.rawValue.lowercased())", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CountryTaxRules.self, from: data)
    }

    func date(_ id: String) -> Date? { deadlines[id].flatMap { PaperworkDate.parse($0.date) } }

    /// After this date the numbers describe a finished year, so the screens stop showing them as current.
    func isCurrent(on date: Date = Date()) -> Bool {
        guard let end = PaperworkDate.parse(validUntil) else { return false }
        return PaperworkDate.calendar.startOfDay(for: date) <= end
    }

    /// "12 348", "551,10": the number as the app language writes it, without the currency.
    func number(_ id: String, language: AppLanguage = .current) -> String? {
        guard let value = amounts[id]?.value else { return nil }
        let locale = language == .de ? Locale(identifier: country.localeIdentifier) : language.locale
        let digits = value == value.rounded() ? 0 : 2
        return value.formatted(.number.grouping(.automatic).precision(.fractionLength(digits)).locale(locale))
    }

    /// The day the plan counts down to, or nil when nothing has to be handed in.
    func deadline(for route: CountryTaxRoute) -> Date? {
        switch route {
        case .mustFile: return date("filing")
        case .voluntary: return date("voluntary")
        case .notNeeded, .advisor: return nil
        }
    }
}

// MARK: - Who has to file

/// What the person told us on the German or Austrian tax screen. Stays on the device.
struct CountryTaxAnswers: Codable, Equatable {
    enum Work: String, Codable, CaseIterable, Identifiable {
        case job, selfEmployed, marginal, abroad, benefits
        var id: String { rawValue }
    }

    enum Extra: String, Codable, CaseIterable, Identifiable {
        case secondJob, taxClass, wageReplacement, sickPay, unemployment, severalMarginal, selfInsured, otherIncome
        var id: String { rawValue }
    }

    enum Arrival: String, Codable, CaseIterable, Identifiable {
        /// Lived here the whole year.
        case before
        case thisYear
        /// Moved this year and earned money at home before that. Only Germany looks at it.
        case thisYearWithIncome
        var id: String { rawValue }
    }

    enum Family: String, Codable, CaseIterable, Identifiable {
        case single, here, abroad
        var id: String { rawValue }
    }

    var work: Work = .job
    var extras: Set<Extra> = []
    var arrival: Arrival = .before
    var family: Family = .single
}

enum CountryTaxRoute: String, CaseIterable {
    /// The law asks for a return.
    case mustFile
    /// No duty, but only a return brings overpaid tax back.
    case voluntary
    /// Nothing to tax and nothing to get back.
    case notNeeded
    /// Depends on details the screen does not ask for.
    case advisor
}

/// Things to know that do not change the answer itself.
enum CountryTaxNote: String, CaseIterable {
    case partYear, incomeBeforeMove, wageReplacement, unemployment, selfInsured, severalMarginal
    case spouseBenefits, familyAbroad, familySupport
}

/// One person's situation in one country. All rules of the German and Austrian helper are here.
struct CountryTaxCase: Equatable {
    enum Step: String, CaseIterable { case work, extras, arrival, family }

    let country: ResidenceCountry
    let answers: CountryTaxAnswers

    private var isGermany: Bool { country == .germany }

    // MARK: Questions

    /// Questions that matter for this person. The others are never shown.
    var steps: [Step] {
        switch answers.work {
        case .job: return Step.allCases
        case .selfEmployed: return [.work, .arrival, .family]
        case .marginal: return [.work, .extras]
        case .abroad: return [.work]
        case .benefits: return isGermany ? [.work, .family] : [.work]
        }
    }

    var extraOptions: [CountryTaxAnswers.Extra] {
        switch (answers.work, isGermany) {
        case (.job, true): return [.secondJob, .taxClass, .wageReplacement, .otherIncome]
        case (.job, false): return [.secondJob, .sickPay, .unemployment, .otherIncome]
        case (.marginal, true): return [.severalMarginal, .otherIncome]
        case (.marginal, false): return [.severalMarginal, .selfInsured, .otherIncome]
        default: return []
        }
    }

    var arrivalOptions: [CountryTaxAnswers.Arrival] {
        isGermany ? CountryTaxAnswers.Arrival.allCases : [.before, .thisYear]
    }

    /// Answers given on a screen that no longer applies are kept, but they do not count.
    var extras: [CountryTaxAnswers.Extra] {
        steps.contains(.extras) ? extraOptions.filter(answers.extras.contains) : []
    }

    var arrival: CountryTaxAnswers.Arrival {
        guard steps.contains(.arrival) else { return .before }
        return arrivalOptions.contains(answers.arrival) ? answers.arrival : .thisYear
    }

    /// Tax classes III, V and IV with factor exist only for married couples.
    var familyOptions: [CountryTaxAnswers.Family] {
        extras.contains(.taxClass) ? [.here, .abroad] : CountryTaxAnswers.Family.allCases
    }

    var family: CountryTaxAnswers.Family {
        guard steps.contains(.family) else { return .single }
        return familyOptions.contains(answers.family) ? answers.family : .here
    }

    // MARK: Answer

    /// Why a return is due, most telling first. Empty when nothing makes it a duty.
    var reasons: [String] {
        switch answers.work {
        case .selfEmployed:
            return ["selfEmployed"]
        case .job:
            // § 46 (2) EStG in Germany, § 41 (1) EStG in Austria. Unemployment benefit is no such case in Austria.
            var reasons = extras.filter { $0 != .unemployment }.map(\.rawValue)
            if arrival == .thisYearWithIncome { reasons.append("incomeBeforeMove") }
            return reasons
        case .marginal, .abroad, .benefits:
            return []
        }
    }

    var route: CountryTaxRoute {
        if !reasons.isEmpty { return .mustFile }
        switch answers.work {
        case .selfEmployed: return .mustFile
        case .job: return .voluntary
        case .abroad: return .advisor
        case .benefits: return .notNeeded
        case .marginal:
            if extras.contains(.otherIncome) { return .advisor }
            // Together they can stop being a Minijob, and then it depends on how each one is taxed.
            if isGermany { return extras.isEmpty ? .notNeeded : .advisor }
            // In Austria own social insurance payments come back in part.
            return extras.isEmpty ? .notNeeded : .voluntary
        }
    }

    var notes: [CountryTaxNote] {
        var notes: [CountryTaxNote] = []
        if arrival != .before, answers.work == .job { notes.append(.partYear) }
        // Germany wants to see it for the tax rate, Austria does not want it at all.
        if isGermany ? arrival == .thisYearWithIncome : arrival == .thisYear { notes.append(.incomeBeforeMove) }
        if extras.contains(.wageReplacement) { notes.append(.wageReplacement) }
        if extras.contains(.unemployment) { notes.append(.unemployment) }
        if extras.contains(.severalMarginal), !isGermany { notes.append(.severalMarginal) }
        if extras.contains(.selfInsured) { notes.append(.selfInsured) }
        if answers.work == .benefits, family == .here { notes.append(.spouseBenefits) }
        if family == .abroad, answers.work != .benefits {
            if isGermany { notes.append(.familyAbroad) }
            notes.append(.familySupport)
        }
        return notes
    }

    /// Lohnsteuerhilfevereine may not help with income from self-employment, § 4 (3) StBerG.
    var needsTaxAdviser: Bool { answers.work == .selfEmployed }

    // MARK: Plan

    var stops: [CountryTaxStop] {
        let advice: [CountryTaxStop] = notes.isEmpty ? [] : [.advice]
        switch route {
        case .mustFile: return [.papers] + advice + [.access, .filing, .more]
        case .voluntary: return [.worth, .papers] + advice + [.access, .filing]
        case .notNeeded, .advisor: return []
        }
    }

    /// Papers for this person. `index` is the place in the full list, so ticks survive changed answers.
    var papers: [(index: Int, id: String)] {
        CountryTaxPapers.ids(country).enumerated().filter { isNeeded($0.element) }.map { ($0.offset, $0.element) }
    }

    private func isNeeded(_ paper: String) -> Bool {
        switch paper {
        case "salary": return answers.work == .job || answers.work == .marginal
        case "profit": return answers.work == .selfEmployed || extras.contains(.otherIncome)
        case "benefits": return extras.contains(.wageReplacement) || extras.contains(.sickPay) || extras.contains(.unemployment)
        case "contributions": return extras.contains(.selfInsured) || extras.contains(.severalMarginal)
        case "ukraine": return arrival == .thisYearWithIncome
        case "transfers": return family == .abroad
        case "commute", "work", "training", "childcare", "housing", "children": return answers.work != .marginal
        default: return true
        }
    }
}

enum CountryTaxStop: String, Identifiable, CaseIterable {
    case worth, papers, advice, access, filing, more
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .worth: return "scalemass.fill"
        case .papers: return "doc.fill"
        case .advice: return "lightbulb.fill"
        case .access: return "key.fill"
        case .filing: return "flag.fill"
        case .more: return "clock.fill"
        }
    }
}

/// All papers of a country. New ones go to the end: ticks are saved under the position.
enum CountryTaxPapers {
    static func ids(_ country: ResidenceCountry) -> [String] {
        switch country {
        case .germany:
            return ["salary", "taxID", "account", "benefits", "profit", "ukraine", "insurance", "commute", "training", "childcare", "housing", "transfers"]
        case .austria:
            return ["salary", "socialNumber", "account", "benefits", "profit", "contributions", "commute", "work", "training", "children", "transfers"]
        case .switzerland:
            return []
        }
    }

    static func storeKey(_ country: ResidenceCountry, taxYear: Int) -> String {
        "tax-papers-\(country.rawValue.lowercased())-\(taxYear)"
    }

    static func icon(_ id: String) -> String {
        switch id {
        case "salary": return "banknote.fill"
        case "taxID", "socialNumber": return "number"
        case "account": return "building.columns.fill"
        case "benefits": return "envelope.fill"
        case "profit": return "chart.bar.fill"
        case "ukraine": return "suitcase.fill"
        case "insurance", "contributions": return "cross.case.fill"
        case "commute": return "tram.fill"
        case "work": return "wrench.and.screwdriver.fill"
        case "training": return "graduationcap.fill"
        case "childcare", "children": return "figure.and.child.holdinghands"
        case "housing": return "house.fill"
        default: return "arrow.left.arrow.right"
        }
    }
}
