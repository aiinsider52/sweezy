import Foundation
import Testing
@testable import sweezy

struct PremiumReductionCheckTests {
    private let limits = SwissPaperwork.IncomeLimits(
        year: 2027, single: [48_000, 60_000], couple: [72_000, 84_000, 96_000], singleTop: [54_000, 66_000], source: URL(string: "https://example.org")!
    )

    private func verdict(_ income: Int, adults: Int = 1, children: Int = 0, social: Bool = false) -> PremiumReductionCheck.Verdict {
        PremiumReductionCheck(monthlyIncome: income, adults: adults, children: children, receivesSocialAssistance: social).verdict(limits)
    }

    /// The old calculator compared a monthly salary with a yearly limit and promised money at 10 000 a month.
    @Test func monthlyIncomeIsComparedWithTheYearlyLimit() {
        #expect(verdict(10_000) == .unlikely)
        #expect(verdict(4_000) == .likely)
    }

    @Test func aSalaryJustAboveTheLimitMayStillFit() {
        #expect(verdict(4_100) == .maybe)
        #expect(verdict(6_000) == .maybe)
        #expect(verdict(6_100) == .unlikely)
    }

    @Test func theHouseholdDecidesWhichLimitCounts() {
        #expect(verdict(5_000, children: 1) == .likely)
        #expect(verdict(6_000, adults: 2) == .likely)
        #expect(verdict(8_000, adults: 2, children: 2) == .likely)
    }

    @Test func moreChildrenThanInTheTableNeverMeanNo() {
        #expect(verdict(5_000, children: 4) == .likely)
        #expect(verdict(15_000, children: 4) == .maybe)
    }

    @Test func aCantonWithoutCheckedLimitsGetsNoGuess() {
        #expect(PremiumReductionCheck().verdict(nil) == .unknown)
        #expect(PremiumReductionCheck().monthlyLimit(nil) == nil)
    }

    @Test func socialAssistanceComesBeforeTheIncome() {
        #expect(verdict(1_000, social: true) == .socialAssistance)
        #expect(verdict(15_000, children: 5, social: true) == .socialAssistance)
    }

    @Test func theShownLimitIsNeverAboveTheRealOne() throws {
        let shown = try #require(PremiumReductionCheck(children: 0).monthlyLimit(.init(year: 2027, single: [50_000], couple: [], source: limits.source)))
        #expect(shown == 4_160)
    }
}

struct PremiumReductionContentTests {
    private let paperwork = SwissPaperwork.load(from: .main)

    @Test func everyCantonLeadsToAnOffice() throws {
        let rules = try #require(paperwork)
        for canton in Canton.allCases {
            let url = rules.rules(for: canton)?.premium.url ?? rules.premiumOffice(for: canton)?.url
            #expect(url?.scheme == "https", "\(canton.rawValue) has nowhere to apply")
        }
    }

    @Test func limitsAreYearlyAndGrowWithTheFamily() throws {
        let rules = try #require(paperwork)
        let all = Canton.allCases.compactMap { canton in rules.incomeLimits(for: canton).map { (canton.rawValue, $0) } }
        #expect(all.count >= 5)
        for (code, limits) in all {
            #expect(limits.source.scheme == "https", "\(code)")
            #expect((rules.taxYear...rules.filingYear).contains(limits.year), "\(code) uses limits of another year")
            for row in [limits.single, limits.couple] {
                #expect(row == row.sorted(), "\(code): a bigger family has a lower limit")
                #expect(row.allSatisfy { (20_000...200_000).contains($0) }, "\(code) does not look like a yearly amount")
            }
            #expect(limits.single.count == limits.couple.count && limits.single.count >= 4, "\(code)")
            for (single, couple) in zip(limits.single, limits.couple) { #expect(couple >= single, "\(code)") }
            for (low, top) in [(limits.single, limits.singleTop), (limits.couple, limits.coupleTop)] {
                guard let top else { continue }
                #expect(top.count == low.count && zip(low, top).allSatisfy { $0 <= $1 }, "\(code): the regions are swapped")
            }
        }
    }

    /// Zurich's table for 2027, adults over 25: one adult, region 3 up to 50'570 and region 1 up to 59'420 a year.
    @Test func zurichAnswersAsItsTableSays() throws {
        let zurich = try #require(paperwork?.incomeLimits(for: .zurich))
        #expect(PremiumReductionCheck(monthlyIncome: 4_200).verdict(zurich) == .likely)
        #expect(PremiumReductionCheck(monthlyIncome: 4_300).verdict(zurich) == .maybe)
        #expect(PremiumReductionCheck(monthlyIncome: 10_000).verdict(zurich) == .unlikely)
        #expect(PremiumReductionCheck(monthlyIncome: 8_000, adults: 2, children: 2).verdict(zurich) == .likely)
    }

    @Test func everyAnswerIsTranslated() throws {
        var keys = PremiumReductionCheck.Verdict.allCases.flatMap { ["calculator.verdict.\($0.rawValue).title", "calculator.verdict.\($0.rawValue).text"] }
        keys += ["calculator.heading", "calculator.adults", "calculator.children", "calculator.income.title", "calculator.income.hint",
                 "calculator.social.subtitle", "calculator.limit", "calculator.rules", "calculator.disclaimer", "kk.subsidy.canton_decides"]
        for language in ["uk", "de", "en"] {
            let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
            for key in keys {
                #expect(bundle.localizedString(forKey: key, value: "?", table: nil) != "?", "\(key) is missing in \(language)")
            }
        }
    }
}
