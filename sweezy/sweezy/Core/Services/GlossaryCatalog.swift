import AVFoundation
import Foundation
import SwiftUI

/// A German office term explained in Ukrainian (`glossary_dach.json`).
struct GlossaryTerm: Decodable, Identifiable, Hashable {
    let id: String
    let term: String
    let article: String?
    let forms: [String]
    let uk: String
    let en: String
    let explanation: String
    let countries: [String]
    let topic: String

    /// "die Einwohnerkontrolle", or the bare term for verbs and abbreviations.
    var headword: String {
        guard let article, !article.isEmpty else { return term }
        return "\(article) \(term)"
    }

    /// Translation in the reader's language; Ukrainian is the default audience.
    func translation(languageCode: String) -> String {
        languageCode == "en" ? en : uk
    }

    func applies(to country: ResidenceCountry) -> Bool {
        countries.isEmpty || countries.contains(country.rawValue)
    }
}

/// Loads the bundled glossary once and finds its terms inside article text.
enum GlossaryCatalog {
    static let linkScheme = "sweezy-term"

    static let terms: [GlossaryTerm] = {
        guard let url = Bundle.main.url(forResource: "glossary_dach", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let terms = try? JSONDecoder().decode([GlossaryTerm].self, from: data) else { return [] }
        return terms.sorted { $0.term.localizedCaseInsensitiveCompare($1.term) == .orderedAscending }
    }()

    private static let byID: [String: GlossaryTerm] = Dictionary(terms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    /// Surface form → term id. Longest forms win when two overlap ("Arbeitslosenkasse" before "Kasse").
    private static let formIndex: [String: String] = {
        var index: [String: String] = [:]
        for term in terms {
            for form in Set(term.forms + [term.term]) where form.count >= 3 {
                if index[form] == nil { index[form] = term.id }
            }
        }
        return index
    }()

    private static let matcher: NSRegularExpression? = {
        let forms = formIndex.keys.sorted { $0.count > $1.count }
        guard !forms.isEmpty else { return nil }
        let alternation = forms.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|")
        // Whole words only: no letter directly before or after the match.
        return try? NSRegularExpression(pattern: "(?<!\\p{L})(\(alternation))(?!\\p{L})", options: [])
    }()

    static func term(id: String) -> GlossaryTerm? { byID[id] }

    static func term(for url: URL) -> GlossaryTerm? {
        guard url.scheme == linkScheme, let id = url.host() else { return nil }
        return byID[id]
    }

    /// Term ranges inside `text`, in order, for terms used in `country`.
    static func matches(in text: String, country: ResidenceCountry) -> [(range: Range<String.Index>, term: GlossaryTerm)] {
        guard let matcher else { return [] }
        let nsRange = NSRange(text.startIndex..., in: text)
        return matcher.matches(in: text, range: nsRange).compactMap { match in
            guard let range = Range(match.range(at: 1), in: text),
                  let id = formIndex[String(text[range])],
                  let term = byID[id],
                  term.applies(to: country) else { return nil }
            return (range, term)
        }
    }

    /// Distinct terms used in a markdown body, in order of first appearance.
    static func terms(inMarkdown markdown: String, country: ResidenceCountry) -> [GlossaryTerm] {
        var seen = Set<String>()
        return matches(in: markdown, country: country).compactMap { match in
            seen.insert(match.term.id).inserted ? match.term : nil
        }
    }

    /// Marks every glossary term in an attributed string as a tappable, dotted-underlined link.
    static func annotate(_ attributed: inout AttributedString, country: ResidenceCountry, underline: Color) {
        let plain = String(attributed.characters)
        for match in matches(in: plain, country: country) {
            let lower = plain.distance(from: plain.startIndex, to: match.range.lowerBound)
            let length = plain.distance(from: match.range.lowerBound, to: match.range.upperBound)
            let start = attributed.index(attributed.startIndex, offsetByCharacters: lower)
            let end = attributed.index(start, offsetByCharacters: length)
            let range = start..<end
            // Keep existing links (official URLs) untouched.
            if attributed[range].link != nil { continue }
            attributed[range].link = URL(string: "\(linkScheme)://\(match.term.id)")
            attributed[range].underlineStyle = Text.LineStyle(pattern: .dot, color: underline)
            attributed[range].foregroundColor = JourneyVisual.primaryText
        }
    }
}

/// Terms the user saved with "Add to my words".
@MainActor
final class VocabularyStore: ObservableObject {
    static let shared = VocabularyStore()
    private let key = "glossary.saved_terms"

    @Published private(set) var savedIDs: [String]

    private init() {
        savedIDs = UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    func contains(_ term: GlossaryTerm) -> Bool { savedIDs.contains(term.id) }

    func toggle(_ term: GlossaryTerm) {
        if let index = savedIDs.firstIndex(of: term.id) {
            savedIDs.remove(at: index)
        } else {
            savedIDs.insert(term.id, at: 0)
        }
        UserDefaults.standard.set(savedIDs, forKey: key)
    }

    func removeAll() {
        savedIDs = []
        UserDefaults.standard.removeObject(forKey: key)
    }

    var savedTerms: [GlossaryTerm] { savedIDs.compactMap(GlossaryCatalog.term(id:)) }
}

/// Speaks a German word with a German voice (Swiss German voice when available in CH).
@MainActor
final class GermanPronouncer {
    static let shared = GermanPronouncer()
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String, country: ResidenceCountry) {
        AudioFocus.take(self) { [weak self] in self?.synthesizer.stopSpeaking(at: .immediate) }
        synthesizer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: text)
        let preferred = country == .switzerland ? "de-CH" : (country == .austria ? "de-AT" : "de-DE")
        utterance.voice = AVSpeechSynthesisVoice(language: preferred) ?? AVSpeechSynthesisVoice(language: "de-DE")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
        synthesizer.speak(utterance)
    }
}
