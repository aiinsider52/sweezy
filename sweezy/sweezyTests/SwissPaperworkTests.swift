import Foundation
import SwiftUI
import Testing
@testable import sweezy

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    PaperworkDate.calendar.date(from: DateComponents(year: year, month: month, day: day))!
}

struct SwissPaperworkContentTests {
    private let paperwork = SwissPaperwork.load(from: .main)

    @Test func rulesAreBundledAndEveryCantonExists() throws {
        let rules = try #require(paperwork)
        #expect(rules.cantons.count == 8)
        #expect(Set(rules.cantons.map(\.code)).count == rules.cantons.count)
        #expect(rules.cantons.allSatisfy { Canton(rawValue: $0.code) != nil })
        #expect(rules.filingYear == rules.taxYear + 1)
        #expect(PaperworkDate.parse(rules.checkedOn) != nil)
    }

    @Test func everyDateHasASourceAndEveryTextThreeLanguages() throws {
        let rules = try #require(paperwork)
        for canton in rules.cantons {
            let dates = [canton.tax.filing, canton.tax.filingSelfEmployed, canton.tax.tolerance, canton.premium.deadline].compactMap { $0 }
            #expect(dates.allSatisfy { PaperworkDate.parse($0) != nil }, "\(canton.code) has a broken date")
            let urls = [canton.tax.source, canton.tax.extensionSource, canton.tax.voluntaryURL, canton.tax.protectionSource, canton.premium.url, canton.premium.source].compactMap { $0 }
            #expect(urls.allSatisfy { $0.scheme == "https" }, "\(canton.code) needs https sources")
            let texts = [canton.tax.extensionText, canton.tax.late, canton.tax.protectionNote, canton.premium.text].compactMap { $0 }
            #expect(texts.allSatisfy { !$0.uk.isEmpty && !$0.en.isEmpty && !$0.de.isEmpty }, "\(canton.code) has an empty translation")
        }
    }

    @Test func oldRulesStopBeingShownAsCurrent() throws {
        let rules = try #require(paperwork)
        #expect(rules.isCurrent(on: day(2027, 3, 1)))
        #expect(rules.isCurrent(on: day(2027, 12, 31)))
        #expect(!rules.isCurrent(on: day(2028, 1, 1)))
    }

    @Test func screensHaveTheirTextsInEveryLanguage() throws {
        var keys: [String] = []
        for route in TaxRoute.allCases { keys += ["tax.result.\(route.rawValue).title", "tax.result.\(route.rawValue).text"] }
        for stop in TaxPlanStop.allCases { keys += ["tax.stop.\(stop.rawValue).title", "tax.stop.\(stop.rawValue).subtitle"] }
        for paper in TaxPapers.ids { keys.append("tax.paper.\(paper)") }
        for work in TaxAnswers.Work.allCases { keys.append("tax.work.\(work.rawValue)") }
        for permit in TaxAnswers.Permit.allCases { keys.append("tax.permit.\(permit.rawValue)") }
        for state in ["published", "rule", "previous_year", "on_form", "passed", "tolerance"] { keys.append("tax.date.\(state)") }
        keys += ["kk.switch.midYear.who", "kk.switch.newYear.who", "paperwork.days.one", "paperwork.days.few", "paperwork.days.many"]
        for language in ["uk", "de", "en"] {
            let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            for key in keys {
                #expect(bundle.localizedString(forKey: key, value: "?", table: nil) != "?", "\(key) is missing in \(language)")
            }
        }
    }
}

struct TaxRouteTests {
    @Test func settledPeopleAndSelfEmployedFileEveryYear() {
        #expect(TaxAnswers(permit: .c).route == .ordinary)
        #expect(TaxAnswers(permit: .s, spouseSettled: true).route == .ordinary)
        #expect(TaxAnswers(permit: .b, work: .selfEmployed).route == .ordinary)
    }

    @Test func highSalaryOrOtherIncomeMakesItRequired() {
        #expect(TaxAnswers(permit: .b, salaryAtLeast120k: true).route == .required)
        #expect(TaxAnswers(permit: .s, otherIncomeOrAssets: true).route == .required)
    }

    @Test func everyoneElseTaxedAtSourceMayChoose() {
        #expect(TaxAnswers(permit: .s).route == .voluntary)
        #expect(TaxAnswers(permit: .other).route == .voluntary)
    }

    @Test func withoutASalaryWeDoNotGuess() {
        #expect(TaxAnswers(permit: .s, work: TaxAnswers.Work.none, otherIncomeOrAssets: true).route == .ask)
    }

    @Test func deadlinesFollowTheCantonAndTheKindOfWork() throws {
        let rules = try #require(SwissPaperwork.load(from: .main))
        #expect(rules.taxDeadline(for: TaxAnswers(permit: .c), canton: .bern) == day(2027, 3, 15))
        #expect(rules.taxDeadline(for: TaxAnswers(permit: .c, work: .selfEmployed), canton: .bern) == day(2027, 5, 15))
        #expect(rules.taxDeadline(for: TaxAnswers(permit: .s), canton: .bern) == day(2027, 3, 31))
        #expect(rules.taxDeadline(for: TaxAnswers(permit: .c), canton: .zug) == nil, "unchecked cantons must not show a date")
        #expect(rules.taxDeadline(for: TaxAnswers(permit: .s, work: TaxAnswers.Work.none), canton: .zurich) == nil)
    }
}

struct InsuranceSwitchWindowTests {
    @Test func nextTwoWindowsComeInOrder() {
        let windows = InsuranceSwitchWindow.upcoming(from: day(2026, 12, 22))
        #expect(windows.map(\.kind) == [.midYear, .newYear])
        #expect(windows[0].letterBy == day(2027, 3, 31))
        #expect(windows[0].endsOn == day(2027, 6, 30))
        #expect(windows[0].startsOn == day(2027, 7, 1))
        #expect(windows[1].letterBy == day(2027, 11, 30))
        #expect(windows[1].startsOn == day(2028, 1, 1))
    }

    @Test func afterMarchTheNovemberWindowIsFirst() {
        let windows = InsuranceSwitchWindow.upcoming(from: day(2027, 4, 1))
        #expect(windows.map(\.kind) == [.newYear, .midYear])
        #expect(windows[1].letterBy == day(2028, 3, 31))
    }

    @Test func theLastDayStillCounts() {
        #expect(InsuranceSwitchWindow.next(.midYear, from: day(2027, 3, 31))?.letterBy == day(2027, 3, 31))
    }

    @Test func weekendDeadlinesMoveToTheWorkingDayBefore() {
        // The federal office gave Friday 28 November 2025, because the 30th was a Sunday.
        #expect(InsuranceSwitchWindow.next(.newYear, from: day(2025, 10, 1))?.letterBy == day(2025, 11, 28))
    }
}

@MainActor
struct PaperworkStoreTests {
    @Test func answersAndCantonAreRemembered() {
        let name = "paperwork-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let store = PaperworkStore(defaults: defaults)
        #expect(store.savedAnswers == nil)
        #expect(store.canton(for: nil) == .zurich)
        store.save(TaxAnswers(permit: .b, work: .selfEmployed))
        store.choose(.geneva, profile: nil)
        let reopened = PaperworkStore(defaults: defaults)
        #expect(reopened.savedAnswers == TaxAnswers(permit: .b, work: .selfEmployed))
        #expect(reopened.canton(for: nil) == .geneva)
    }

    @Test func theSameReminderIsNotAddedTwice() {
        let item = ExpiryItem(origin: .personal(UUID()), kind: .tax, title: "Tax return 2026", date: day(2027, 3, 31))
        #expect(PaperworkReminderButton.isSaved(title: "Tax return 2026", date: day(2027, 3, 31), in: [item]))
        #expect(!PaperworkReminderButton.isSaved(title: "Tax return 2026", date: day(2027, 4, 30), in: [item]))
    }
}

struct PaperworkLetterTests {
    private func templates() throws -> [DocumentTemplate] {
        let url = try #require(Bundle.main.url(forResource: "templates_dach", withExtension: "json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([DocumentTemplate].self, from: Data(contentsOf: url))
    }

    @Test func everyLetterExistsInThreeLanguagesWithTheSameGermanText() throws {
        let all = try templates()
        for group in ["health_insurance_termination_ch", "tax_extension_ch", "voluntary_tax_return_ch"] {
            let letters = all.filter { $0.tags.contains("group:\(group)") }
            #expect(Set(letters.map(\.language)) == ["uk", "de", "en"], "\(group) needs three forms")
            #expect(Set(letters.map(\.content)).count == 1, "\(group) must produce one German letter")
            for letter in letters {
                for placeholder in letter.placeholders {
                    #expect(letter.content.contains("{{\(placeholder.id)}}"), "\(placeholder.id) is asked for but unused")
                }
            }
        }
        for letter in [PaperworkLetter.insuranceCancellation, .taxExtension, .voluntaryTaxRequest] {
            #expect(letter.template(in: all) != nil)
        }
    }

    @Test func datesDoNotEndWithAFullStop() {
        #expect(!PaperworkDate.full(day(2027, 3, 31)).hasSuffix("."))
    }

    @Test func knownValuesAreFilledIn() {
        let values = PaperworkLetter.commonValues(for: nil, today: day(2027, 1, 5))
        #expect(values["DATE"] == "2027-01-05")
        #expect(values["YOUR_NAME"] == nil)
        #expect(PaperworkDate.iso(day(2027, 6, 30)) == "2027-06-30")
    }
}

struct RoadTests {
    private let road = RoadGeometry(count: 4, rowHeight: 124, inset: 32, size: CGSize(width: 361, height: 646))

    @Test func theRoadReachesEveryStopWhenItsMarkPopsUp() throws {
        let frames = RoadTimeline.frames(for: road)
        let duration = RoadTimeline.end(stops: 4) - RoadTimeline.start
        for index in 0..<4 {
            let time = (RoadTimeline.arrival(at: index) - RoadTimeline.start) / duration
            let frame = try #require(frames.min { abs($0.time - time) < abs($1.time - time) })
            let stop = road.stop(index)
            #expect(abs(frame.time - time) < 0.001)
            #expect(hypot(frame.point.x - stop.x, frame.point.y - stop.y) < 1, "stop \(index) is out of step")
        }
    }

    @Test func theRoadOnlyMovesForward() {
        let frames = RoadTimeline.frames(for: road)
        #expect(frames.first?.time == 0 && frames.first?.distance == 0)
        #expect(abs((frames.last?.time ?? 0) - 1) < 0.0001 && abs((frames.last?.distance ?? 0) - 1) < 0.0001)
        #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.time < $1.time && $0.distance <= $1.distance })
    }

    @Test func theWholeRunIsShort() {
        #expect(RoadTimeline.end(stops: 4) < 1.8, "People should not have to wait for the plan")
        #expect(RoadTimeline.frames(for: RoadGeometry(count: 0, rowHeight: 124, inset: 32, size: .zero)).isEmpty)
    }
}
