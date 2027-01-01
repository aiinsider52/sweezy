import Foundation

/// The professions and the words of the job search. The app and the server read the same lists, so both find the same
/// things. The bundled copy works without a network; the server can send a newer one.
struct JobCatalog {
    struct Occupation: Codable, Identifiable, Hashable {
        let id: String
        let icon: String
        let group: String
        let uk: String
        let en: String
        let de: String
        let words: [String]

        var name: String { JobCatalog.label(uk: uk, en: en, de: de) }
    }

    struct Requirement: Codable, Hashable {
        let code: String
        let kind: String
        let uk: String
        let en: String
        let de: String
        let words: [String]
    }

    private struct Exception: Codable {
        let occupation: String?
        let words: [String]
    }

    private struct File: Codable {
        let version: Int
        let occupations: [Occupation]
        var exceptions: [Exception]?
        var requirements: [Requirement]?
        var occupation_scored: Bool?
        var in_app_countries: [String]?
        var consent_version: String?
    }

    let occupations: [Occupation]
    let requirements: [String: Requirement]
    /// Off while too few titles were checked by hand. Then the profession helps to search and gives no points.
    let isOccupationScored: Bool
    let inAppCountries: [String]
    /// The text of the consent the server knows. Without it nothing can be sent inside the app.
    let consentVersion: String?

    private let exceptions: [(words: JobWords, occupation: String?)]
    private let patterns: [(occupation: String, words: JobWords)]
    private let requirementWords: [String: JobWords]

    private init(_ file: File, requirements known: [Requirement]) {
        occupations = file.occupations
        requirements = Dictionary(known.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        isOccupationScored = file.occupation_scored ?? false
        inAppCountries = file.in_app_countries ?? []
        consentVersion = file.consent_version
        exceptions = (file.exceptions ?? []).map { (JobWords($0.words), $0.occupation) }
        patterns = file.occupations.map { ($0.id, JobWords($0.words)) }
        requirementWords = Dictionary(known.map { ($0.code, JobWords($0.words + [$0.uk, $0.en, $0.de].map { $0 + "$" })) }, uniquingKeysWith: { first, _ in first })
    }

    /// Nil when the answer cannot be read or is empty. Then the copy in the app stays in use.
    init?(server data: Data, bundled: JobCatalog = .bundled) {
        guard let file = try? JSONDecoder().decode(File.self, from: data), !file.occupations.isEmpty else { return nil }
        self.init(file, requirements: Array(bundled.requirements.values))
    }

    static let bundled: JobCatalog = {
        guard let url = Bundle.main.url(forResource: "job_catalog", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else {
            return JobCatalog(File(version: 0, occupations: []), requirements: [])
        }
        return JobCatalog(file, requirements: file.requirements ?? [])
    }()

    // MARK: Professions

    func occupation(_ id: String?) -> Occupation? {
        id.flatMap { id in occupations.first { $0.id == id } }
    }

    /// The profession a job title names. Exceptions come first ("Chef de Rang" is a waiter), then the order of the list.
    func occupation(ofTitle title: String) -> Occupation? {
        let text = JobWords.fold(title)
        guard !text.trimmed.isEmpty else { return nil }
        if let exception = exceptions.first(where: { $0.words.match(text) }) { return occupation(exception.occupation) }
        return occupation(patterns.first { $0.words.match(text) }?.occupation)
    }

    /// Suggestions while typing: "вод" and "fah" both offer the driver.
    func suggestions(for typed: String) -> [Occupation] {
        let text = JobWords.fold(typed.trimmed)
        guard text.count >= 2 else { return [] }
        let named = occupations.filter { item in
            [item.uk, item.en, item.de].contains { JobWords.starts(JobWords.fold($0), with: text) }
        }
        let meant = occupations.filter { item in
            !named.contains(item) && item.words.contains { word in
                let word = JobWords.bare(word)
                return word.hasPrefix(text) || (word.count >= 4 && text.hasPrefix(word))
            }
        }
        return Array((named + meant).prefix(6))
    }

    // MARK: Requirements

    /// Whether the text names this requirement. The words of the server stand in for codes this version does not know.
    func mentions(_ requirement: APIClient.JobRequirement, in folded: String) -> Bool {
        if let words = requirementWords[requirement.code] { return words.match(folded) }
        return JobWords((requirement.words ?? []) + [requirement.uk, requirement.en, requirement.de].map { $0 + "$" }).match(folded)
    }

    static func label(uk: String, en: String, de: String, in language: AppLanguage = .current) -> String {
        switch language {
        case .uk: return uk
        case .en: return en
        case .de: return de
        }
    }
}

extension APIClient.JobRequirement {
    var name: String { JobCatalog.label(uk: uk, en: en, de: de) }
}

/// A word matches at the beginning of a word. "it$" also ends there, and "*reinig" may start inside a word, because
/// German joins words. The server follows the same rule (backend/app/services/job_sources/words.py).
struct JobWords {
    private let expression: NSRegularExpression?

    init(_ words: [String]) {
        let parts = words.filter { !Self.bare($0).isEmpty }.map { word in
            (word.hasPrefix("*") ? "" : #"(?<!\w)"#) + NSRegularExpression.escapedPattern(for: Self.bare(word)) + (word.hasSuffix("$") ? #"(?!\w)"# : "")
        }
        expression = parts.isEmpty ? nil : try? NSRegularExpression(pattern: parts.joined(separator: "|"))
    }

    /// `text` has to be folded already.
    func match(_ text: String) -> Bool {
        expression?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    static func bare(_ word: String) -> String {
        fold(String(word.drop { $0 == "*" }.reversed().drop { $0 == "$" }.reversed()))
    }

    static func fold(_ text: String) -> String {
        var result = text.lowercased().replacingOccurrences(of: "ß", with: "ss")
        for mark in ["’", "ʼ", "‘", "`"] { result = result.replacingOccurrences(of: mark, with: "'") }
        return result
    }

    static func starts(_ text: String, with typed: String) -> Bool {
        text.hasPrefix(typed) || text.split { !$0.isLetter && $0 != "'" }.contains { $0.hasPrefix(typed) }
    }
}
