import Foundation

extension SwissPaperwork {
    /// Up to which yearly income the canton still pays a part of the health insurance premium.
    /// The canton looks at the income after deductions, taken from the tax return.
    /// The figures are for adults over 25; `how` in the JSON says how each row was read or calculated.
    struct IncomeLimits: Decodable, Hashable {
        /// Year of the premium the limits belong to.
        let year: Int
        /// CHF a year for one adult with 0, 1, 2... children, in the region of the canton with the lowest limit.
        let single: [Int]
        /// The same for two adults.
        let couple: [Int]
        /// The region with the highest limit, where the canton has more than one.
        let singleTop: [Int]?
        let coupleTop: [Int]?
        let source: URL

        init(year: Int, single: [Int], couple: [Int], singleTop: [Int]? = nil, coupleTop: [Int]? = nil, source: URL) {
            self.year = year
            self.single = single
            self.couple = couple
            self.singleTop = singleTop
            self.coupleTop = coupleTop
            self.source = source
        }

        /// A family with more children than the table has gets the last row: its own limit can only be higher.
        func yearlyLimit(adults: Int, children: Int) -> Int? { value(in: adults > 1 ? couple : single, children: children) }

        func highestYearlyLimit(adults: Int, children: Int) -> Int? {
            value(in: adults > 1 ? coupleTop ?? couple : singleTop ?? single, children: children)
        }

        func covers(adults: Int, children: Int) -> Bool { (adults > 1 ? couple : single).indices.contains(children) }

        private func value(in row: [Int], children: Int) -> Int? { row.isEmpty ? nil : row[min(max(children, 0), row.count - 1)] }
    }

    /// Where to apply in a canton whose dates were not checked.
    struct PremiumOffice: Decodable, Hashable {
        let code: String
        let office: String
        let url: URL
        /// The link is the federal list of offices, because the canton's own page could not be checked (Thurgau).
        let isList: Bool?
        let limits: IncomeLimits?
    }

    func incomeLimits(for canton: Canton) -> IncomeLimits? {
        rules(for: canton)?.premium.limits ?? premiumOffice(for: canton)?.limits
    }
}

/// A first guess whether the canton will help to pay the health insurance. The canton decides.
struct PremiumReductionCheck: Equatable {
    static let incomeStep = 100
    static let highestIncome = 15_000
    static let mostChildren = 5
    /// People know their salary before deductions, the canton uses the income after them. Bern, Lucerne and St. Gallen
    /// count 75% of the gross salary of people taxed at source, so a salary a third above the limit can still fit.
    static let deductionRoom = 1 / 0.75

    enum Verdict: String, CaseIterable {
        case likely, maybe, unlikely
        /// Receives social assistance: the social service has the answer, not the income.
        case socialAssistance
        /// No checked limit for this canton.
        case unknown
    }

    /// Before deductions, everyone in the household together, CHF a month.
    var monthlyIncome = 4_000
    var adults = 1
    var children = 0
    var receivesSocialAssistance = false

    /// For showing next to a monthly income, rounded down to tens.
    func monthlyLimit(_ limits: SwissPaperwork.IncomeLimits?) -> Int? {
        limits?.yearlyLimit(adults: adults, children: children).map { $0 / 120 * 10 }
    }

    /// Where "maybe" ends on the scale that `monthlyLimit` starts, CHF a month.
    func monthlyMaybeLimit(_ limits: SwissPaperwork.IncomeLimits?) -> Int? {
        limits?.highestYearlyLimit(adults: adults, children: children).map { Int((Double($0) * Self.deductionRoom / 12).rounded()) }
    }

    func verdict(_ limits: SwissPaperwork.IncomeLimits?) -> Verdict {
        if receivesSocialAssistance { return .socialAssistance }
        guard let limits, let limit = limits.yearlyLimit(adults: adults, children: children),
              let maybe = monthlyMaybeLimit(limits) else { return .unknown }
        if monthlyIncome * 12 <= limit { return .likely }
        // More children than in the table: the real limit is higher than the one we know, so never say no.
        return monthlyIncome <= maybe || !limits.covers(adults: adults, children: children) ? .maybe : .unlikely
    }
}
