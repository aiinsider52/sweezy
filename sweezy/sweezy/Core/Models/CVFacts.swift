import Foundation

/// "03.2022 – 12.2024" as the CV stores it. A job that goes on ends with a word, and each language has its own.
struct CVPeriod: Equatable {
    struct Mark: Equatable, Comparable {
        var year: Int
        var month: Int?

        /// Counted in months, so that marks with and without a month can be compared.
        var position: Int { year * 12 + (month ?? 1) }
        var text: String { month.map { String(format: "%02d.%d", $0, year) } ?? "\(year)" }

        static func < (a: Mark, b: Mark) -> Bool { a.position < b.position }
    }

    var start: Mark?
    var end: Mark?
    var isCurrent = false

    init(start: Mark? = nil, end: Mark? = nil, isCurrent: Bool = false) {
        self.start = start
        self.end = end
        self.isCurrent = isCurrent
    }

    private static let presentWords: Set<String> = [
        "дотепер", "зараз", "до сьогодні", "сьогодні", "по теперішній час", "теперішній час", "по сьогодні",
        "heute", "bis heute", "aktuell", "present", "now", "today", "current"
    ]

    /// Nil for a period typed in words this does not understand. Such text is kept as it is.
    init?(_ text: String) {
        let parts = text
            .components(separatedBy: CharacterSet(charactersIn: "–—-"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard (1...2).contains(parts.count), let start = Self.mark(parts[0]) else { return nil }
        self.start = start
        guard parts.count == 2 else { return }
        if Self.presentWords.contains(parts[1].lowercased()) {
            isCurrent = true
        } else {
            guard let end = Self.mark(parts[1]) else { return nil }
            self.end = end
        }
    }

    private static func mark(_ text: String) -> Mark? {
        let numbers = text.split(whereSeparator: { $0 == "." || $0 == "/" }).map(String.init)
        switch numbers.count {
        case 1:
            guard numbers[0].count == 4, let year = Int(numbers[0]) else { return nil }
            return Mark(year: year, month: nil)
        case 2:
            guard let month = Int(numbers[0]), (1...12).contains(month), numbers[1].count == 4, let year = Int(numbers[1]) else { return nil }
            return Mark(year: year, month: month)
        default:
            return nil
        }
    }

    func text(present: String) -> String {
        guard let start else { return "" }
        if isCurrent { return "\(start.text) – \(present)" }
        guard let end, end != start else { return start.text }
        return "\(start.text) – \(end.text)"
    }

    func text(_ language: CVDocumentLanguage) -> String {
        text(present: language == .german ? "heute" : "дотепер")
    }

    /// The same period in the language of the document; words it does not understand stay as typed.
    static func text(_ stored: String, in language: CVDocumentLanguage) -> String {
        CVPeriod(stored)?.text(language) ?? stored
    }

    /// Newest first: what goes on comes before what has ended.
    var order: Int {
        if isCurrent { return Int.max - 100_000 + (start?.position ?? 0) }
        return (end ?? start)?.position ?? 0
    }

    /// Whole years of work, counting overlapping jobs once.
    static func years(in periods: [CVPeriod], today: Date = Date()) -> Int {
        let now = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: today)
        let current = (now.year ?? 0) * 12 + (now.month ?? 1)
        let spans = periods.compactMap { period -> ClosedRange<Int>? in
            guard let start = period.start else { return nil }
            let last: Int
            if period.isCurrent { last = current } else if let end = period.end { last = end.position + 1 } else { return nil }
            return last > start.position ? start.position...last : nil
        }.sorted { $0.lowerBound < $1.lowerBound }
        var months = 0, reached = Int.min
        for span in spans where span.upperBound > reached {
            months += span.upperBound - max(span.lowerBound, reached)
            reached = span.upperBound
        }
        return months / 12
    }
}

/// How well a language is spoken, on the European scale.
enum CVLanguageLevel: Int, CaseIterable, Comparable {
    case a1 = 1, a2, b1, b2, c1, c2, native

    static func < (a: CVLanguageLevel, b: CVLanguageLevel) -> Bool { a.rawValue < b.rawValue }

    /// Reads what earlier versions stored: a letter and a digit, or "native" in the app language of that day.
    init?(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["рідна", "рідна мова", "native", "native speaker", "native language", "muttersprache"].contains(value) {
            self = .native
        } else if let level = Self.allCases.first(where: { $0 != .native && value.hasPrefix($0.code.lowercased()) }) {
            self = level
        } else {
            return nil
        }
    }

    /// "B1". Native speakers have no letter.
    var code: String {
        switch self {
        case .a1: return "A1"
        case .a2: return "A2"
        case .b1: return "B1"
        case .b2: return "B2"
        case .c1: return "C1"
        case .c2: return "C2"
        case .native: return ""
        }
    }

    /// Kept in the form older versions of the app understand.
    var stored: String { self == .native ? "Рідна".localized : code }

    /// Employers read words faster than letters, so the CV has both.
    func words(_ language: CVDocumentLanguage) -> String {
        switch (language, self) {
        case (.ukrainian, .a1): return "початковий рівень"
        case (.ukrainian, .a2): return "базовий рівень"
        case (.ukrainian, .b1): return "середній рівень"
        case (.ukrainian, .b2): return "добрий рівень"
        case (.ukrainian, .c1): return "вільно"
        case (.ukrainian, .c2): return "досконало"
        case (.ukrainian, .native): return "рідна"
        case (.german, .a1): return "Anfängerkenntnisse"
        case (.german, .a2): return "Grundkenntnisse"
        case (.german, .b1): return "gute Kenntnisse"
        case (.german, .b2): return "sehr gute Kenntnisse"
        case (.german, .c1): return "verhandlungssicher"
        case (.german, .c2): return "annähernd muttersprachlich"
        case (.german, .native): return "Muttersprache"
        }
    }
}

/// Languages offered as a tap. Their names come from the system, so all three app languages have them.
enum CVLanguageCatalog {
    static let offered = ["de", "en", "fr", "it", "uk", "pl"]
    private static let known = offered + ["ru", "es", "pt", "ro", "tr", "cs", "sk", "hu", "bg", "ka", "ar", "nl", "sr", "hr", "sq"]

    static func name(_ code: String, in language: String = AppLanguage.current.rawValue) -> String {
        let locale = Locale(identifier: language)
        guard let name = locale.localizedString(forLanguageCode: code) else { return code }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    static func code(for name: String) -> String? {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        return known.first { code in
            AppLanguage.allCases.contains { Self.name(code, in: $0.rawValue).lowercased() == value }
        }
    }
}

/// Skills to tap instead of typing, by profession. Each has a German name, so it needs no translation later.
struct CVSkillCatalog: Decodable {
    struct Skill: Decodable, Hashable {
        let uk: String
        let de: String
        let en: String

        var name: String {
            switch AppLanguage.current {
            case .uk: return uk
            case .de: return de
            case .en: return en
            }
        }
    }

    struct Profession: Decodable {
        let id: String
        /// Beginnings of words in the job title. Two letters or fewer have to be the whole word.
        let words: [String]
        let skills: [Skill]
    }

    let professions: [Profession]
    let common: [Skill]

    static let current: CVSkillCatalog = {
        guard let url = Bundle.main.url(forResource: "cv_skills", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(CVSkillCatalog.self, from: data) else {
            return CVSkillCatalog(professions: [], common: [])
        }
        return catalog
    }()

    func profession(for titles: [String]) -> Profession? {
        for title in titles {
            let words = title.lowercased().filter { !"'’ʼ".contains($0) }.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
            if let match = professions.first(where: { profession in
                profession.words.contains { start in
                    words.contains { start.count <= 2 ? $0 == start : $0.hasPrefix(start) }
                }
            }) { return match }
        }
        return nil
    }

    func suggestions(for titles: [String], without chosen: [String]) -> [Skill] {
        let taken = Set(chosen.map { $0.lowercased() })
        return ((profession(for: titles)?.skills ?? []) + common).filter { skill in
            taken.isDisjoint(with: [skill.uk, skill.de, skill.en].map { $0.lowercased() })
        }
    }

    func german(for name: String) -> String? {
        let value = name.lowercased()
        return (professions.flatMap(\.skills) + common).first { $0.uk.lowercased() == value || $0.en.lowercased() == value }?.de
    }
}

/// What needs no translator: dates, languages, levels and skills picked from the list.
enum CVLocalTerms {
    static func apply(to resume: CVResume, in language: CVDocumentLanguage, catalog: CVSkillCatalog = .current) -> CVResume {
        var result = resume
        for index in result.experience.indices { result.experience[index].period = CVPeriod.text(result.experience[index].period, in: language) }
        for index in result.education.indices { result.education[index].period = CVPeriod.text(result.education[index].period, in: language) }
        for index in result.languages.indices {
            if let code = CVLanguageCatalog.code(for: result.languages[index].name) {
                result.languages[index].name = CVLanguageCatalog.name(code, in: language.rawValue)
            }
            if CVLanguageLevel(result.languages[index].level) == .native {
                result.languages[index].level = language == .german ? "Muttersprache" : "Рідна"
            }
        }
        if language == .german { result.skills = result.skills.map { catalog.german(for: $0) ?? $0 } }
        return result
    }

    /// Cyrillic letters left in the German version: the text still has to be translated.
    static func needsTranslation(_ resume: CVResume, catalog: CVSkillCatalog = .current) -> Bool {
        let german = apply(to: resume, in: .german, catalog: catalog)
        let texts = [german.personal.title, german.personal.location, german.personal.summary] + german.skills
            + german.languages.map(\.name)
            + german.experience.flatMap { [$0.role, $0.company, $0.period, $0.location, $0.achievements] }
            + german.education.flatMap { [$0.school, $0.degree, $0.period, $0.details] }
        return texts.contains(where: \.hasCyrillic)
    }
}

/// Ukrainian names in Latin letters by the passport rules (Cabinet of Ministers, resolution No. 55 of 27 January 2010).
enum PassportSpelling {
    private static let letters: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "h", "ґ": "g", "д": "d", "е": "e", "є": "ie", "ж": "zh", "з": "z", "и": "y",
        "і": "i", "ї": "i", "й": "i", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r", "с": "s",
        "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch", "ь": "", "ю": "iu", "я": "ia",
        "'": "", "’": "", "ʼ": ""
    ]
    private static let atStart: [Character: String] = ["є": "ye", "ї": "yi", "й": "y", "ю": "yu", "я": "ya"]

    static func latin(_ name: String) -> String {
        var result = "", previous: Character?
        for character in name {
            let small = Character(character.lowercased())
            let startsWord = previous.map { !$0.isLetter && !"'’ʼ".contains($0) } ?? true
            var piece: String
            if small == "г", previous.map({ Character($0.lowercased()) }) == "з" {
                piece = "gh"
            } else if let known = (startsWord ? atStart[small] : nil) ?? letters[small] {
                piece = known
            } else {
                piece = String(character)
            }
            if character.isUppercase, let first = piece.first { piece = first.uppercased() + piece.dropFirst() }
            result += piece
            previous = character
        }
        return result
    }
}

extension String {
    var hasCyrillic: Bool { unicodeScalars.contains { (0x0400...0x052F).contains($0.value) } }

    /// One thought per line, without the bullets people type or paste.
    var bulletLines: [String] {
        components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { line in
                guard let first = line.first, "•-–—*·".contains(first) else { return line }
                return line.dropFirst().trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }
}
