import SwiftUI

/// Three languages, each saying hello. The page itself switches at once, so the choice can be seen before it closes.
struct LanguageSelectionSheet: View {
    @EnvironmentObject private var appContainer: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var choice
    @State private var height: CGFloat = 480
    @State private var isClosing = false

    private var languages: [Language] { appContainer.localizationService.availableLanguages }

    var body: some View {
        SettingsSheet(hills: false, isFitted: true) {
            VStack(alignment: .leading, spacing: 10) {
                SettingsSheetTitle(text: "settings.language".localized)
                    .contentTransition(.opacity)
                    .padding(.bottom, 8)
                ForEach(Array(languages.enumerated()), id: \.element.code) { order, language in
                    card(language).paperworkRises(order)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = SettingsSheetMetrics.height(of: $0) }
        }
        .presentationDetents([.height(height)])
        .presentationCornerRadius(36)
    }

    private func card(_ language: Language) -> some View {
        let isOn = appContainer.currentLocale.identifier == language.code
        return Button { choose(language) } label: {
            HStack(spacing: 16) {
                RoundFlag(flag: flag(language.code), size: 54)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: hello(language.code))
                        .font(Editorial.display(24))
                        .tracking(-0.5)
                        .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
                    Text(verbatim: language.nativeName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(isOn ? PaperworkStyle.limeSecondary : JourneyVisual.secondaryText)
                }
                Spacer(minLength: 8)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .black))
                        .foregroundColor(JourneyVisual.lime)
                        .frame(width: 40, height: 40)
                        .background(Color.black, in: Circle())
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .background {
                let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
                shape.fill(JourneyVisual.pageBackground)
                shape.fill(JourneyVisual.softSurface).overlay { shape.strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
                if isOn { shape.fill(JourneyVisual.lime).matchedGeometryEffect(id: "choice", in: choice) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: language.nativeName))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("language.option.\(language.code)")
    }

    private func choose(_ language: Language) {
        guard !isClosing else { return }
        guard appContainer.currentLocale.identifier != language.code else { return dismiss() }
        isClosing = true
        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.78)) { appContainer.updateLocale(language.locale) }
        Task {
            try? await Task.sleep(for: .milliseconds(750))
            dismiss()
        }
    }

    private func flag(_ code: String) -> RoundFlag.Flag {
        switch code {
        case "uk": return .ukraine
        case "de": return .germany
        default: return .unitedKingdom
        }
    }

    /// German says hello the way people do where the reader lives.
    private func hello(_ code: String) -> String {
        switch code {
        case "uk": return "Привіт!"
        case "de": return ["CH": "Grüezi!", "AT": "Servus!"][APIClient.countryCode] ?? "Hallo!"
        default: return "Hello!"
        }
    }
}
