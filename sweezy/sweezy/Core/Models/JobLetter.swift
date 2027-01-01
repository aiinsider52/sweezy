import Foundation

/// The words around an application: what the assistant left open, the page for the PDF and the short mail.
/// Contact details never go to the assistant, so they are put in here, on the phone.
enum JobLetter {
    static let longest = 6_000
    static let languages = ["de", "en", "fr", "it"]

    // MARK: Gaps

    /// "[Datum]". The server refuses letters with such places by the same rule.
    private static let gap = try? NSRegularExpression(pattern: #"\[[^\[\]\n]{2,80}\]"#)

    static func gaps(in text: String) -> [Range<String.Index>] {
        gap?.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) } ?? []
    }

    /// What stands between the brackets, each only once.
    static func missing(in text: String) -> [String] {
        var seen = Set<String>()
        return gaps(in: text).map { String(text[$0].dropFirst().dropLast()).trimmed }.filter { seen.insert($0).inserted }
    }

    /// Puts name, contacts, date and company into the open places. What the CV does not know stays open for the person.
    static func fill(_ text: String, person: CVPersonal, company: String?, date: Date = Date(), language: String) -> String {
        var lines: [String] = []
        for line in text.components(separatedBy: "\n") {
            let gaps = gaps(in: line)
            guard !gaps.isEmpty else { lines.append(line); continue }
            // Nobody knows the name of the reader: every language has a greeting for that.
            if let greeting = greeting(line, language) { lines.append(greeting); continue }
            // The head of a letter: names, numbers and places, no sentence.
            let isHead = gaps.reversed().reduce(into: line) { $0.removeSubrange($1) }.filter(\.isLetter).count < 10
            var result = line
            var isShorter = false
            for range in gaps.reversed() {
                let new: String
                switch value(for: JobWords.fold(String(line[range])), person: person, company: company, date: date, language: language) {
                case .known(let value): new = value
                case .notNeeded where isHead:
                    new = ""
                    isShorter = true
                case .notNeeded, .open: continue
                }
                // From the end to the start, so everything before the place is still as long as in the line.
                let start = result.index(result.startIndex, offsetBy: line.distance(from: line.startIndex, to: range.lowerBound))
                let end = result.index(start, offsetBy: line.distance(from: range.lowerBound, to: range.upperBound))
                result.replaceSubrange(start..<end, with: new)
            }
            if isShorter { result = result.trimmingCharacters(in: CharacterSet(charactersIn: " ,·|/-").union(.whitespaces)) }
            // An address asked for twice stands there once.
            if result.isEmpty || (result != line && result == lines.last) { continue }
            lines.append(result)
        }
        return lines.joined(separator: "\n")
    }

    private enum Value { case known(String), notNeeded, open }

    private static func value(for words: String, person: CVPersonal, company: String?, date: Date, language: String) -> Value {
        func has(_ parts: String...) -> Bool { parts.contains { words.contains($0) } }
        func known(_ text: String?) -> Value { text?.trimmed.isEmpty == false ? .known(text?.trimmed ?? "") : .notNeeded }
        // The other side comes first: "Name der Firma" is not the name of the person.
        if has("ansprech", "kontaktperson", "recruit", "hiring", "contact person", "personalverantwort", "interlocut", "referente") { return .open }
        let isCompany = has("firma", "firmen", "unternehmen", "company", "employer", "arbeitgeber", "empfänger", "recipient", "entreprise", "azienda", "destinat")
        if isCompany { return has("adress", "anschrift", "strasse", "plz", "ort", "street", "city", "indirizzo", "via", "rue") ? .notNeeded : known(company) }
        if has("abteilung", "department", "service rh", "ufficio") { return .notNeeded }
        if has("eintritt", "beginn", "start", "verfügbar", "available", "disponib") { return .open }
        if has("telefon", "phone", "handy", "mobil", "téléphone", "telephone", "tel.") { return known(person.phone) }
        if has("mail") { return known(person.email) }
        if has("datum", "date", "data") { return .known(day(date, language)) }
        if has("adress", "anschrift", "strasse", "street", "plz", "postleitzahl", "zip", "indirizzo", "rue") { return known(person.location) }
        if has("wohnort", "stadt", "city", "ville", "città", "ort]", "[ort") { return known(person.location) }
        if has("vorname", "nachname", "name", "nom", "nome") { return known(person.fullName) }
        return .open
    }

    private static func greeting(_ line: String, _ language: String) -> String? {
        let text = JobWords.fold(line.trimmed)
        let isGreeting = ["sehr geehrte", "guten tag", "liebe", "dear", "madame", "monsieur", "gentile", "egregi"].contains { text.hasPrefix($0) }
        guard isGreeting else { return nil }
        return opening(language)
    }

    // MARK: The page

    /// The letter as it goes into the file. A short text typed by hand gets the head every letter here has.
    static func page(_ letter: String, person: CVPersonal, jobTitle: String, company: String?, date: Date = Date(), language: String) -> String {
        let letter = letter.trimmed
        let top = JobWords.fold(letter.components(separatedBy: .newlines).prefix(6).joined(separator: "\n"))
        let words = words(language)
        guard !top.contains(JobWords.fold(person.fullName.trimmed)) || person.fullName.trimmed.isEmpty else { return letter }
        let sender = [person.fullName, person.location, person.phone, person.email].map(\.trimmed).filter { !$0.isEmpty }.joined(separator: "\n")
        let hasSubject = top.contains(JobWords.fold(jobTitle)) || top.contains(JobWords.fold(words.subject))
        let hasGreeting = ["sehr geehrte", "guten tag", "dear", "madame", "gentil", "hallo"].contains { top.contains($0) }
        let isSigned = JobWords.fold(String(letter.suffix(200))).contains(JobWords.fold(person.fullName.trimmed))
        let parts = [
            sender, company?.trimmed ?? "", day(date, language), hasSubject ? "" : "\(words.subject) \(jobTitle.trimmed)",
            hasGreeting ? "" : opening(language), letter, isSigned ? "" : "\(words.closing)\n\(person.fullName.trimmed)"
        ]
        return parts.filter { !$0.trimmed.isEmpty }.joined(separator: "\n\n")
    }

    // MARK: The mail

    struct Mail: Equatable {
        var subject: String
        var body: String
    }

    /// Good enough to send as it is, also without the assistant.
    static func mail(person: CVPersonal, jobTitle: String, hasLetter: Bool, language: String) -> Mail {
        let words = words(language)
        let name = person.fullName.trimmed
        let contact = [name, person.phone.trimmed].filter { !$0.isEmpty }.joined(separator: "\n")
        return Mail(
            subject: ["\(words.subject) \(jobTitle.trimmed)", name].filter { !$0.isEmpty }.joined(separator: ", "),
            body: [opening(language), hasLetter ? words.mailWithLetter : words.mail, "\(words.closing)\n\(contact)"].joined(separator: "\n\n")
        )
    }

    /// After some days without an answer.
    static func question(person: CVPersonal, jobTitle: String, sent: Date, language: String) -> String {
        let title = jobTitle.trimmed
        let date = day(sent, language)
        let line: String
        switch language {
        case "en": line = "On \(date) I applied for the position \(title). I am still very interested. Could you tell me how things stand?"
        case "fr": line = "Le \(date), j'ai postulé pour le poste \(title). Ce poste m'intéresse toujours. Pourriez-vous me dire où en est ma candidature ?"
        case "it": line = "Il \(date) ho inviato la mia candidatura per il posto \(title). Il posto mi interessa ancora molto. Potreste dirmi a che punto siamo?"
        default: line = "\(APIClient.countryCode == "CH" ? "Am" : "am") \(date) habe ich mich auf die Stelle \(title) beworben. Ich bin weiterhin sehr interessiert. Können Sie mir sagen, wie der Stand ist?"
        }
        return [opening(language), line, "\(words(language).closing)\n\(PassportSpelling.latin(person.fullName.trimmed))"].joined(separator: "\n\n")
    }

    static func filename(_ person: CVPersonal, language: String) -> String {
        let name = PassportSpelling.latin(person.fullName).split(whereSeparator: \.isWhitespace).prefix(2).joined(separator: "_").filter { $0.isLetter || $0 == "_" || $0 == "-" }
        return "\(name.isEmpty ? "Sweezy" : name)_\(words(language).file).pdf"
    }

    /// The assistant does not know the status of the person, so its remarks about permits are left out.
    static func isAboutPermit(_ text: String) -> Bool {
        let text = JobWords.fold(text)
        return ["дозвіл", "дозвол", "статус", "permit", "visa", "residence", "bewilligung", "aufenthalt", "ausweis", "arbeitserlaubnis", "§24", "§ 24", "віз"].contains { text.contains($0) }
    }

    // MARK: Words

    /// Swiss letters have no comma after the greeting and go on with a capital letter.
    private static func opening(_ language: String) -> String {
        words(language).greeting + (language == "de" && APIClient.countryCode == "CH" ? "" : ",")
    }

    private struct Words {
        let subject: String
        let greeting: String
        let mail: String
        let mailWithLetter: String
        let closing: String
        let file: String
    }

    private static func words(_ language: String) -> Words {
        switch language {
        case "en":
            return Words(subject: "Application for", greeting: "Dear Sir or Madam", mail: "Please find my CV attached. I would be glad to hear from you.",
                         mailWithLetter: "Please find my CV and cover letter attached. I would be glad to hear from you.", closing: "Kind regards", file: "Cover_letter")
        case "fr":
            return Words(subject: "Candidature :", greeting: "Madame, Monsieur", mail: "Vous trouverez mon CV en pièce jointe. Je me réjouis de votre réponse.",
                         mailWithLetter: "Vous trouverez mon CV et ma lettre de motivation en pièce jointe. Je me réjouis de votre réponse.", closing: "Meilleures salutations", file: "Lettre")
        case "it":
            return Words(subject: "Candidatura:", greeting: "Gentili Signore e Signori", mail: "in allegato trovate il mio CV. Attendo con piacere una vostra risposta.",
                         mailWithLetter: "in allegato trovate il mio CV e la lettera di motivazione. Attendo con piacere una vostra risposta.", closing: "Cordiali saluti", file: "Lettera")
        default:
            let isSwiss = APIClient.countryCode == "CH"
            let start = isSwiss ? "Im" : "im"
            return Words(subject: "Bewerbung als", greeting: "Sehr geehrte Damen und Herren", mail: "\(start) Anhang finden Sie meinen Lebenslauf. Ich freue mich auf Ihre Antwort.",
                         mailWithLetter: "\(start) Anhang finden Sie meinen Lebenslauf und mein Bewerbungsschreiben. Ich freue mich auf Ihre Antwort.",
                         closing: isSwiss ? "Freundliche Grüsse" : "Mit freundlichen Grüßen", file: "Bewerbungsschreiben")
        }
    }

    static func day(_ date: Date, _ language: String) -> String {
        let place = APIClient.countryCode
        return date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "\(language)_\(place)")))
    }
}
