import SwiftUI

/// Light editorial building blocks: white page, heavy uppercase section titles,
/// hairline-separated rows instead of stacked cards.
enum Editorial {
    static let pagePadding: CGFloat = 20

    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .black, design: .default)
    }
}

/// "ІНСТРУМЕНТИ            Усі →"
struct EditorialSectionHeader: View {
    let title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(.system(size: 15, weight: .black))
                .tracking(0.6)
                .foregroundColor(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(actionTitle)
                        Image(systemName: "arrow.right")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Small uppercase label above a headline ("ДОКУМЕНТИ · ZÜRICH").
struct EditorialKicker: View {
    let text: String
    var color: Color = JourneyVisual.kicker

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .bold))
            .tracking(0.8)
            .foregroundColor(color)
            .lineLimit(1)
    }
}

/// A list row: soft square icon, title, subtitle, chevron, hairline underneath.
struct EditorialRow: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    var iconTint: Color = JourneyVisual.primaryText
    var badge: String? = nil
    var showsDivider = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(iconTint)
                    .frame(width: 36, height: 36)
                    .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        if let badge {
                            Text(badge)
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(.black)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(JourneyVisual.lime, in: Capsule())
                        }
                    }
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText.opacity(0.7))
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
            if showsDivider {
                Rectangle()
                    .fill(JourneyVisual.hairline)
                    .frame(height: 1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lime highlighter behind a word, like a marker pen.
struct LimeMark: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundColor(.black)
            .padding(.horizontal, 6)
            .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// Thin progress bar: ink on a light track.
struct EditorialProgressBar: View {
    let value: Double

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(JourneyVisual.hairline)
                Capsule()
                    .fill(JourneyVisual.primaryText)
                    .frame(width: max(4, geometry.size.width * min(1, max(0, value))))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
