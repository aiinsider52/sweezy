import Foundation

extension String {
    /// Text of the speaking trainer, from Trainer.strings.
    var trainer: String { LocalizationBundleProvider.shared.bundle.localizedString(forKey: self, value: self, table: "Trainer") }

    func trainer(_ arguments: CVarArg...) -> String { String(format: trainer, arguments: arguments) }

    /// The words without punctuation, in lower case and with "ss" for "ß". Two sentences with the same words are equal.
    var spokenWords: [String] {
        lowercased()
            .replacingOccurrences(of: "ß", with: "ss")
            // The phone writes "j’ai", a keyboard "j'ai".
            .replacingOccurrences(of: "’", with: "'")
            .split { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "'") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-'")) }
            .filter { !$0.isEmpty }
    }

    /// At most `limit` characters, cut after a whole word.
    func cutAtWord(_ limit: Int) -> String {
        let text = precomposedStringWithCanonicalMapping
        guard text.unicodeScalars.count > limit else { return text }
        // The server counts Unicode scalars, not the characters a person sees.
        let end = text.unicodeScalars.index(text.unicodeScalars.startIndex, offsetBy: limit)
        var head = String(text.unicodeScalars[..<end])
        let nextStartsAWord = text.unicodeScalars[end].properties.isWhitespace
        if !nextStartsAWord, let space = head.lastIndex(where: \.isWhitespace) { head = String(head[..<space]) }
        return head.trimmed
    }
}
