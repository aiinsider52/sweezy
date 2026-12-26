import Foundation

/// Makes tasks out of words, of the last summary and of the phrases that come with the app.
struct TrainerTaskBuilder {
    static let roundSize = 8
    static let orderLength = 3...9

    var appLanguage: AppLanguage = .current
    /// Without a microphone "listen and repeat" is left out.
    var canListen = true
    /// Words for gaps when a person has too few own ones.
    var fillers: [String] = []

    /// First the words that are due, then what is left from the last conversation, then phrases of the scene.
    /// `known` are all words of the person: wrong choices are taken from them.
    func round(words: [TrainerWord], among known: [TrainerWord]? = nil, pending: [TrainerTask], phrases: [TrainerPhrase],
               count: Int = roundSize, using random: inout some RandomNumberGenerator) -> [TrainerTask] {
        var tasks: [TrainerTask] = [], turn = 0
        let due = words.filter { !$0.isLearned }
        for word in due.prefix(count) {
            guard let task = task(word, among: known ?? words, startingWith: turn, using: &random) else { continue }
            tasks.append(task)
            turn += 1
        }
        for task in pending where tasks.count < count && (canListen || task.kind != .speak) {
            tasks.append(mixed(task, using: &random))
        }
        // Five phrases fill a round of eight: the first ones come back as another kind of task.
        let order = phrases.shuffled(using: &random)
        var used = Set(tasks.map { "\($0.kind) \($0.german)" })
        for pass in 0..<kinds.count {
            for (index, phrase) in order.enumerated() where tasks.count < count {
                guard let task = task(phrase, among: phrases, startingWith: index + pass, using: &random),
                      used.insert("\(task.kind) \(task.german)").inserted else { continue }
                tasks.append(task)
            }
        }
        return tasks
    }

    // MARK: Kinds

    private var kinds: [TrainerTask.Kind] {
        // Nobody needs a German sentence explained in German.
        TrainerTask.Kind.allCases.filter { ($0 != .quiz || appLanguage != .de) && ($0 != .speak || canListen) }
    }

    /// The first kind that works for this item, beginning somewhere else every time.
    private func first(startingWith start: Int, make: (TrainerTask.Kind) -> TrainerTask?) -> TrainerTask? {
        for step in 0..<kinds.count {
            if let task = make(kinds[(start + step) % kinds.count]) { return task }
        }
        return nil
    }

    private func task(_ phrase: TrainerPhrase, among all: [TrainerPhrase], startingWith start: Int,
                      using random: inout some RandomNumberGenerator) -> TrainerTask? {
        let shuffled = all.shuffled(using: &random)
        let task = first(startingWith: start) { kind in
            switch kind {
            case .quiz:
                let others = shuffled.filter { $0.de != phrase.de }.prefix(2).map(\.de)
                guard others.count == 2 else { return nil }
                return TrainerTask(kind: .quiz, prompt: phrase.prompt(appLanguage), german: phrase.de, answer: phrase.de, options: [phrase.de] + others)
            case .gap:
                let others = shuffled.map(\.gap).filter { $0 != phrase.gap && !(phrase.not ?? []).contains($0) }.prefix(2)
                guard others.count == 2 else { return nil }
                return TrainerTask(kind: .gap, prompt: phrase.prompt(appLanguage), german: phrase.de, answer: phrase.gap, options: [phrase.gap] + others)
            case .order:
                guard phrase.order != false, Self.orderLength.contains(phrase.de.orderTiles.count) else { return nil }
                return TrainerTask(kind: .order, prompt: phrase.prompt(appLanguage), german: phrase.de, answer: phrase.de, accepted: phrase.orders ?? [])
            case .speak:
                return TrainerTask(kind: .speak, prompt: phrase.meaning(appLanguage), german: phrase.de, answer: phrase.de)
            }
        }
        return task.map { mixed($0, using: &random) }
    }

    private func task(_ word: TrainerWord, among all: [TrainerWord], startingWith start: Int,
                      using random: inout some RandomNumberGenerator) -> TrainerTask? {
        let others = all.filter { $0.language == word.language && !$0.isSame(as: word) }.map(\.german).shuffled(using: &random)
        let spare = word.language == "de" ? fillers.shuffled(using: &random) : []
        let task = first(startingWith: start) { kind in
            switch kind {
            case .quiz:
                guard others.count >= 2 else { return nil }
                return TrainerTask(kind: .quiz, language: word.language, prompt: word.meaning, german: word.german, answer: word.german,
                                   options: [word.german] + others.prefix(2), wordID: word.id)
            case .gap:
                let core = word.german.withoutArticle
                guard word.example.range(ofOnlyWord: core) != nil else { return nil }
                let options = (others.map(\.withoutArticle) + spare).filter {
                    $0.lowercased() != core.lowercased() && $0.isCapitalized == core.isCapitalized && word.example.range(ofOnlyWord: $0) == nil
                }
                let unique = options.enumerated().filter { options.firstIndex(of: $0.element) == $0.offset }.map(\.element)
                guard unique.count >= 2 else { return nil }
                return TrainerTask(kind: .gap, language: word.language, prompt: word.meaning, german: word.example, answer: core,
                                   options: [core] + unique.prefix(2), wordID: word.id)
            case .order:
                guard !word.example.contains(","), Self.orderLength.contains(word.example.orderTiles.count) else { return nil }
                return TrainerTask(kind: .order, language: word.language, prompt: word.meaning, german: word.example, answer: word.example, wordID: word.id)
            case .speak:
                let sentence = word.example.isEmpty ? word.german : word.example
                return TrainerTask(kind: .speak, language: word.language, prompt: word.meaning, german: sentence, answer: sentence, wordID: word.id)
            }
        }
        return task.map { mixed($0, using: &random) }
    }

    /// The right answer must not always stand first, and the tiles must not lie in a right order already.
    private func mixed(_ task: TrainerTask, using random: inout some RandomNumberGenerator) -> TrainerTask {
        var task = task
        guard task.kind == .order else {
            task.options.shuffle(using: &random)
            return task
        }
        let tiles = task.answer.orderTiles
        task.options = tiles
        for _ in 0..<12 {
            task.options = tiles.shuffled(using: &random)
            if task.check(order: task.options) != .right { break }
        }
        return task
    }
}

extension TrainerTask {
    enum Result: Equatable {
        case right
        /// All words are used in an order that nobody has written down. It may be right, so it does not count as wrong.
        case possible
        case wrong
    }

    func check(_ choice: String) -> Result { choice == answer ? .right : .wrong }

    func check(order words: [String]) -> Result {
        let said = words.flatMap(\.spokenWords)
        if ([answer] + accepted).contains(where: { $0.spokenWords == said }) { return .right }
        return said.sorted() == answer.spokenWords.sorted() ? .possible : .wrong
    }

    /// The sentence around the gap.
    var gapParts: (before: String, after: String) {
        guard let range = german.range(ofOnlyWord: answer) else { return (german, "") }
        return (String(german[..<range.lowerBound]), String(german[range.upperBound...]))
    }

    /// "?" or ".", so that nobody has to guess whether a question is wanted.
    var endMark: String { german.trimmed.last.map { "?!.".contains($0) ? String($0) : "" } ?? "" }
}

extension String {
    /// The words of a sentence as tiles, without punctuation and with their capital letters.
    var orderTiles: [String] {
        split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:…\"„“”«»()")) }.filter { !$0.isEmpty }
    }

    var withoutArticle: String {
        let articles: Set<String> = ["der", "die", "das", "ein", "eine", "le", "la", "les", "un", "une", "il", "lo", "i", "gli", "una", "the", "a", "an"]
        let words = split(separator: " ")
        guard words.count == 2, articles.contains(words[0].lowercased()) else { return self }
        return String(words[1])
    }

    var isCapitalized: Bool { first?.isUppercase == true }

    /// Where a whole word stands, if it stands there exactly once.
    func range(ofOnlyWord word: String) -> Range<String.Index>? {
        guard !word.isEmpty else { return nil }
        let pattern = "(?<![\\p{L}\\p{N}])\(NSRegularExpression.escapedPattern(for: word))(?![\\p{L}\\p{N}])"
        guard let range = range(of: pattern, options: .regularExpression),
              self[range.upperBound...].range(of: pattern, options: .regularExpression) == nil else { return nil }
        return range
    }
}
