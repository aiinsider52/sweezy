import Foundation

/// One line of advice: the text, the numbers inside it and the pages they were read on.
struct CountryTaxFact: Identifiable, Equatable {
    let icon: String
    let key: String
    var values: [String] = []
    var sources: [URL] = []

    var id: String { key }

    var text: String {
        values.isEmpty ? key.localized : String(format: key.localized, arguments: values.map { $0 as CVarArg })
    }
}

/// Picks the texts for one person: which sentences, with which numbers. The view only draws them.
/// A sentence whose number or date is not in the rules is left out.
struct CountryTaxContent {
    enum Value {
        case amount(String)
        /// "2 серпня 2027"
        case date(String)
        /// "2 серпня"
        case dayMonth(String)
        /// The year the return is for.
        case taxYear
    }

    let taxCase: CountryTaxCase
    let rules: CountryTaxRules
    var isCurrent = true

    private var answers: CountryTaxAnswers { taxCase.answers }
    private var isGermany: Bool { taxCase.country == .germany }

    func key(_ name: String) -> String { "tax.\(taxCase.country.rawValue.lowercased()).\(name)" }

    private func fact(_ icon: String, _ key: String, _ values: [Value] = [], rules ids: [String] = []) -> CountryTaxFact? {
        var texts: [String] = []
        var sources: [URL] = []
        for value in values {
            switch value {
            case .taxYear:
                texts.append(year)
            case .amount(let id):
                guard let text = rules.number(id), let amount = rules.amounts[id] else { return nil }
                texts.append(text)
                sources.append(amount.source)
            case .date(let id), .dayMonth(let id):
                guard isCurrent, let date = rules.date(id), let fact = rules.deadlines[id] else { return nil }
                if case .date = value { texts.append(PaperworkDate.full(date)) } else { texts.append(PaperworkDate.dayMonth(date)) }
                sources.append(fact.source)
            }
        }
        return CountryTaxFact(icon: icon, key: key, values: texts, sources: sources + ids.compactMap { rules.rules[$0] })
    }

    private var year: String { String(rules.taxYear) }

    // MARK: Questions

    func title(_ step: CountryTaxCase.Step) -> CountryTaxFact {
        CountryTaxFact(icon: "", key: step == .arrival ? key("q.arrival") : "tax.eu.q.\(step.rawValue)", values: step == .work ? [year] : [])
    }

    func title(_ work: CountryTaxAnswers.Work) -> CountryTaxFact {
        CountryTaxFact(icon: work.icon, key: work == .marginal ? key("work.marginal") : "tax.eu.work.\(work.rawValue)")
    }

    func subtitle(_ work: CountryTaxAnswers.Work) -> CountryTaxFact? {
        switch work {
        case .marginal: return fact("", "tax.eu.work.marginal.limit", [.amount("marginalMonthly")])
        case .benefits: return fact("", key("work.benefits.hint"))
        default: return fact("", "tax.eu.work.\(work.rawValue).hint")
        }
    }

    func title(_ extra: CountryTaxAnswers.Extra) -> CountryTaxFact {
        CountryTaxFact(icon: extra.icon, key: "tax.eu.extra.\(extra.rawValue)")
    }

    func subtitle(_ extra: CountryTaxAnswers.Extra) -> CountryTaxFact? {
        switch extra {
        case .secondJob: return fact("", key("extra.secondJob.hint"), isGermany ? [.amount("marginalTaxPercent")] : [])
        case .severalMarginal: return fact("", "tax.eu.extra.severalMarginal.hint", [.amount("marginalMonthly")])
        case .wageReplacement, .otherIncome: return fact("", "tax.eu.extra.\(extra.rawValue).hint", [.amount("sideIncome")])
        default: return fact("", "tax.eu.extra.\(extra.rawValue).hint")
        }
    }

    func title(_ arrival: CountryTaxAnswers.Arrival) -> CountryTaxFact { CountryTaxFact(icon: arrival.icon, key: "tax.eu.arrival.\(arrival.rawValue)", values: [year]) }

    func subtitle(_ arrival: CountryTaxAnswers.Arrival) -> CountryTaxFact? {
        switch arrival {
        case .before: return nil
        case .thisYear: return isGermany ? fact("", "tax.eu.arrival.thisYear.hint", [.amount("sideIncome")]) : nil
        case .thisYearWithIncome: return fact("", "tax.eu.arrival.thisYearWithIncome.hint", [.amount("sideIncome")])
        }
    }

    func title(_ family: CountryTaxAnswers.Family) -> CountryTaxFact { CountryTaxFact(icon: family.icon, key: "tax.eu.family.\(family.rawValue)") }

    // MARK: Answer

    var resultTitle: CountryTaxFact { CountryTaxFact(icon: "", key: "tax.eu.result.\(taxCase.route.rawValue)") }

    var resultText: CountryTaxFact? {
        switch taxCase.route {
        case .mustFile where answers.work == .selfEmployed:
            return fact("", key("result.mustFile.own"), [.amount(isGermany ? "basicAllowance" : "filingWithoutWage")], rules: ["selfEmployed"])
        case .mustFile:
            return isGermany ? fact("", key("result.mustFile.job"), [.taxYear]) : fact("", key("result.mustFile.job"), [.amount("filingWithWage")])
        case .voluntary:
            return fact("", key("result.voluntary"))
        case .notNeeded where answers.work == .marginal:
            return isGermany
                ? fact("", key("result.notNeeded.marginal"), [.amount("marginalTaxPercent")], rules: ["marginal"])
                : fact("", key("result.notNeeded.marginal"), rules: ["marginal"])
        case .notNeeded:
            return fact("", key("result.notNeeded.benefits"), rules: ["benefits"])
        case .advisor:
            return fact("", "tax.eu.result.advisor.\(answers.work == .abroad ? "abroad" : "marginal")")
        }
    }

    /// Stands under the date on the answer card.
    var dateNote: CountryTaxFact? {
        switch taxCase.route {
        case .mustFile: return isGermany ? fact("", key("date.note"), [.dayMonth("filingByLaw")]) : fact("", key("date.note"), [.dayMonth("filingOnPaper")])
        case .voluntary: return fact("", "tax.eu.date.data_ready", [.date("dataReady")])
        case .notNeeded, .advisor: return nil
        }
    }

    /// Why the answer is what it is, or what else to know when there is no plan to open.
    var explanation: [CountryTaxFact] {
        switch taxCase.route {
        case .mustFile where answers.work != .selfEmployed: return taxCase.reasons.compactMap(reason)
        case .mustFile, .voluntary: return []
        case .notNeeded:
            return [answers.work == .marginal && isGermany ? fact("arrow.uturn.backward", key("fact.marginalTaxed"), rules: ["marginal"]) : nil].compactMap { $0 }
                + notes
                + [fact("envelope.open.fill", key("fact.officeAsks"), rules: ["officeAsks"])].compactMap { $0 }
        case .advisor:
            return [
                answers.work == .abroad ? fact("globe.europe.africa.fill", key("fact.abroad"), rules: ["abroad"]) : nil,
                taxCase.extras.contains(.severalMarginal) ? fact("plus", key("fact.severalMarginal"), [.amount("marginalMonthly")], rules: ["severalMarginal"]) : nil,
                taxCase.extras.contains(.otherIncome) ? fact("banknote.fill", key("fact.otherIncome"), [.amount("sideIncome")], rules: ["otherIncome"]) : nil,
                fact("person.fill.questionmark", key("fact.whoHelps"), rules: isGermany ? ["advisorScope"] : [])
            ].compactMap { $0 }
        }
    }

    private func reason(_ id: String) -> CountryTaxFact? {
        switch id {
        case "wageReplacement", "otherIncome", "incomeBeforeMove":
            return fact("exclamationmark", "tax.eu.reason.\(id)", [.amount("sideIncome")], rules: [id])
        default:
            return fact("exclamationmark", "tax.eu.reason.\(id)", rules: [id])
        }
    }

    private var notes: [CountryTaxFact] {
        taxCase.notes.compactMap { note in
            let sources = note == .familyAbroad ? ["familyAbroad", "taxClassAbroad"] : note == .unemployment ? ["unemployment", "withdraw"] : [note.rawValue]
            let values: [Value] = note == .spouseBenefits ? [.amount("sideIncome")] : []
            return fact(note.icon, key("note.\(note.rawValue)"), values, rules: sources)
        }
    }

    // MARK: Plan

    func title(_ stop: CountryTaxStop) -> CountryTaxFact {
        switch stop {
        case .papers, .worth, .filing, .more: return CountryTaxFact(icon: stop.icon, key: "tax.stop.\(stop.rawValue).title")
        case .advice: return CountryTaxFact(icon: stop.icon, key: "tax.eu.stop.advice")
        case .access: return CountryTaxFact(icon: stop.icon, key: key("stop.access"))
        }
    }

    func subtitle(_ stop: CountryTaxStop) -> CountryTaxFact {
        switch stop {
        case .papers, .more: return CountryTaxFact(icon: "", key: "tax.stop.\(stop.rawValue).subtitle")
        case .worth, .advice, .filing: return CountryTaxFact(icon: "", key: "tax.eu.stop.\(stop.rawValue).subtitle")
        case .access: return CountryTaxFact(icon: "", key: key("stop.access.subtitle"))
        }
    }

    func facts(for stop: CountryTaxStop) -> [CountryTaxFact] {
        switch stop {
        case .papers: return []
        case .advice: return notes
        case .worth: return worth
        case .access: return access
        case .filing: return filing
        case .more: return more
        }
    }

    private var worth: [CountryTaxFact] {
        if isGermany {
            return [
                fact("plusminus", key("worth.count")),
                fact("briefcase.fill", key("worth.lumpSum"), [.amount("workLumpSum")]),
                fact("tram.fill", key("worth.commute"), [.amount("commutePerKm")])
            ].compactMap { $0 }
        }
        return [
            fact("arrow.uturn.backward", key("worth.refund"), [.amount("refundPercent"), .amount("refundMax")]),
            fact("plusminus", key("worth.withdraw"), rules: ["withdraw"]),
            fact("gearshape.fill", key("worth.automatic"), [.dayMonth("filing")], rules: ["automatic"])
        ].compactMap { $0 }
    }

    /// Costs that lower the tax, shown as small tiles.
    var costs: [String] {
        isGermany ? ["commute", "training", "childcare", "housing"] : ["commute", "work", "training", "children"]
    }

    private var access: [CountryTaxFact] {
        if isGermany {
            return [
                fact("globe", key("access.what")),
                fact("envelope.fill", key("access.code"), [.amount("registrationDays")]),
                fact("number", key("access.taxID")),
                taxCase.needsTaxAdviser ? nil : fact("person.2.fill", key("access.help"), rules: ["advisorScope"])
            ].compactMap { $0 }
        }
        return [
            fact("globe", key("access.what")),
            fact("person.text.rectangle.fill", key("access.id")),
            fact("person.2.fill", key("access.help"))
        ].compactMap { $0 }
    }

    private var filing: [CountryTaxFact] {
        let isDuty = taxCase.route == .mustFile
        let isOwn = answers.work == .selfEmployed
        var facts: [CountryTaxFact?] = [fact("calendar", isDuty ? key("filing.until") : "tax.eu.filing.voluntary", [.date(isDuty ? "filing" : "voluntary")])]
        if isDuty {
            if isGermany {
                facts.append(fact("person.2.fill", key(isOwn ? "filing.advisor.own" : "filing.advisor"), [.date("withAdvisor")]))
                if isOwn { facts.append(fact("desktopcomputer", key("filing.own"), rules: ["electronicOnly"])) }
                facts.append(fact("exclamationmark", key("filing.late"), [.amount("lateFeeMonthly")]))
            } else {
                facts.append(fact("doc.fill", key("filing.paper"), [.date("filingOnPaper")]))
                if isOwn { facts.append(fact("doc.text.fill", key("filing.own"), rules: ["forms"])) }
                facts.append(fact("exclamationmark", key("filing.late"), [.amount("latePercent")]))
            }
        }
        if !isOwn { facts.append(fact("tray.full.fill", "tax.eu.filing.data_ready", [.date("dataReady")])) }
        return facts.compactMap { $0 }
    }

    private var more: [CountryTaxFact] {
        [
            fact("clock.fill", key("more.ask"), [.date("filing")], rules: ["extension"]),
            fact("building.columns.fill", key("more.decision"), rules: ["extension"])
        ].compactMap { $0 }
    }

    // MARK: Papers

    var papers: [PaperworkPaper] {
        taxCase.papers.map { index, id in
            PaperworkPaper(id: id, index: index, title: paperTitle(id).text, icon: CountryTaxPapers.icon(id), hint: paperHint(id).text)
        }
    }

    func paperTitle(_ id: String) -> CountryTaxFact {
        switch id {
        case "benefits", "taxID", "socialNumber", "contributions", "work", "children", "housing": return CountryTaxFact(icon: "", key: key("paper.\(id)"))
        case "training", "childcare": return CountryTaxFact(icon: "", key: "tax.paper.\(id)")
        default: return CountryTaxFact(icon: "", key: "tax.eu.paper.\(id)")
        }
    }

    func paperHint(_ id: String) -> CountryTaxFact { CountryTaxFact(icon: "", key: key("paper.\(id).hint"), values: id == "ukraine" ? [year] : []) }
}

extension CountryTaxAnswers.Work {
    var icon: String {
        switch self {
        case .job: return "briefcase.fill"
        case .selfEmployed: return "storefront.fill"
        case .marginal: return "clock.fill"
        case .abroad: return "laptopcomputer"
        case .benefits: return "house.fill"
        }
    }
}

extension CountryTaxAnswers.Extra {
    var icon: String {
        switch self {
        case .secondJob, .severalMarginal: return "square.on.square"
        case .taxClass: return "person.2.fill"
        case .wageReplacement, .unemployment: return "envelope.fill"
        case .sickPay, .selfInsured: return "cross.case.fill"
        case .otherIncome: return "banknote.fill"
        }
    }
}

extension CountryTaxAnswers.Arrival {
    var icon: String {
        switch self {
        case .before: return "house.fill"
        case .thisYear: return "suitcase.fill"
        case .thisYearWithIncome: return "suitcase.rolling.fill"
        }
    }
}

extension CountryTaxAnswers.Family {
    var icon: String {
        switch self {
        case .single: return "person.fill"
        case .here: return "person.2.fill"
        case .abroad: return "globe.europe.africa.fill"
        }
    }
}

extension CountryTaxNote {
    var icon: String {
        switch self {
        case .partYear: return "calendar"
        case .incomeBeforeMove: return "suitcase.fill"
        case .wageReplacement, .unemployment: return "envelope.fill"
        case .selfInsured, .severalMarginal: return "cross.case.fill"
        case .spouseBenefits: return "person.2.fill"
        case .familyAbroad: return "globe.europe.africa.fill"
        case .familySupport: return "arrow.left.arrow.right"
        }
    }
}
