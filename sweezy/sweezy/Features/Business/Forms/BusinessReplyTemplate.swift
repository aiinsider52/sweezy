import Foundation

/// Words in a ready answer that are different for every customer. The server keeps `{client_name}`,
/// the owner reads and writes "[ім’я]", and the customer gets their own name.
enum BusinessReplyWord: String, CaseIterable {
    case client = "client_name", service, date, price

    var title: String { "business.reply.word.\(self)".localized }
    var stored: String { "{\(rawValue)}" }
    var shown: String { "[\(title)]" }
}

enum BusinessReplyTemplate {
    static func shown(_ text: String) -> String {
        BusinessReplyWord.allCases.reduce(text) { $0.replacingOccurrences(of: $1.stored, with: $1.shown) }
    }

    static func stored(_ text: String) -> String {
        BusinessReplyWord.allCases.reduce(text) { $0.replacingOccurrences(of: $1.shown, with: $1.stored) }
    }

    /// What is not known yet stays open as "…", so it is seen and typed before the answer goes out.
    static func filled(_ text: String, with value: (BusinessReplyWord) -> String?) -> String {
        BusinessReplyWord.allCases.reduce(text) { $0.replacingOccurrences(of: $1.stored, with: value($1)?.nilIfBlank ?? "…") }
    }
}
