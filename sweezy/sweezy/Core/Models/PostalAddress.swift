import Foundation

/// An address in the parts everybody knows from an envelope. The server keeps one line and the town.
struct PostalAddress: Equatable {
    enum Part { case postcode, town, street }

    var street = ""
    var postcode = ""
    var town = ""

    init(street: String = "", postcode: String = "", town: String = "") {
        self.street = street
        self.postcode = postcode
        self.town = town
    }

    /// "Bahnhofstrasse 12, 8001 Zürich" and the town back into parts. Older pages have the street only.
    init(line: String?, town: String) {
        self.town = town.trimmed
        var parts = (line ?? "").split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
        if let last = parts.last {
            let words = last.split(separator: " ", maxSplits: 1).map(String.init)
            if let first = words.first, (4...5).contains(first.count), first.allSatisfy(\.isASCIIDigit) {
                postcode = first
                if self.town.isEmpty, words.count > 1 { self.town = words[1].trimmed }
                parts.removeLast()
            } else if last.caseInsensitiveCompare(self.town) == .orderedSame {
                parts.removeLast()
            }
        }
        street = parts.joined(separator: ", ")
    }

    /// The whole address in one line; without a postcode only the street, because the town has a field of its own.
    var line: String? {
        let place = postcode.trimmed.isEmpty ? "" : "\(postcode.trimmed) \(town.trimmed)".trimmed
        let whole = [street.trimmed, place].filter { !$0.isEmpty }.joined(separator: ", ")
        return whole.isEmpty ? nil : whole
    }

    /// For a message to a customer: the town is always named.
    var full: String { postcode.isEmpty ? [street, town].filter { !$0.isEmpty }.joined(separator: ", ") : line ?? "" }

    static func postcodeLength(in country: ResidenceCountry) -> Int { country == .germany ? 5 : 4 }

    /// Digits only, and not more of them than the country has.
    static func postcode(_ text: String, in country: ResidenceCountry) -> String {
        String(text.filter(\.isASCIIDigit).prefix(postcodeLength(in: country)))
    }

    /// The first part that is still open, in the order of the form.
    func missing(in country: ResidenceCountry, needsStreet: Bool) -> Part? {
        if postcode.count != Self.postcodeLength(in: country) { return .postcode }
        if town.trimmed.count < 2 { return .town }
        if needsStreet && street.trimmed.count < 3 { return .street }
        return nil
    }
}

extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
