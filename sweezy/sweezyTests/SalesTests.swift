import Foundation
import Testing
@testable import sweezy

/// The version without sales: what a person reads must not offer to buy anything.
@MainActor
struct SalesTests {
    @Test func nothingIsForSaleInThisVersion() {
        #expect(!Sales.isOpen)
        #expect(SubscriptionManager.shared.hasFreeExtras)
    }

    @Test func limitsAreExplainedWithoutSelling() throws {
        let words = ["plus", "pro ", "chf", "abo", "підписк", "план", "subscri", "upgrade", "gratis", "безкоштовн", "купи", "buy", "kauf"]
        for locale in ["uk", "de", "en"] {
            let path = try #require(Bundle.main.path(forResource: locale, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            for key in ["tries", "trainer", "listings", "other"].flatMap({ ["limit.\($0).title", "limit.\($0).text"] }) + ["limit.close", "api.error.limit", "business.full.no_sale", "letters.free_note.only"] {
                let text = bundle.localizedString(forKey: key, value: nil, table: nil)
                #expect(text != key, "\(locale) \(key)")
                for word in words { #expect(!text.lowercased().contains(word), "\(locale) \(key): \(text)") }
            }
        }
    }

    @Test func aServerLimitDoesNotNameAPlan() {
        for code in ["plus_required", "business_plan_required"] {
            #expect(APIErrorText.message(status: 402, data: Data(#"{"detail":{"code":"\#(code)"}}"#.utf8)) == "api.error.limit".localized)
        }
        #expect(APIErrorText.message(status: 402, data: nil) == "api.error.limit".localized)
    }

    @Test func fullPlanSaysTheNumberOnly() throws {
        let note = try #require(BusinessPlanNote("business.service.full", used: 5, limit: 5))
        #expect(note.text == "business.full.no_sale".localized(with: "5"))
    }

    @Test func fullWeekOfConversationsSaysWhenThereAreMore() {
        #expect(TrainerObstacle.weekUsedUp(plusDaily: 3).text == "limit.trainer.text".localized)
    }
}
