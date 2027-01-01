import SwiftUI

/// Text of the plans and boost cards grows with the text size of the phone.
private struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }

    func body(content: Content) -> some View { content.font(.system(size: size, weight: weight)) }
}

extension View {
    /// Large sizes grow more slowly, the way Apple's own headings do.
    func planFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View {
        modifier(ScaledFont(size: size, weight: weight, relativeTo: size >= 28 ? .largeTitle : size >= 20 ? .title2 : .body))
    }
}

/// The colours of a card: the Business plan stands on black, everything else on paper.
struct BusinessCardInk {
    let isDark: Bool

    var text: Color { isDark ? .white : JourneyVisual.primaryText }
    var secondary: Color { isDark ? BusinessInk.onCard : JourneyVisual.secondaryText }
    var accent: Color { isDark ? JourneyVisual.lime : JourneyVisual.accentText }
    var panel: Color { isDark ? .white.opacity(0.08) : JourneyVisual.softSurface }
    var line: Color { isDark ? .white.opacity(0.22) : JourneyVisual.softBorder }
}

/// A sentence with its price written large. The sentence comes from the translations,
/// so the price may stand anywhere in it.
struct BusinessPriceSentence: View {
    let text: String
    let price: String
    let ink: BusinessCardInk
    @ScaledMetric(relativeTo: .title2) private var priceSize: CGFloat = 25
    @ScaledMetric(relativeTo: .body) private var textSize: CGFloat = 16

    var body: some View {
        Text(sentence)
            .foregroundStyle(ink.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var sentence: AttributedString {
        var sentence = AttributedString(text)
        sentence.font = .system(size: textSize, weight: .medium)
        if let range = sentence.range(of: price) {
            sentence[range].font = .system(size: priceSize, weight: .black)
        }
        return sentence
    }
}

/// Lime or quiet button that grows with its text instead of cutting it.
struct BusinessPlanButton: View {
    enum Look { case lime, quiet, plain }

    let title: String
    var icon: String?
    var look = Look.lime
    var ink = BusinessCardInk(isDark: false)
    var isBusy = false
    var isEnabled = true
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if isBusy { ProgressView().tint(foreground) }
                Text(title).planFont(look == .plain ? 15 : 17, look == .plain ? .bold : .heavy)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let icon, !isBusy, !typeSize.isAccessibilitySize { Image(systemName: icon).planFont(16, .bold).accessibilityHidden(true) }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 16)
            .padding(.vertical, look == .plain ? 6 : 14)
            .frame(maxWidth: .infinity, minHeight: look == .plain ? 44 : 56)
            .background(background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .disabled(!isEnabled || isBusy)
        // Beyond this size the long words of a button no longer fit into one line.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    private var foreground: Color {
        switch look {
        case .lime: return isEnabled ? BusinessInk.ink : ink.secondary
        case .quiet: return isEnabled ? ink.text : ink.secondary
        case .plain: return ink.accent
        }
    }

    private var background: Color {
        switch look {
        case .lime: return isEnabled ? JourneyVisual.lime : ink.panel
        case .quiet: return ink.panel
        case .plain: return .clear
        }
    }
}
