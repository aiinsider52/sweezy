import Foundation
import Testing
@testable import sweezy

@MainActor
struct AIConsentTests {
    private func withDefaults(_ check: (UserDefaults) throws -> Void) throws {
        let suite = "ai-consent-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try check(defaults)
    }

    @Test func nothingIsSentUntilThePersonAgrees() throws {
        try withDefaults { defaults in
            let consent = AIConsent(defaults: defaults, key: { "me" })
            var sent = 0
            consent.beforeSending { sent += 1 }
            #expect(consent.isAsking)
            #expect(sent == 0)

            consent.accept()
            #expect(sent == 1)
            #expect(consent.isGiven)

            // Another screen has its own object and must not ask again.
            let next = AIConsent(defaults: defaults, key: { "me" })
            next.beforeSending { sent += 1 }
            #expect(!next.isAsking)
            #expect(sent == 2)
        }
    }

    @Test func cancellingSendsNothingAndAsksAgainNextTime() throws {
        try withDefaults { defaults in
            let consent = AIConsent(defaults: defaults, key: { "me" })
            var sent: [String] = []
            consent.beforeSending { sent.append("first") }
            consent.decline()
            consent.isAsking = false
            #expect(sent.isEmpty)
            #expect(!consent.isGiven)

            consent.beforeSending { sent.append("second") }
            #expect(consent.isAsking)
            consent.accept()
            #expect(sent == ["second"])
        }
    }

    @Test func everyAccountIsAskedForItself() throws {
        try withDefaults { defaults in
            var account = "olena"
            let consent = AIConsent(defaults: defaults, key: { account })
            consent.accept()
            #expect(consent.isGiven)
            account = "taras"
            #expect(!consent.isGiven)
        }
        #expect(LocalPersonalData.isPersonal(AIConsent.accountKey), "the answer goes with the rest of the person's data")
    }

    @Test func theTextsNameOpenAIInEveryLanguage() throws {
        for language in ["uk", "en", "de"] {
            let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
            for key in ["ai.consent.title", "ai.consent.text", "letters.privacy"] {
                #expect(bundle.localizedString(forKey: key, value: "?", table: nil).contains("OpenAI"), "\(key) in \(language)")
            }
            for key in ["letters.scanned.text", "letters.scanned.explain"] {
                #expect(bundle.localizedString(forKey: key, value: "?", table: nil) != "?", "\(key) is missing in \(language)")
            }
        }
    }
}
