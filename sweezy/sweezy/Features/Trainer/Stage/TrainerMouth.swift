import Foundation

enum TrainerMouthShape: String, CaseIterable { case rest, narrow, open, round, smile }

/// From words to mouth shapes. Believable cartoon speech, no exact lip reading.
enum TrainerSpelling {
    typealias Shape = TrainerMouthShape

    /// Letters that belong together, the longest first.
    static func shapes(for word: String, language: String) -> [Shape] {
        let rules = Self.rules[String(language.prefix(2))] ?? Self.rules["de"]!
        var text = word.lowercased().filter(\.isLetter)
        guard !text.isEmpty else { return [] }
        if language.hasPrefix("fr") { text = withoutSilentEnd(text) }
        var shapes: [Shape] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            let match = rules.first { rest.hasPrefix($0.letters) && (!$0.onlyAtEnd || rest.count == $0.letters.count) }
            if let match {
                for (index, shape) in match.shapes.enumerated() { add(shape, to: &shapes, isNewSyllable: index == 0) }
            }
            rest = rest.dropFirst(match?.letters.count ?? 1)
        }
        return shapes.isEmpty ? [.narrow] : shapes
    }

    /// Digits are read in too many ways, so the mouth only moves.
    static func hasDigits(_ word: String) -> Bool { word.contains(where: \.isNumber) }
    /// "z. B." is said in full.
    static func isAbbreviation(_ word: String) -> Bool {
        let inner = word.trimmingCharacters(in: CharacterSet.letters.inverted)
        return inner.contains(".")
    }

    static let neutral: [Shape] = [.narrow, .open, .narrow, .rest]

    private static func add(_ shape: Shape, to shapes: inout [Shape], isNewSyllable: Bool) {
        if shapes.last == shape {
            // Consonants with closed lips stand twice in "kommen", but the lips close once.
            guard isNewSyllable, shape != .rest else { return }
            shapes.append(shape == .narrow ? .rest : .narrow)
        }
        shapes.append(shape)
    }

    private static func withoutSilentEnd(_ word: String) -> String {
        for end in ["ent", "es", "e"] where word.hasSuffix(end) && word.count > end.count + 1 { return String(word.dropLast(end.count)) }
        return word
    }

    private struct Rule {
        let letters: String
        let shapes: [Shape]
        var onlyAtEnd = false
    }

    private static let rules: [String: [Rule]] = {
        func table(_ rows: [([Shape], String)], atEnd: [([Shape], String)] = []) -> [Rule] {
            // The rules for the end of a word come first: with the same letters they win.
            let all = atEnd.flatMap { shapes, letters in letters.split(separator: " ").map { Rule(letters: String($0), shapes: shapes, onlyAtEnd: true) } }
                + rows.flatMap { shapes, letters in letters.split(separator: " ").map { Rule(letters: String($0), shapes: shapes) } }
            return all.enumerated().sorted { ($0.element.letters.count, $1.offset) > ($1.element.letters.count, $0.offset) }.map(\.element)
        }
        // "ee", "aa", "oo" and "ie" are one sound.
        var all: [String: [Rule]] = [:]
        all["de"] = table([([.round], "sch o oo oh u uh ö öh ü üh"), ([.open, .narrow], "ei ai"), ([.open, .round], "au"), ([.round, .narrow], "eu äu"),
                         ([.open], "a aa ah ä äh"), ([.narrow], "ie ieh ih ch e ee eh i y f v w"), ([.rest], "m mm b bb p pp")])
        all["fr"] = table([([.round], "eau au ou on om o u"), ([.round, .open], "oi"), ([.open], "an en am a à â"), ([.narrow], "in é ée è ê e i ai f v"), ([.rest], "m mm b p pp")],
                        atEnd: [([.open, .narrow], "ai")])
        all["it"] = table([([.round], "o u ò ù"), ([.open, .narrow], "ai"), ([.open, .round], "au"), ([.open], "a à"), ([.narrow], "e i è é ì f v"), ([.rest], "m mm b bb p pp")])
        all["en"] = table([([.round], "oo ou ow o u w"), ([.open, .narrow], "ay igh"), ([.round, .narrow], "oy"), ([.open], "a"), ([.narrow], "ee ea e i th f v"), ([.rest], "m mm b bb p pp")])
        all["uk"] = table([([.round], "о у ю ш"), ([.open, .narrow], "ай"), ([.open, .round], "ау"), ([.round, .narrow], "ой"), ([.open], "а я"), ([.narrow], "е є и і ї ф в"), ([.rest], "м б п")])
        return all
    }()
}

/// The mouth over time. Words come in from the voice, a shape comes out for every moment.
struct TrainerMouth {
    typealias Shape = TrainerMouthShape
    /// At 30 frames a second one frame is a blend, so nothing shorter can be seen.
    static let shortest: TimeInterval = 0.09
    static let paces = 0.045...0.14

    let language: String
    /// Seconds for one letter.
    private(set) var pace: Double
    private(set) var timeline: [(start: TimeInterval, shape: Shape)] = []
    private var last: (letters: Int, start: TimeInterval, teaches: Bool)?
    /// A voice that has once finished a sentence without a single word gives no words at all.
    private(set) var isDeaf = false
    private var neutralSince: TimeInterval?

    init(language: String, factor: Double = 1) {
        self.language = language
        pace = min(max(0.065 / factor, Self.paces.lowerBound), Self.paces.upperBound)
    }

    mutating func say(_ word: SpokenWord, at time: TimeInterval) {
        neutralSince = nil
        let text = word.word
        let letters = max(text.filter { $0.isLetter || $0.isNumber }.count, 1)
        if let last, last.teaches {
            let gap = time - last.start
            // Whoever paused the sound in between teaches nothing.
            if gap > 0, gap < 2 { pace = min(max(0.7 * pace + 0.3 * gap / Double(last.letters), Self.paces.lowerBound), Self.paces.upperBound) }
        }
        // The voice sometimes counts the comma to the word and sometimes not.
        let next = word.text[word.range.upperBound...].first
        let endsPhrase = [text.last, next].contains { $0.map { ",.;:!?".contains($0) } ?? false }
        let hasDigits = TrainerSpelling.hasDigits(text)
        last = (letters, time, !hasDigits && !endsPhrase && !TrainerSpelling.isAbbreviation(text))

        if hasDigits {
            // Until the next word, but not for ever.
            timeline = Self.neutral(from: time, until: time + 0.35 * Double(text.filter(\.isNumber).count))
            return
        }
        let length = min(max(Double(letters) * pace, 0.12), 1.2)
        let shapes = Self.fit(TrainerSpelling.shapes(for: text, language: language), into: length)
        guard !shapes.isEmpty else { return }
        let step = max(length / Double(shapes.count), Self.shortest)
        timeline = shapes.enumerated().map { (time + Double($0.offset) * step, $0.element) }
        let end = time + Double(shapes.count) * step
        timeline.append((endsPhrase ? end : end + 0.12, .rest))
    }

    /// The voice has stopped.
    mutating func close(at time: TimeInterval) {
        timeline = [(time, .rest)]
        last = nil
        neutralSince = nil
    }

    /// A whole sentence of several words went by without a callback.
    mutating func noticeDeafVoice() { isDeaf = true }

    /// The sentence has begun. Until the first word the mouth stays shut, except for a voice that never tells its words.
    mutating func begin(at time: TimeInterval) {
        timeline = []
        neutralSince = isDeaf ? time : nil
    }

    func shape(at time: TimeInterval) -> Shape {
        if let neutralSince {
            let step = Int(max(time - neutralSince, 0) / 0.15)
            return TrainerSpelling.neutral[step % TrainerSpelling.neutral.count]
        }
        return timeline.last { $0.start <= time }?.shape ?? .rest
    }

    static func neutral(from start: TimeInterval, until end: TimeInterval) -> [(start: TimeInterval, shape: Shape)] {
        var result: [(start: TimeInterval, shape: Shape)] = [], time = start, index = 0
        // Not quite even, so that it does not look like a machine.
        let lengths = [0.13, 0.19, 0.12, 0.16]
        while time < end - 0.05 {
            result.append((time, TrainerSpelling.neutral[index % 4]))
            time += lengths[index % 4]
            index += 1
        }
        result.append((max(end, start), .rest))
        return result
    }

    /// Too many shapes for a short word: first the narrow ones go, then the closed ones, never the first vowel.
    static func fit(_ shapes: [Shape], into length: TimeInterval) -> [Shape] {
        let most = max(Int((length + 0.0001) / shortest), 1)
        var shapes = shapes
        for kind in [Shape.narrow, .rest, .open, .round] {
            while shapes.count > most {
                let first = shapes.firstIndex { $0 != .rest }
                guard let index = shapes.indices.last(where: { shapes[$0] == kind && $0 != first }) else { break }
                shapes.remove(at: index)
                shapes = shapes.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
            }
        }
        return shapes
    }
}
