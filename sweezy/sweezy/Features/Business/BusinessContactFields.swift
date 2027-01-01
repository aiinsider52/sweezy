import CoreLocation
import SwiftUI

/// The calling code in front of a phone field: flag, code, and the list of countries behind a tap.
struct DialCodeButton: View {
    @Binding var country: DialCountry
    var height: CGFloat = 54
    var fill = JourneyVisual.softSurface

    @State private var isChoosing = false

    var body: some View {
        Button { isChoosing = true } label: {
            HStack(spacing: 6) {
                Text(country.flag).font(.system(size: 20))
                Text(country.prefix).font(.system(size: 17, weight: .bold)).monospacedDigit()
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(JourneyVisual.secondaryText)
            }
            .foregroundStyle(JourneyVisual.primaryText)
            .padding(.horizontal, 14)
            .frame(height: height)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(fill)
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .fixedSize()
        .accessibilityLabel("phone.code".localized)
        .accessibilityValue("\(country.name), \(country.prefix)")
        .accessibilityIdentifier("phone.code")
        .sheet(isPresented: $isChoosing) { DialCodeSheet(country: $country) }
    }
}

private struct DialCodeSheet: View {
    @Binding var country: DialCountry
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var others: [DialCountry] = []

    var body: some View {
        NavigationStack {
            List {
                if search.trimmed.isEmpty {
                    Section { ForEach(DialCountry.common) { row($0) } }
                    Section("phone.code.all".localized) { ForEach(others) { row($0) } }
                } else {
                    ForEach(found) { row($0) }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(JourneyVisual.pageBackground)
            .overlay { if !search.trimmed.isEmpty && found.isEmpty { ContentUnavailableView.search(text: search) } }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "phone.code.search".localized)
            .navigationTitle("phone.code".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("common.close".localized) { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            let locale = AppLanguage.current.locale
            others = DialCountry.all.filter { !DialCountry.common.contains($0) }
                .map { ($0, $0.name) }
                .sorted { $0.1.compare($1.1, locale: locale) == .orderedAscending }
                .map(\.0)
        }
    }

    private var found: [DialCountry] {
        let text = search.trimmed
        let digits = text.filter(\.isASCIIDigit)
        return (DialCountry.common + others).filter {
            digits.isEmpty ? $0.name.localizedStandardContains(text) || $0.region.caseInsensitiveCompare(text) == .orderedSame : $0.code.hasPrefix(digits)
        }
    }

    private func row(_ item: DialCountry) -> some View {
        Button {
            country = item
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Text(item.flag).font(.system(size: 24))
                Text(item.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(JourneyVisual.primaryText)
                Spacer(minLength: 8)
                Text(item.prefix).font(.system(size: 16, weight: .medium)).monospacedDigit().foregroundStyle(JourneyVisual.secondaryText)
                if item == country { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(JourneyVisual.accentText) }
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(Color.clear)
        .listRowSeparatorTint(JourneyVisual.softBorder)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(item == country ? [.isButton, .isSelected] : .isButton)
    }
}

/// Says how many digits are missing, but only once something was typed.
struct PhoneDigitsHint: View {
    let phone: PhoneNumber
    var isTyping = false

    var body: some View {
        if !phone.isEmpty && !phone.isValid {
            Text(phone.national.contains("+")
                 ? "phone.code.unknown".localized
                 : "phone.digits".localized(with: phone.country.prefix, phone.digitsNeeded, "\(phone.digits.count)"))
                .font(.system(size: 15))
                .foregroundStyle(isTyping ? JourneyVisual.secondaryText : JourneyVisual.coral)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("phone.hint")
        }
    }
}

enum TownFinder {
    /// The town a postcode belongs to, as the map knows it.
    static func town(postcode: String, in country: ResidenceCountry) async -> String? {
        let mark = try? await CLGeocoder().geocodeAddressString(
            "\(postcode), \(country.nativeName)", in: nil, preferredLocale: Locale(identifier: "de_\(country.rawValue)")
        ).first
        guard let mark, mark.isoCountryCode == country.rawValue, mark.postalCode == postcode else { return nil }
        return mark.locality
    }
}
