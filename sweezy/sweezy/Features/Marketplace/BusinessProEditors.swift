import SwiftUI

extension BusinessProViewModel {
    /// Prices are in the money of the country the business works in.
    var currency: String { (profile?.countryCode ?? APIClient.countryCode) == "CH" ? "CHF" : "EUR" }
}

/// "75,50" and "75.50" are the same price.
func businessCents(_ text: String) -> Int? {
    Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).map { Int(($0 * 100).rounded()) }
}

struct ProField: View {
    let title: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    init(_ title: String, text: Binding<String>, keyboard: UIKeyboardType = .default) { self.title = title; _text = text; self.keyboard = keyboard }
    var body: some View { VStack(alignment: .leading, spacing: 7) { Text(title).font(.caption.bold()).foregroundStyle(JourneyVisual.secondaryText); TextField(title, text: $text).keyboardType(keyboard).textInputAutocapitalization(keyboard == .emailAddress || keyboard == .URL ? .never : .sentences).foregroundStyle(JourneyVisual.primaryText).padding(14).background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(JourneyVisual.softBorder)) } }
}

struct ProTextArea: View {
    let title: String
    @Binding var text: String
    let hint: String
    init(_ title: String, text: Binding<String>, hint: String) { self.title = title; _text = text; self.hint = hint }
    var body: some View { VStack(alignment: .leading, spacing: 7) { Text(title).font(.caption.bold()).foregroundStyle(JourneyVisual.secondaryText); TextField(hint, text: $text, axis: .vertical).lineLimit(3...7).foregroundStyle(JourneyVisual.primaryText).padding(14).background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(JourneyVisual.softBorder)) } }
}

struct ProSubmitLabel: View { let title: String; let working: Bool; var body: some View { HStack { if working { ProgressView().tint(.black) }; Text(title); Spacer(); Image(systemName: "arrow.right") }.font(.headline).foregroundStyle(.black).padding(.horizontal, 20).frame(maxWidth: .infinity).frame(height: 58).background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 18)) } }
