import Foundation
import Testing

/// What Apple and people read about the app has to match what the app does.
struct StoreDeclarationsTests {
    private static let languages = ["uk", "en", "de"]
    private static let storeLocales = ["uk", "en-US", "de-DE"]
    private static let repository = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func storeText(_ locale: String, _ name: String, in folder: String = "fastlane/metadata") throws -> String {
        let url = Self.repository.appendingPathComponent("\(folder)/\(locale)/\(name).txt")
        return try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Permission questions

    @Test(arguments: [
        "NSCameraUsageDescription", "NSPhotoLibraryUsageDescription", "NSFaceIDUsageDescription",
        "NSLocationWhenInUseUsageDescription", "NSCalendarsFullAccessUsageDescription", "NSMicrophoneUsageDescription",
        "NSPhotoLibraryAddUsageDescription", "NSSpeechRecognitionUsageDescription"
    ])
    func permissionQuestionIsAskedInEveryLanguage(key: String) throws {
        let texts = try Self.languages.map { language in
            let path = try #require(Bundle.main.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil, forLocalization: language))
            let table = try #require(NSDictionary(contentsOfFile: path) as? [String: String])
            return try #require(table[key], "\(key) is missing in \(language)")
        }
        #expect(texts.allSatisfy { !$0.isEmpty })
        #expect(Set(texts).count == Self.languages.count, "\(key) is not translated")
    }

    // MARK: Privacy manifest

    @Test func manifestNamesEverythingTheServerKeeps() throws {
        let url = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let manifest = try #require(try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let entries = try #require(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])
        let types = entries.compactMap { $0["NSPrivacyCollectedDataType"] as? String }
            .map { $0.replacingOccurrences(of: "NSPrivacyCollectedDataType", with: "") }

        #expect(types.count == Set(types).count)
        #expect(Set(types) == [
            "Name", "EmailAddress", "PhoneNumber", "PhysicalAddress", "CoarseLocation", "EmailsOrTextMessages",
            "PhotosorVideos", "AudioData", "OtherUserContent", "SearchHistory", "UserID", "DeviceID", "PurchaseHistory",
            "ProductInteraction", "AdvertisingData", "CrashData", "PerformanceData", "OtherDataTypes"
        ])
        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        for entry in entries {
            #expect(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool == true)
            #expect(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
            #expect((entry["NSPrivacyCollectedDataTypePurposes"] as? [String])?.isEmpty == false)
        }
    }

    // MARK: Store texts

    @Test(arguments: storeLocales)
    func storeTextsFitTheLimitsOfApple(locale: String) throws {
        let limits = [
            "name": 30, "subtitle": 30, "promotional_text": 170, "keywords": 100, "description": 4_000, "release_notes": 4_000
        ]
        for (name, limit) in limits {
            let text = try storeText(locale, name)
            #expect(!text.isEmpty, "\(locale)/\(name) is empty")
            #expect(text.count <= limit, "\(locale)/\(name) has \(text.count) characters of \(limit)")
        }
        #expect(try storeText("review_information", "notes").count <= 4_000)
    }

    @Test(arguments: storeLocales)
    func descriptionExplainsTheSubscriptions(locale: String) throws {
        let description = try storeText(locale, "description")
        for part in ["Sweezy Plus", "24", "https://www.sweezy.world/terms", "https://www.sweezy.world/privacy"] {
            #expect(description.contains(part), "\(locale) description has no \(part)")
        }
    }

    @Test func reviewNotesNameEveryProduct() throws {
        let notes = try storeText("review_information", "notes")
        for product in [
            "sweezy_plus_monthly", "sweezy_plus_yearly",
            "sweezy_business_pro_monthly", "sweezy_business_max_monthly", "sweezy_business_boost_7d",
            "sweezy_business_pro_yearly", "sweezy_business_max_yearly"
        ] {
            #expect(notes.contains(product))
        }
        #expect(!notes.localizedCaseInsensitiveContains("no in-app purchases"))
    }

    /// Prices differ by country and the launch price ends, so no store text names them (guideline 2.3.7).
    @Test(arguments: storeLocales)
    func storeTextsNameNoBusinessPrice(locale: String) throws {
        for name in ["subtitle", "promotional_text", "description", "release_notes"] {
            let text = try storeText(locale, name)
            for word in ["80 %", "80%", "90 %", "90%", "CHF 19", "CHF 29", "START80", "START90"] {
                #expect(!text.contains(word), "\(locale)/\(name)")
            }
        }
    }

    @Test(arguments: storeLocales)
    func bothCopiesOfTheStoreTextsAreEqual(locale: String) throws {
        for name in ["name", "subtitle", "keywords", "description", "release_notes"] {
            #expect(try storeText(locale, name) == storeText(locale, name, in: "sweezy/fastlane/metadata"), "\(locale)/\(name)")
        }
    }
}
