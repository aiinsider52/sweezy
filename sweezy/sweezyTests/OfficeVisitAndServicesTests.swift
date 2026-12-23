import Foundation
import Testing
@testable import sweezy

struct OfficeVisitCatalogTests {
    @Test func everyCountryHasRegistrationResidenceAndJobOffices() {
        for country in ResidenceCountry.allCases {
            let offices = OfficeVisitCatalog.offices(for: country)
            #expect(offices.count >= 3, "\(country) needs at least three offices")
        }
    }

    @Test func officesAreCompleteInAllLanguages() {
        let ids = OfficeVisitCatalog.all.map(\.id)
        #expect(Set(ids).count == ids.count, "office ids must be unique")
        for office in OfficeVisitCatalog.all {
            #expect(office.documents.count >= 3, "\(office.id) needs a document list")
            #expect(!office.tips.isEmpty)
            #expect(office.sourceURL.scheme == "https")
            let texts = [office.title, office.purpose] + office.documents + office.tips + office.allPhrases.map(\.meaning)
            for text in texts {
                #expect(!text.uk.isEmpty && !text.en.isEmpty && !text.de.isEmpty, "\(office.id) has an empty translation")
            }
            #expect(office.allPhrases.count > OfficeVisitCatalog.commonPhrases.count, "\(office.id) needs its own phrase")
        }
    }

    @Test func phrasesUseAGermanVoiceForTheCountry() {
        #expect(OfficeVisitCatalog.offices(for: .austria).allSatisfy { $0.speechLanguage == "de-AT" })
        #expect(OfficeVisitCatalog.offices(for: .germany).allSatisfy { $0.speechLanguage == "de-DE" })
        #expect(OfficeVisitCatalog.offices(for: .switzerland).allSatisfy { $0.speechLanguage == "de-CH" })
    }

    @Test func mapQueryUsesTheFirstNativeName() {
        let office = OfficeVisitCatalog.all.first { $0.id == "de-buergeramt" }
        #expect(office?.mapQuery == "Bürgeramt")
    }

    @Test func checklistTicksPersistAndReset() {
        let defaults = UserDefaults(suiteName: "office-visit-tests-\(UUID().uuidString)")!
        let store = OfficeChecklistStore(defaults: defaults)
        store.toggle("de-buergeramt", 0)
        store.toggle("de-buergeramt", 2)
        #expect(store.count("de-buergeramt") == 2)

        let reloaded = OfficeChecklistStore(defaults: defaults)
        #expect(reloaded.isChecked("de-buergeramt", 2))
        reloaded.toggle("de-buergeramt", 2)
        #expect(!reloaded.isChecked("de-buergeramt", 2))
        reloaded.reset("de-buergeramt")
        #expect(reloaded.count("de-buergeramt") == 0)
    }
}

@MainActor
struct UsefulServicesTests {
    @Test func bundledListCoversEveryCountryWithHttpsLinks() {
        let store = UsefulServicesStore(defaults: UserDefaults(suiteName: "services-\(UUID().uuidString)")!)
        for country in ResidenceCountry.allCases {
            #expect(!store.services(for: country).isEmpty, "\(country) has no services")
        }
        #expect(UsefulServicesStore.bundled.allSatisfy { $0.url.scheme == "https" })
        #expect(UsefulServicesStore.bundled.allSatisfy { !$0.isPartner }, "bundled links are neutral until partner deals exist")
    }

    @Test func remoteFeedDecodesAndRejectsUnsafeLinks() {
        let good = """
        {"version":1,"services":[{"id":"x","country":"ALL","category":"transfer","title":{"uk":"Т","en":"T"},"subtitle":{"en":"S"},"url":"https://example.org/x","is_partner":true}]}
        """
        let feed = UsefulServicesStore.decode(Data(good.utf8))
        #expect(feed?.services.first?.isPartner == true)
        #expect(feed?.services.first?.applies(to: .austria) == true)

        let insecure = good.replacingOccurrences(of: "https://", with: "http://")
        #expect(UsefulServicesStore.decode(Data(insecure.utf8)) == nil)
        #expect(UsefulServicesStore.decode(Data(#"{"version":1,"services":[]}"#.utf8)) == nil)
        #expect(UsefulServicesStore.decode(Data("not json".utf8)) == nil)
    }

    @Test func localizedTextFallsBackToEnglish() {
        let service = UsefulService(id: "x", country: "CH", category: "insurance", title: ["en": "Compare"], subtitle: [:], url: URL(string: "https://example.org")!, isPartner: false)
        #expect(service.localized(service.title) == "Compare")
        #expect(service.localized(service.subtitle) == "")
    }
}

struct LetterGrowthTests {
    private func explanation(category: String) -> LetterExplanation {
        LetterExplanation(sender: "Steueramt", senderAddress: nil, category: category, title: "t", summary: "s", whatTheyWant: "w", urgency: "high", deadline: "2027-01-31", deadlineLabel: nil, amount: nil, currency: nil, steps: [], replyLetter: nil, replyLanguage: nil, specialist: nil, warnings: [])
    }

    @Test func taxLettersBecomeTaxDeadlinesAndOthersStayPersonal() {
        #expect(explanation(category: "tax").deadlineKind == .tax)
        // Insurance and migration letters must not overwrite the insurance or permit expiry.
        #expect(explanation(category: "insurance").deadlineKind == .other)
        #expect(explanation(category: "migration").deadlineKind == .other)
        #expect(explanation(category: "unknown").deadlineKind == .other)
    }

    @Test func reviewPromptAfterUsefulLetterOncePerVersion() {
        #expect(AppReviewManager.shouldPromptAfterLetter(count: 1, lastPromptVersion: nil, currentVersion: "2.5"))
        #expect(!AppReviewManager.shouldPromptAfterLetter(count: 2, lastPromptVersion: "2.5", currentVersion: "2.5"))
        #expect(AppReviewManager.shouldPromptAfterLetter(count: 5, lastPromptVersion: "2.4", currentVersion: "2.5"))
        #expect(!AppReviewManager.shouldPromptAfterLetter(count: 0, lastPromptVersion: nil, currentVersion: "2.5"))
    }

    @Test func curatedEventDecodesWebsiteContactAndZonelessDates() throws {
        let json = #"{"id":"e1","title":"Bellevue Noël","description":"Ярмарок","canton":"ZH","city":"Zürich","category":"culture","contact_type":"website","website_url":"https://bellevuenoel.ch/","starts_at":"2026-11-19T09:00:00","ends_at":"2026-12-23T22:00:00Z","organizer_name":"Sweezy","is_free":true}"#
        let event = try JSONDecoder().decode(EventListing.self, from: Data(json.utf8))
        #expect(event.contactType == .website)
        #expect(event.contactValue == "https://bellevuenoel.ch/")
        #expect(event.startsAt == ISO8601DateFormatter().date(from: "2026-11-19T09:00:00Z"))
        #expect(event.endsAt == ISO8601DateFormatter().date(from: "2026-12-23T22:00:00Z"))
        #expect(!ContactType.userSelectable.contains(.website))
    }

    @Test func eventCoverPhotoIsHttpsOnly() throws {
        let base = #"{"id":"e2","title":"Market","description":"Ярмарок","canton":"ZH","city":"Zürich","category":"culture","contact_type":"website","organizer_name":"X","starts_at":"2026-11-19T09:00:00Z""#
        let withPhoto = try JSONDecoder().decode(EventListing.self, from: Data((base + #","image_url":"https://www.sweezy.world/event-photos/zurich-polarzauber.webp","image_credit":"A · CC BY-SA 4.0"}"#).utf8))
        #expect(withPhoto.imageURL?.absoluteString == "https://www.sweezy.world/event-photos/zurich-polarzauber.webp")
        #expect(withPhoto.imageCredit == "A · CC BY-SA 4.0")
        let insecure = try JSONDecoder().decode(EventListing.self, from: Data((base + #","image_url":"http://example.org/a.jpg","image_credit":""}"#).utf8))
        #expect(insecure.imageURL == nil)
        #expect(insecure.imageCredit == nil)
        let none = try JSONDecoder().decode(EventListing.self, from: Data((base + "}").utf8))
        #expect(none.imageURL == nil)
    }

    @Test func authorPricePhrasesFollowAppLanguage() {
        #expect(ServiceListing.localizedPriceInfo("За домовленістю") == "journey.marketplace.negotiable_price".localized)
        #expect(ServiceListing.localizedPriceInfo(" Kostenlos! ") == "marketplace.price.free".localized)
        #expect(ServiceListing.localizedPriceInfo("50 CHF / год") == "50 CHF / год")
    }
}
