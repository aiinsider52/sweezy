import Foundation

/// Schools and universities to choose from while typing. Ukraine comes from the open register of EDEBO, Switzerland,
/// Germany and Austria from Wikidata. Built by `build_institutions.py`; the file is read once and never leaves the phone.
struct Institution: Equatable, Identifiable, Sendable {
    let country: String
    /// 0 is a university people know, higher numbers are branches, colleges and places that have closed.
    let rank: Int
    let name: String
    let city: String

    var id: String { "\(country)|\(name)|\(city)" }

    var flag: String {
        switch country {
        case "UA": return "🇺🇦"
        case "CH": return "🇨🇭"
        case "DE": return "🇩🇪"
        case "AT": return "🇦🇹"
        default: return ""
        }
    }

    /// What goes into the CV. The city is added only when the name does not say it already.
    var written: String {
        let stem = String(InstitutionCatalog.fold(city).prefix(4))
        guard !stem.isEmpty, !InstitutionCatalog.fold(name).contains(stem) else { return name }
        return "\(name), \(city)"
    }
}

actor InstitutionCatalog {
    static let shared = InstitutionCatalog()

    private struct Entry {
        let institution: Institution
        /// Folded words, so that typing can be compared letter by letter.
        let name: [String]
        let others: [String]
        let city: String
        /// "КНЕУ", "ETHZ", "ZHAW".
        let short: [String]
    }

    private var entries: [Entry]?
    private let source: String?

    /// `text` is for tests. The app reads its own file.
    init(text: String? = nil) { source = text }

    /// Reading takes a moment, so it is done when the form opens and not with the first letter.
    func prepare() { _ = loaded() }

    func matches(_ text: String, limit: Int = 5) -> [Institution] {
        let typed = Self.words(Self.canonical(text))
        guard typed.reduce(0, { $0 + $1.count }) >= 2 else { return [] }
        let whole = typed.joined()
        var found: [(score: Int, order: Int)] = []
        let entries = loaded()
        for (order, entry) in entries.enumerated() {
            if Task.isCancelled { return [] }
            guard let score = Self.score(entry, typed: typed, whole: whole) else { continue }
            found.append((score, order))
        }
        return found.sorted { $0.score == $1.score ? $0.order < $1.order : $0.score > $1.score }.prefix(limit).map { entries[$0.order].institution }
    }

    /// Every typed word has to be found somewhere. Nil when one is missing.
    private static func score(_ entry: Entry, typed: [String], whole: String) -> Int? {
        var score = -entry.institution.rank * 6
        if entry.short.contains(whole) { return score + 200 }
        for word in typed {
            if entry.name.first?.hasPrefix(word) == true {
                score += 34
            } else if entry.name.contains(where: { $0.hasPrefix(word) }) {
                score += 28
            } else if entry.city.hasPrefix(word) {
                score += 30
            } else if entry.short.contains(where: { $0.hasPrefix(word) }) {
                score += 24
            } else if entry.others.contains(where: { $0.hasPrefix(word) }) {
                score += 18
            } else if word.count >= 6, let root = Optional(word.prefix(max(5, word.count * 3 / 5))), entry.name.contains(where: { $0.hasPrefix(root) }) {
                // Another ending or a Russian spelling: "экономический" finds "економічний".
                score += 10
            } else {
                return nil
            }
        }
        return score
    }

    private func loaded() -> [Entry] {
        if let entries { return entries }
        let text = source ?? Bundle.main.url(forResource: "institutions", withExtension: "tsv").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let fresh = text.split(separator: "\n").compactMap { line -> Entry? in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 5, let rank = Int(parts[1]) else { return nil }
            let others = parts[4].split(separator: "|").map(String.init)
            return Entry(
                institution: Institution(country: parts[0], rank: rank, name: parts[2], city: parts[3]),
                name: Self.words(parts[2]), others: others.flatMap(Self.words), city: Self.words(parts[3]).joined(separator: " "),
                short: others.filter { $0.count <= 26 && !$0.contains(" ") }.map(Self.fold)
            )
        }
        entries = fresh
        return fresh
    }

    // MARK: Letters

    private static let folded: [Character: Character] = [
        "і": "и", "ї": "и", "ы": "и", "й": "и", "є": "е", "э": "е", "ё": "е", "ґ": "г",
        "ä": "a", "ö": "o", "ü": "u", "é": "e", "è": "e", "ê": "e", "à": "a", "â": "a", "ç": "c", "ô": "o", "î": "i"
    ]

    /// The same word in Ukrainian and in Russian, with and without umlauts, should look the same.
    static func fold(_ text: String) -> String {
        var result = ""
        for character in text.lowercased() {
            guard character.isLetter || character.isNumber, character != "ь", character != "ъ" else { continue }
            if character == "ß" { result += "ss"; continue }
            let plain = folded[character] ?? character
            if plain == result.last, plain.isLetter { continue }
            result.append(plain)
        }
        return result
    }

    private static func words(_ text: String) -> [String] {
        text.split { !$0.isLetter && !$0.isNumber && !"'’ʼ".contains($0) }.map { fold(String($0)) }.filter { !$0.isEmpty }
    }

    /// Cities as people type them. The key is already folded.
    private static let cities: [String: String] = [
        "киев": "Київ", "kiev": "Київ", "kiew": "Київ", "kyjiw": "Київ", "харков": "Харків", "charkiw": "Харків", "kharkov": "Харків",
        "лвов": "Львів", "lvov": "Львів", "lemberg": "Львів", "lwiw": "Львів", "одеса": "Одеса", "odesa": "Одеса",
        "днепр": "Дніпро", "днепропетровск": "Дніпро", "днипропетровск": "Дніпро", "запорожие": "Запоріжжя", "николаев": "Миколаїв", "чернигов": "Чернігів",
        "черновци": "Чернівці", "ровно": "Рівне", "винница": "Вінниця", "тернопол": "Тернопіль", "черкаси": "Черкаси", "кировоград": "Кропивницький",
        "донецк": "Донецьк", "луганск": "Луганськ", "мариупол": "Маріуполь", "луцк": "Луцьк",
        "цюрих": "Zürich", "цурих": "Zürich", "zurich": "Zürich", "женева": "Genf", "geneva": "Genf", "geneve": "Genf", "берн": "Bern", "базел": "Basel", "лозана": "Lausanne",
        "люцерн": "Luzern", "lucerne": "Luzern", "лугано": "Lugano", "берлин": "Berlin", "мюнхен": "München", "munich": "München", "гамбург": "Hamburg",
        "келн": "Köln", "cologne": "Köln", "франкфурт": "Frankfurt", "лаипциг": "Leipzig", "дрезден": "Dresden", "штутгарт": "Stuttgart",
        "вена": "Wien", "видеин": "Wien", "виден": "Wien", "vienna": "Wien", "грац": "Graz", "инсбрук": "Innsbruck", "залцбург": "Salzburg", "линц": "Linz"
    ]

    /// Russian words whose beginning differs from the Ukrainian one. The keys are already folded.
    private static let stems: [(russian: String, ukrainian: String)] = [
        ("киевск", "київськ"), ("харковск", "харківськ"), ("лвовск", "львівськ"), ("днепровск", "дніпровськ"), ("днепропетровск", "дніпропетровськ"),
        ("черниговск", "чернігівськ"), ("запорожск", "запорізьк"), ("николаевск", "миколаївськ"), ("ровенск", "рівненськ"), ("черновицк", "чернівецьк"),
        ("тернополск", "тернопільськ"), ("франковск", "франківськ"), ("криворожск", "криворізьк"), ("хмелницк", "хмельницьк"),
        ("государствен", "державн"), ("медицинск", "медичн"), ("строителн", "будівельн"), ("высш", "вищ"), ("висш", "вищ"),
        ("професионалн", "професійн"), ("железнодорожн", "залізничн"), ("искуств", "мистецтв"), ("сервис", "сервіс")
    ]

    private static func canonical(_ text: String) -> String {
        text.split(whereSeparator: { $0 == " " || $0 == "-" }).map { part in
            let word = fold(String(part))
            if let city = cities[word] { return city }
            guard let start = stems.first(where: { word.hasPrefix($0.russian) }) else { return String(part) }
            return start.ukrainian
        }.joined(separator: " ")
    }
}
