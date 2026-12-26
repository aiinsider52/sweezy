import Foundation
import Testing
import UIKit
@testable import sweezy

/// The scenes and texts that come with the app.
struct TrainerContentTests {
    private let content = TrainerContent.shared
    private struct Place: CustomStringConvertible { let scene: TrainerScene; let level: TrainerLevel; var description: String { "\(scene) \(level)" } }
    private static let places = TrainerScene.allCases.flatMap { scene in TrainerLevel.allCases.map { Place(scene: scene, level: $0) } }

    @Test func everySceneHasFourLevelsWithFivePhrases() {
        #expect(content.scenes.map(\.id) == TrainerScene.allCases)
        for place in Self.places {
            #expect(content.phrases(place.scene, place.level).count == 5, "\(place)")
            for language in AppLanguage.allCases {
                #expect(!content.goal(place.scene, place.level, language: language).isEmpty, "\(place) \(language)")
                let opening = content.opening(TrainerTopic(scene: place.scene, level: place.level), language: language)
                #expect(!opening.text.isEmpty && opening.translation.isEmpty == (language == .de), "\(place) \(language)")
                #expect(opening.text.count <= TrainerAPI.longestPartnerLine)
            }
        }
    }

    @Test func everyPhraseMakesFairTasks() {
        for place in Self.places {
            let phrases = content.phrases(place.scene, place.level)
            #expect(Set(phrases.map(\.gap)).count == 5, "\(place)")
            #expect(phrases.filter { $0.order != false }.count >= 3, "\(place)")
            for phrase in phrases {
                #expect(phrase.de.range(ofOnlyWord: phrase.gap) != nil, "\(phrase.de)")
                #expect(!phrase.uk.isEmpty && !phrase.en.isEmpty && !phrase.situation.isEmpty, "\(phrase.de)")
                // The German app shows this line instead of a translation, so it must not give the word away.
                #expect(!phrase.situation.spokenWords.contains(phrase.gap.lowercased()), "\(phrase.situation)")
                // At least two other words must be left to choose from.
                #expect(phrases.filter { $0.gap != phrase.gap && !(phrase.not ?? []).contains($0.gap) }.count >= 2, "\(phrase.de)")
                #expect((phrase.not ?? []).allSatisfy { word in word != phrase.gap && phrases.contains { $0.gap == word } }, "\(phrase.de)")
                if phrase.order != false { #expect(TrainerTaskBuilder.orderLength.contains(phrase.de.orderTiles.count), "\(phrase.de)") }
                for order in phrase.orders ?? [] {
                    #expect(order.spokenWords.sorted() == phrase.de.spokenWords.sorted(), "\(order)")
                    #expect(order.spokenWords != phrase.de.spokenWords, "\(order)")
                }
            }
        }
    }

    /// The critic of the design found these two right orders.
    @Test func otherRightOrdersAreAccepted() throws {
        let pairs = [("Ich möchte die Wohnung gern mieten.", "Ich möchte gern die Wohnung mieten"),
                     ("Ich bin gegen Penicillin allergisch.", "Ich bin allergisch gegen Penicillin"),
                     ("Die Schmerzen sind in der Nacht stärker.", "Die Schmerzen sind stärker in der Nacht")]
        for (sentence, other) in pairs {
            let phrase = try #require(Self.places.flatMap { content.phrases($0.scene, $0.level) }.first { $0.de == sentence })
            let task = TrainerTask(kind: .order, german: phrase.de, answer: phrase.de, accepted: phrase.orders ?? [])
            #expect(task.check(order: other.orderTiles) == .right)
        }
    }

    /// In Switzerland there is no "ß". A word that needs it in Germany would look wrong there, so the scenes have none.
    @Test func noWordIsSpelledDifferentlyInGermany() throws {
        let needsSharpS = ["gross", "grösse", "strasse", "heiss", "weiss", "ausser", "aussen", "draussen", "fuss", "gemäss", "mässig", "spass", "grüss", "schliess", "heisst", "massnahm", "bloss", "süss", "flüssig"]
        for place in Self.places {
            for phrase in content.phrases(place.scene, place.level) {
                let german = ([phrase.de, phrase.situation, content.goal(place.scene, place.level, language: .de)] + (phrase.orders ?? [])).joined(separator: " ").lowercased()
                #expect(!german.contains("ß"), "\(german)")
                #expect(!needsSharpS.contains { german.contains($0) }, "\(german)")
            }
        }
    }

    @Test func interviewsCanBeginInFiveLanguages() {
        for spoken in ["de", "fr", "it", "en", "uk"] {
            for language in AppLanguage.allCases {
                let opening = content.opening(TrainerTopic(scene: .interview, level: .b1, language: spoken), language: language)
                #expect(!opening.text.isEmpty, "\(spoken)")
                #expect(opening.translation.isEmpty == (spoken == language.rawValue), "\(spoken) \(language)")
            }
        }
    }

    @Test func everyPictureExists() {
        for scene in TrainerScene.allCases { #expect(UIImage(named: scene.picture) != nil, "\(scene.picture)") }
        for name in ["story-language", "spot-offline"] { #expect(UIImage(named: name) != nil, "\(name)") }
    }

    // MARK: Texts

    private func table(_ language: AppLanguage) throws -> [String: String] {
        let path = try #require(Bundle.main.path(forResource: "Trainer", ofType: "strings", inDirectory: nil, forLocalization: language.rawValue))
        return try #require(NSDictionary(contentsOfFile: path) as? [String: String])
    }

    @Test func allLanguagesHaveTheSameTexts() throws {
        let uk = try table(.uk), en = try table(.en), de = try table(.de)
        #expect(uk.count > 150)
        #expect(Set(uk.keys) == Set(en.keys) && Set(uk.keys) == Set(de.keys))
        func marks(_ text: String?) -> [String] {
            (text ?? "").matches(of: #/%[@d%]/#).map { String($0.output) }
        }
        for key in uk.keys {
            #expect(marks(uk[key]) == marks(en[key]) && marks(uk[key]) == marks(de[key]), "\(key)")
            for text in [uk[key], en[key], de[key]] {
                #expect(text?.isEmpty == false && text?.contains("—") == false && text?.contains("–") == false, "\(key)")
            }
            #expect(de[key]?.contains("ß") == false, "\(key)")
        }
    }

    /// A key without a text would show the key itself on the screen.
    @Test func everyUsedKeyHasAText() throws {
        let known = Set(try table(.uk).keys)
        for scene in TrainerScene.allCases {
            for country in ResidenceCountry.allCases { #expect(!scene.title(country: country).hasPrefix("trainer."), "\(scene) \(country)") }
        }
        for level in TrainerLevel.allCases { #expect(known.contains("trainer.level.\(level.rawValue.lowercased())")) }
        for kind in TrainerTask.Kind.allCases { #expect(known.contains("trainer.task.\(kind.rawValue)")) }
        for language in ["de", "fr", "it", "en", "uk"] { #expect(known.contains("trainer.language.\(language)")) }
    }
}
