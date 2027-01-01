import SwiftUI

// Small parts every business screen is built from.

enum BusinessInk {
    static let ink = Color(red: 0.067, green: 0.067, blue: 0.063)
    /// Black cards; a little lighter on the dark page so they still read as cards.
    static let card = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.149, green: 0.165, blue: 0.133, alpha: 1)
        : UIColor(red: 0.067, green: 0.067, blue: 0.063, alpha: 1) })
    static let onCard = Color(red: 0.706, green: 0.722, blue: 0.69)
    static let night = Color(red: 0.063, green: 0.078, blue: 0.102)
    static let ice = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.149, green: 0.192, blue: 0.227, alpha: 1)
        : UIColor(red: 0.902, green: 0.941, blue: 0.969, alpha: 1) })
    static let waiting = Color(red: 0.95, green: 0.69, blue: 0)
    static let live = Color(red: 0.49, green: 0.72, blue: 0)
}

/// The mockups are 390 points wide; pictures and the queue follow the real width.
private struct BusinessScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    var businessScale: CGFloat {
        get { self[BusinessScaleKey.self] }
        set { self[BusinessScaleKey.self] = newValue }
    }
}

// MARK: - Motion

private struct BusinessRise: ViewModifier {
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUp = false

    func body(content: Content) -> some View {
        content
            .opacity(isUp || reduceMotion ? 1 : 0)
            .offset(y: isUp || reduceMotion ? 0 : 20)
            .onAppear {
                guard !isUp else { return }
                withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.5).delay(Double(order) * 0.055)) { isUp = true }
            }
    }
}

private struct BusinessPop: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOut = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isOut || reduceMotion ? 1 : 0.5)
            .opacity(isOut || reduceMotion ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.62).delay(delay)) { isOut = true } }
    }
}

extension View {
    /// Rises into place, one after another down the page.
    func businessRise(_ order: Int = 0) -> some View { modifier(BusinessRise(order: order)) }
    func businessPop(delay: Double = 0.12) -> some View { modifier(BusinessPop(delay: delay)) }
}

// MARK: - Headings

/// The key word on a lime marker that sweeps in from the left.
struct BusinessMark: View {
    let text: String
    var size: CGFloat = 40
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSwept = false

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .black))
            .tracking(-0.025 * size)
            .textCase(.uppercase)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(BusinessInk.ink)
            .padding(.horizontal, size * 0.24)
            .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
            .mask(alignment: .leading) {
                Rectangle().scaleEffect(x: isSwept || reduceMotion ? 1 : 0, anchor: .leading)
            }
            .padding(.leading, -size * 0.1)
            .onAppear { withAnimation(.timingCurve(0.6, 0, 0.2, 1, duration: 0.55).delay(0.22)) { isSwept = true } }
    }
}

struct BusinessHeading: View {
    let first: String
    let marked: String
    var size: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(first)
                .font(.system(size: size, weight: .black))
                .tracking(-0.025 * size)
                .textCase(.uppercase)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(JourneyVisual.primaryText)
                .businessRise()
            BusinessMark(text: marked, size: size)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(first) \(marked)")
        .accessibilityAddTraits(.isHeader)
        // A new pair of words sweeps in again.
        .id(first + marked)
    }
}

struct BusinessTitle: View {
    let text: String
    var size: CGFloat = 40

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .black))
            .tracking(-0.025 * size)
            .textCase(.uppercase)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(JourneyVisual.primaryText)
            .accessibilityAddTraits(.isHeader)
    }
}

struct BusinessSubtitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .black))
            .tracking(-0.2)
            .foregroundStyle(JourneyVisual.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Buttons

struct BusinessPrimaryButton: View {
    let title: String
    var icon: String?
    var trailingIcon: String?
    var height: CGFloat = 58
    var hasSnow = false
    var isEnabled = true
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).font(.system(size: 18, weight: .bold)) }
                Text(title).font(.system(size: 18, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                if let trailingIcon { Image(systemName: trailingIcon).font(.system(size: 17, weight: .bold)) }
            }
            .opacity(isBusy ? 0 : 1)
            .overlay { if isBusy { ProgressView().tint(BusinessInk.ink) } }
            .foregroundStyle(isEnabled ? BusinessInk.ink : JourneyVisual.secondaryText)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(isEnabled ? JourneyVisual.lime : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .festiveSnow(cornerRadius: 18, when: hasSnow && isEnabled)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.965, hapticStyle: .light))
        .disabled(!isEnabled || isBusy)
        .animation(.easeOut(duration: 0.3), value: isEnabled)
    }
}

struct BusinessSecondaryButton: View {
    let title: String
    var icon: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon { Image(systemName: icon).font(.system(size: 17, weight: .bold)) }
                Text(title).font(.system(size: 17, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(JourneyVisual.primaryText)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(JourneyVisual.pageBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.965, hapticStyle: .light))
    }
}

struct BusinessRoundLabel: View {
    let icon: String
    var isFilled = false

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(isFilled ? BusinessInk.ink : JourneyVisual.primaryText)
            .frame(width: 46, height: 46)
            .background(isFilled ? JourneyVisual.lime : JourneyVisual.pageBackground, in: Circle())
            .overlay(Circle().stroke(isFilled ? .clear : JourneyVisual.softBorder, lineWidth: 1))
            .contentShape(Circle())
    }
}

struct BusinessRoundButton: View {
    let icon: String
    let label: String
    var isFilled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { BusinessRoundLabel(icon: icon, isFilled: isFilled) }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
            .accessibilityLabel(label)
    }
}

// MARK: - Rows, chips, segments

struct BusinessHairline: View {
    var body: some View { Rectangle().fill(JourneyVisual.softBorder).frame(height: 1).accessibilityHidden(true) }
}

struct BusinessRow: View {
    let icon: String
    var swatch = JourneyCategoryPalette.graphite
    let title: String
    var value = ""
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(swatch.ink)
                    .frame(width: 38, height: 38)
                    .background(swatch.fill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(value)
                    .font(.system(size: 15))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(JourneyVisual.secondaryText)
            }
            .frame(minHeight: 60)
            .overlay(alignment: .bottom) { BusinessHairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
    }
}

struct BusinessChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)
                .foregroundStyle(isOn ? BusinessInk.ink : JourneyVisual.primaryText)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(isOn ? JourneyVisual.lime : JourneyVisual.pageBackground, in: Capsule())
                .overlay(Capsule().stroke(isOn ? JourneyVisual.lime : JourneyVisual.softBorder, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .animation(.easeOut(duration: 0.22), value: isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A row of choices with a pill that slides to the chosen one.
struct BusinessSegments: View {
    let titles: [String]
    let selection: Int
    /// The colour of the pill under each choice; the page's own black unless said otherwise.
    var limeAt: Int?
    var identifiers: [String] = []
    var textSize: CGFloat = 15
    let select: (Int, CGPoint) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frames: [Int: CGRect] = [:]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { index in
                Button {
                    let frame = frames[index] ?? .zero
                    select(index, CGPoint(x: frame.midX, y: frame.midY))
                } label: {
                    Text(titles[index])
                        .font(.system(size: textSize, weight: .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(textColor(index))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(46, textSize * 2.2))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames[index] = $0 }
                .accessibilityAddTraits(index == selection ? .isSelected : [])
                .accessibilityIdentifier(identifiers.indices.contains(index) ? identifiers[index] : "")
            }
        }
        .background(alignment: .leading) {
            GeometryReader { geometry in
                let step = geometry.size.width / CGFloat(max(titles.count, 1))
                Capsule()
                    .fill(selection == limeAt ? JourneyVisual.lime : JourneyVisual.primaryText)
                    .frame(width: step)
                    .offset(x: step * CGFloat(selection))
            }
        }
        .padding(4)
        .background(JourneyVisual.softSurface, in: Capsule())
        .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.72), value: selection)
    }

    private func textColor(_ index: Int) -> Color {
        guard index == selection else { return JourneyVisual.secondaryText }
        return index == limeAt ? BusinessInk.ink : JourneyVisual.pageBackground
    }
}

/// "На перевірці" with its dot.
struct BusinessStatusPill: View {
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(text).font(.system(size: 14, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
        }
        .padding(.horizontal, 13)
        .frame(height: 34)
        .background(JourneyVisual.pageBackground, in: Capsule())
        .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
    }
}

struct BusinessTick: View {
    var isOn = true
    var body: some View {
        Circle()
            .fill(isOn ? JourneyVisual.lime : .clear)
            .overlay(Circle().strokeBorder(isOn ? JourneyVisual.lime : JourneyVisual.softBorder, lineWidth: 2))
            .overlay {
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .black)).foregroundStyle(BusinessInk.ink).businessPop()
                }
            }
            .frame(width: 28, height: 28)
            .accessibilityHidden(true)
    }
}

// MARK: - Page

/// A scrolling page with the winter behind it and room for the menu below.
struct BusinessPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 20)
                .padding(.bottom, 32)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
        }
        .background(JourneyPageBackground(garland: false))
        .statusBarScrim()
    }
}

// MARK: - Words and numbers

enum BusinessText {
    /// Ukrainian needs three forms: 1 людина, 2 людини, 5 людей. The other languages repeat the last one.
    static func plural(_ key: String, _ count: Int) -> String {
        let tens = count % 100, ones = count % 10
        let form = (11...14).contains(tens) ? "many" : ones == 1 ? "one" : (2...4).contains(ones) ? "few" : "many"
        // German and English have one singular: 21 people are still "people".
        let isSlavic = AppLanguage.current == .uk
        return "\(key).\(isSlavic ? form : (count == 1 ? "one" : "many"))".localized(with: "\(count)")
    }

    static func ago(_ date: Date?) -> String {
        guard let date else { return "" }
        let minutes = max(0, Int(Date().timeIntervalSince(date) / 60))
        if minutes < 1 { return "bm.ago.now".localized }
        if minutes < 60 { return "bm.ago.minutes".localized(with: "\(minutes)") }
        if minutes < 1440 { return "bm.ago.hours".localized(with: "\(minutes / 60)") }
        return "bm.ago.days".localized(with: "\(minutes / 1440)")
    }

    static func duration(_ minutes: Int) -> String {
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        return [
            hours > 0 ? "bm.duration.hours".localized(with: "\(hours)") : nil,
            rest > 0 || hours == 0 ? "bm.duration.minutes".localized(with: "\(rest)") : nil
        ].compactMap(\.self).joined(separator: " ")
    }

    /// "75 CHF", "49,50 EUR", or nothing when the price is agreed in person.
    static func price(_ service: BusinessServiceItem?) -> String {
        guard let service, let cents = service.priceCents else { return "" }
        return price(cents, upTo: service.priceToCents, currency: service.currency)
    }

    static func price(_ cents: Int, upTo upperCents: Int?, currency: String) -> String {
        func money(_ cents: Int) -> String {
            (Double(cents) / 100).formatted(.number.precision(.fractionLength(cents % 100 == 0 ? 0 : 2)).locale(AppLanguage.current.locale))
        }
        let upper = upperCents.map { "–" + money($0) } ?? ""
        return "\(money(cents))\(upper) \(currency)"
    }

    private static func format(_ date: Date, _ template: String, _ locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = template
        return formatter.string(from: date)
    }

    static func time(_ date: Date) -> String { format(date, "HH:mm", AppLanguage.current.locale) }
    static func weekday(_ date: Date) -> String { format(date, "EEEE", AppLanguage.current.locale) }
    static func shortWeekday(_ date: Date) -> String { cased(format(date, "EEEEEE", AppLanguage.current.locale)) }
    /// Ukrainian writes days and months small, German and English do not.
    static func cased(_ name: String) -> String { AppLanguage.current == .uk ? name.lowercased() : name }
    static func dayNumber(_ date: Date) -> String { "\(Calendar.current.component(.day, from: date))" }
    /// "грудня"
    static func monthOf(_ date: Date) -> String { format(date, "MMMM", AppLanguage.current.locale) }

    /// "22 грудня", "22. Dezember", "22 December"
    static func dayAndMonth(_ date: Date) -> String {
        format(date, AppLanguage.current == .de ? "d. MMMM" : "d MMMM", AppLanguage.current.locale)
    }

    /// "ср 23.12, 10:00" in the language the customer writes.
    static func slot(_ date: Date, language: AppLanguage = .current) -> String {
        let locale = language.locale
        // German writes the date with a closing dot.
        return "\(format(date, "EEEEEE", locale)) \(format(date, language == .de ? "dd.MM." : "dd.MM", locale)), \(format(date, "HH:mm", locale))"
    }
}
