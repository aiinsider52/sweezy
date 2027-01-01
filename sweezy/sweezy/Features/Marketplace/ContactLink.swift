import SwiftUI
import UIKit

/// The contact of a listing or an event. People write it in many ways, and it has to open for everybody.
enum ContactLink {
    /// The contact in the one form that works everywhere, or nothing when it cannot work.
    static func tidy(_ text: String, type: ContactType, country: String) -> String? {
        let text = text.trimmed
        guard !text.isEmpty else { return nil }
        switch type {
        case .telegram: return telegram(text, country: country)
        case .whatsapp:
            let number = text.firstMatch(of: #/(?:wa\.me/|[?&]phone=)\+?(\d+)/#.ignoresCase()).map { "+\($0.output.1)" }
            return phone(number ?? text, country: country)
        case .phone: return phone(text.replacing(#/^tel:/#.ignoresCase(), with: ""), country: country)
        case .email:
            let address = text.replacing(#/^mailto:/#.ignoresCase(), with: "")
            return address.wholeMatch(of: #/[^\s@,;]+@[^\s@,;]+\.[^\s@,;.]{2,}/#) == nil ? nil : address
        case .website:
            let address = text.contains("://") ? text : "https://" + text
            guard let parts = URLComponents(string: address), ["http", "https"].contains(parts.scheme?.lowercased()),
                  parts.host?.contains(".") == true else { return nil }
            return address
        }
    }

    /// What to open, the best address first.
    static func addresses(for text: String, type: ContactType, country: String) -> [URL] {
        guard let contact = tidy(text, type: type, country: country) else { return [] }
        let digits = contact.filter(\.isASCIIDigit)
        let addresses: [String]
        switch type {
        case .telegram where contact.hasPrefix("@"):
            let name = contact.dropFirst()
            addresses = ["tg://resolve?domain=\(name)", "https://t.me/\(name)"]
        case .telegram: addresses = [contact.hasPrefix("+") ? "https://t.me/+\(digits)" : contact]
        case .whatsapp: addresses = ["https://wa.me/\(digits)"]
        case .phone: addresses = ["tel:+\(digits)"]
        case .email: addresses = ["mailto:\(contact.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? contact)"]
        case .website: addresses = [contact]
        }
        return addresses.compactMap(URL.init(string:))
    }

    /// False when nothing on this phone can open it.
    @MainActor
    static func open(_ text: String, type: ContactType, country: String) async -> Bool {
        for address in addresses(for: text, type: type, country: country) {
            if await UIApplication.shared.open(address) { return true }
        }
        return false
    }

    /// What to write instead, for the forms.
    static func hint(for type: ContactType) -> String {
        switch type {
        case .telegram: return "market.contact.hint.telegram".localized
        case .whatsapp, .phone: return "market.contact.hint.phone".localized
        case .email: return "market.contact.hint.email".localized
        case .website: return "market.contact.hint.website".localized
        }
    }

    // MARK: Reading

    /// "@name", a number, or the link of a group.
    private static func telegram(_ text: String, country: String) -> String? {
        let web = text.firstMatch(of: #/^(?:https?://)?(?:www\.)?(?:t|telegram)\.me/([^?\s]+)/#.ignoresCase())?.output.1
        let app = text.firstMatch(of: #/^tg://resolve\?domain=(\w+)/#.ignoresCase())?.output.1
        let link = (web ?? app).map(String.init)
        let path = (link ?? text).trimmingCharacters(in: CharacterSet(charactersIn: "/# "))
        if link != nil, path.hasPrefix("joinchat/") || (path.hasPrefix("+") && path.contains(where: { $0.isLetter })) {
            return "https://t.me/" + path
        }
        let name = path.split(separator: "/").first.map { $0.hasPrefix("@") ? $0.dropFirst() : $0 } ?? ""
        if name.wholeMatch(of: #/[A-Za-z][A-Za-z0-9_]{3,31}/#) != nil { return "@\(name)" }
        return phone(path, country: country)
    }

    private static func phone(_ text: String, country: String) -> String? {
        guard !text.contains(where: \.isLetter) else { return nil }
        let number = PhoneNumber(text, home: country)
        if number.isValid { return number.line }
        // "41 79 123 45 67": the code is there, only the plus is missing. Elsewhere it is more likely a digit that is missing.
        let abroad = PhoneNumber("+" + text, home: country)
        guard !text.hasPrefix("+"), !text.hasPrefix("0"), abroad.isValid, DialCountry.common.contains(abroad.country) else { return nil }
        return abroad.line
    }

}

extension View {
    /// Says that a contact could not be opened, and lets it be copied.
    func contactFailure(_ contact: Binding<String?>) -> some View {
        let text = contact.wrappedValue
        return alert("market.contact.failed".localized, isPresented: Binding(
            get: { contact.wrappedValue != nil },
            set: { if !$0 { contact.wrappedValue = nil } }
        )) {
            Button("market.contact.copy".localized) { UIPasteboard.general.string = text }
            Button("common.close".localized, role: .cancel) {}
        } message: {
            Text(text ?? "")
        }
    }
}

/// Shown under a contact that cannot work, once the person has gone on to something else.
struct ContactHint: View {
    let type: ContactType

    var body: some View {
        Label(ContactLink.hint(for: type), systemImage: "exclamationmark.circle")
            .font(.system(size: 13, weight: .medium))
            .foregroundColor(Theme.Colors.error)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .accessibilityIdentifier("posting.contact.hint")
    }
}
