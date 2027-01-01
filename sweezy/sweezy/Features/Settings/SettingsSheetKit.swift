import SwiftUI

/// The frame of the pages that open from the settings: one way to close them, one place for the title.
struct SettingsSheet<Content: View>: View {
    /// Pages for reading keep still: nothing falls behind the text.
    var isCalm = false
    var hills = true
    var spacing: CGFloat = 24
    /// A sheet as tall as its content. The space below the home indicator is already there.
    var isFitted = false
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @State private var isScrolled = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: spacing) { content() }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, SettingsSheetMetrics.top)
                .padding(.bottom, isFitted ? SettingsSheetMetrics.fittedBottom : 36)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: Bool.self) { $0.frame(in: .named("settings.sheet")).minY < -12 } action: { isScrolled = $0 }
        }
        .coordinateSpace(.named("settings.sheet"))
        .scrollBounceBehavior(.basedOnSize)
        .background(JourneyPageBackground(isCalm: isCalm, hills: hills))
        // What scrolls past fades out here, or it would run into the close button.
        .overlay(alignment: .top) {
            LinearGradient(stops: [.init(color: JourneyVisual.pageBackground, location: 0.7),
                                   .init(color: JourneyVisual.pageBackground.opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 104)
                .ignoresSafeArea(edges: .top)
                .opacity(isScrolled ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: isScrolled)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 44, height: 44)
                    .background(JourneyVisual.pageBackground, in: Circle())
                    .background(JourneyVisual.softSurface, in: Circle())
                    .overlay { Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .light))
            .padding(.trailing, Editorial.pagePadding)
            .padding(.top, SettingsSheetMetrics.top)
            .accessibilityLabel("common.close".localized)
            .accessibilityIdentifier("settings.sheet.close")
        }
        .toolbar(.hidden, for: .navigationBar)
        .presentationDragIndicator(.visible)
    }
}

enum SettingsSheetMetrics {
    static let top: CGFloat = 34
    static let fittedBottom: CGFloat = 6

    static func height(of content: CGFloat) -> CGFloat { content + top + fittedBottom }
}

/// The big title of such a page. It leaves room for the round close button.
struct SettingsSheetTitle: View {
    let text: String

    /// German words such as "Nutzungsbedingungen" would break in the middle at the full size.
    private var size: CGFloat { (text.split(separator: " ").map(\.count).max() ?? 0) > 16 ? 26 : 32 }

    var body: some View {
        Text(text)
            .font(Editorial.display(size))
            .tracking(-0.9)
            .foregroundColor(JourneyVisual.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.trailing, 56)
            .accessibilityAddTraits(.isHeader)
    }
}

struct SettingsGroupTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .heavy))
            .tracking(-0.4)
            .foregroundColor(JourneyVisual.primaryText)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A row with a coloured sticker. The same look as on the settings page, a little larger.
struct SettingsActionRow: View {
    let icon: String
    let swatch: JourneyCategorySwatch
    let title: String
    var note: String?
    var mark = "chevron.right"

    var body: some View {
        HStack(spacing: 14) {
            JourneyCategoryIcon(symbol: icon, swatch: swatch, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                if let note {
                    Text(note)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Image(systemName: mark)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(JourneyVisual.secondaryText)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 70)
        .contentShape(Rectangle())
    }
}

struct SettingsPanel<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(JourneyVisual.elevatedSurface)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
    }
}

struct SettingsPanelDivider: View {
    var body: some View {
        Rectangle().fill(JourneyVisual.softBorder).frame(height: 1).padding(.leading, 72)
    }
}

struct SettingsNumber: Identifiable, Equatable {
    let title: String
    let value: Int
    var id: String { title }
}

/// Big lime numbers on black, counting up when the page opens.
struct SettingsNumbers: View {
    let items: [SettingsNumber]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var counted = false

    var body: some View {
        Group {
            if items.count == 1, let item = items.first { single(item) } else { grid }
        }
        .padding(20)
        .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .task { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.9)) { counted = true } }
    }

    /// One number alone gets its words beside it, or the card would be mostly empty.
    private func single(_ item: SettingsNumber) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            number(item)
            Text(item.title).font(.system(size: 20, weight: .bold)).foregroundColor(.white)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(item.title): \(item.value)"))
    }

    private func number(_ item: SettingsNumber) -> some View {
        PaperworkCounter(value: counted ? Double(item.value) : 0)
            .font(Editorial.display(34))
            .tracking(-1)
            .foregroundColor(JourneyVisual.lime)
            .minimumScaleFactor(0.6)
    }

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .topLeading), count: max(1, min(items.count, 3)))
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 2) {
                    number(item)
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(PaperworkStyle.inkSecondary)
                        .minimumScaleFactor(0.8)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(item.title): \(item.value)"))
            }
        }
    }
}

extension View {
    func settingsTile() -> some View {
        background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            // The surface is see-through in dark mode, and snow must not fall behind the words.
            .background(JourneyVisual.pageBackground, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
            .contentShape(Rectangle())
    }
}

/// Flags as round badges. Emoji flags are small rectangles that look pasted on at this size.
struct RoundFlag: View {
    enum Flag { case ukraine, unitedKingdom, germany, switzerland, austria }

    let flag: Flag
    var size: CGFloat = 52

    var body: some View {
        Canvas { context, area in
            let w = area.width, h = area.height
            func stripes(_ colors: [Color]) {
                let height = h / CGFloat(colors.count)
                for (index, color) in colors.enumerated() {
                    context.fill(Path(CGRect(x: 0, y: CGFloat(index) * height, width: w, height: height + 0.5)), with: .color(color))
                }
            }
            func line(_ from: CGPoint, _ to: CGPoint, _ width: CGFloat, _ color: Color) {
                context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(color), lineWidth: width * w)
            }
            switch flag {
            case .ukraine:
                stripes([Color(red: 0, green: 0.34, blue: 0.72), Color(red: 1, green: 0.84, blue: 0)])
            case .germany:
                stripes([Color(red: 0.05, green: 0.05, blue: 0.05), Color(red: 0.87, green: 0, blue: 0), Color(red: 1, green: 0.81, blue: 0)])
            case .austria:
                let red = Color(red: 0.93, green: 0.16, blue: 0.22)
                stripes([red, .white, red])
            case .switzerland:
                context.fill(Path(CGRect(origin: .zero, size: area)), with: .color(Color(red: 0.85, green: 0.07, blue: 0.1)))
                line(CGPoint(x: w * 0.5, y: h * 0.22), CGPoint(x: w * 0.5, y: h * 0.78), 0.18, .white)
                line(CGPoint(x: w * 0.22, y: h * 0.5), CGPoint(x: w * 0.78, y: h * 0.5), 0.18, .white)
            case .unitedKingdom:
                let blue = Color(red: 0, green: 0.14, blue: 0.41), red = Color(red: 0.81, green: 0.08, blue: 0.17)
                context.fill(Path(CGRect(origin: .zero, size: area)), with: .color(blue))
                for (from, to) in [(CGPoint.zero, CGPoint(x: w, y: h)), (CGPoint(x: w, y: 0), CGPoint(x: 0, y: h))] {
                    line(from, to, 0.19, .white)
                    line(from, to, 0.07, red)
                }
                for (color, width) in [(Color.white, 0.32), (red, 0.19)] {
                    line(CGPoint(x: w / 2, y: 0), CGPoint(x: w / 2, y: h), width, color)
                    line(CGPoint(x: 0, y: h / 2), CGPoint(x: w, y: h / 2), width, color)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(Color.black.opacity(0.1), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}
