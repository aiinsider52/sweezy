import Foundation
import Testing
@testable import sweezy

/// The server sends its dates in English with Markdown; the app shows its own words for the ones it knows.
struct MomentTextTests {
    private func moment(_ key: String) throws -> SwissMoment {
        let json = #"{"id":"1","key":"\#(key)","title":"Server title","description_md":"Pay **by 31 December**.","starts_at":"2026-11-01T00:00:00Z","ends_at":"2026-12-31T00:00:00Z"}"#
        return try JSONDecoder().decode(SwissMoment.self, from: Data(json.utf8))
    }

    @Test(arguments: ["kk_switching", "tax_season_b", "quellensteuer_recalc", "school_registration", "end_of_year_deductions", "c_permit_eligibility"])
    func knownDatesAreTranslatedEverywhere(key: String) throws {
        for locale in ["uk", "de", "en"] {
            let path = try #require(Bundle.main.path(forResource: locale, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            for part in ["title", "text"] {
                let name = "moment.\(key).\(part)"
                let text = bundle.localizedString(forKey: name, value: nil, table: nil)
                #expect(text != name && !text.contains("**"), "\(locale) \(name)")
            }
        }
        #expect(try moment(key).localizedTitle != "Server title")
    }

    @Test func unknownDatesKeepTheServerTextWithoutMarkdown() throws {
        let unknown = try moment("something_new")
        #expect(unknown.localizedTitle == "Server title")
        #expect(unknown.localizedText == "Pay by 31 December.")
    }
}
