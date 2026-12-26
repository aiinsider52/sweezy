import Foundation

/// Compares a sentence with what the phone heard, word by word.
struct SpokenMatch: Equatable {
    enum State: Equatable { case heard, almost, missed }
    struct Word: Equatable {
        let text: String
        let state: State
    }

    let words: [Word]

    /// Four of five words were heard. Noise can hide one, so this is not a grade.
    var isGood: Bool {
        !words.isEmpty && Double(words.filter { $0.state != .missed }.count) >= 0.8 * Double(words.count)
    }
    var isPerfect: Bool { !words.isEmpty && words.allSatisfy { $0.state == .heard } }

    static func compare(target: String, heard: String, language: String) -> SpokenMatch {
        let wanted = keys(target, language: language), said = keys(heard, language: language)
        let pairs = commonPairs(wanted.map(\.key), said.map(\.key))
        var states = [State](repeating: .missed, count: wanted.count)
        for pair in pairs { states[pair.0] = .heard }

        // A long word that differs in one letter counts, if it was said at this place: between the same two known words.
        let edges = [(-1, -1)] + pairs + [(wanted.count, said.count)]
        for (before, after) in zip(edges, edges.dropFirst()) {
            var free = Array((before.1 + 1)..<max(before.1 + 1, after.1))
            for index in (before.0 + 1)..<max(before.0 + 1, after.0) where wanted[index].key.count >= 5 {
                guard let place = free.firstIndex(where: { differsByOneLetter(wanted[index].key, said[$0].key) }) else { continue }
                states[index] = .almost
                free.removeSubrange(...place)
            }
        }
        return SpokenMatch(words: zip(wanted, states).map { Word(text: $0.text, state: $1) })
    }

    /// The words of `new` that are not in `old`, for the lime marks in a correction.
    static func changedWords(from old: String, to new: String) -> [(text: String, isNew: Bool)] {
        let tokens = new.split(whereSeparator: \.isWhitespace).map(String.init)
        let kept = Set(commonPairs(tokens.map { $0.spokenWords.joined() }, old.split(whereSeparator: \.isWhitespace).map { String($0).spokenWords.joined() }).map(\.0))
        return tokens.enumerated().map { ($1, !kept.contains($0) && !$1.spokenWords.isEmpty) }
    }

    // MARK: Parts

    private static func keys(_ text: String, language: String) -> [(text: String, key: String)] {
        text.split(whereSeparator: \.isWhitespace).compactMap { token in
            // Some phones write "10:00 Uhr" for "zehn Uhr".
            let words = String(token).replacingOccurrences(of: "^([0-9]{1,2})[:.]00\\b", with: "$1", options: .regularExpression).spokenWords
            guard !words.isEmpty else { return nil }
            let key = words.map { spelledOut($0, language: language) }.joined().replacingOccurrences(of: "-", with: "")
            return (String(token).trimmingCharacters(in: .punctuationCharacters), key)
        }
    }

    /// The phone writes "10 Uhr" for "zehn Uhr".
    private static func spelledOut(_ word: String, language: String) -> String {
        guard let number = Int(word), number >= 0 else { return word }
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: language)
        let text = formatter.string(from: number as NSNumber) ?? word
        // German number words come with invisible hyphens.
        return text.replacingOccurrences(of: "\u{AD}", with: "").spokenWords.joined()
    }

    /// Longest common subsequence as pairs of positions.
    private static func commonPairs(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        guard !a.isEmpty, !b.isEmpty else { return [] }
        var length = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in a.indices.reversed() {
            for j in b.indices.reversed() {
                length[i][j] = a[i] == b[j] ? length[i + 1][j + 1] + 1 : max(length[i + 1][j], length[i][j + 1])
            }
        }
        var pairs: [(Int, Int)] = [], i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { pairs.append((i, j)); i += 1; j += 1 }
            else if length[i + 1][j] >= length[i][j + 1] { i += 1 }
            else { j += 1 }
        }
        return pairs
    }

    private static func differsByOneLetter(_ a: String, _ b: String) -> Bool {
        let a = Array(a), b = Array(b)
        guard a != b, abs(a.count - b.count) <= 1 else { return false }
        var start = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        var end = 0
        while end < min(a.count, b.count) - start, a[a.count - 1 - end] == b[b.count - 1 - end] { end += 1 }
        return max(a.count, b.count) - start - end <= 1
    }
}
