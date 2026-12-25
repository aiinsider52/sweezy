import SwiftUI

// Rows and answers the forms of the business share.

struct BusinessFormIcon: View {
    let name: String
    init(_ name: String) { self.name = name }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(JourneyVisual.accentStrong)
            .frame(width: 20)
            .accessibilityHidden(true)
    }
}

/// One line of text with its sign.
struct BusinessFormRow<Field: Hashable>: View {
    let icon: String
    let prompt: String
    @Binding var text: String
    let field: Field
    let focused: FocusState<Field?>.Binding
    let limit: Int
    var isOptional = false
    var submit = SubmitLabel.done
    let identifier: String
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            BusinessFormIcon(icon)
            TextField(prompt, text: $text)
                .focused(focused, equals: field)
                .submitLabel(submit)
                .onSubmit(onSubmit)
                .font(.system(size: 16, weight: .medium))
                .accessibilityIdentifier(identifier)
                .onChange(of: text) { _, value in
                    if value.count > limit { text = String(value.prefix(limit)) }
                }
            if isOptional && text.isEmpty {
                Text("marketplace.optional".localized)
                    .font(.system(size: 12))
                    .foregroundColor(JourneyVisual.secondaryText.opacity(0.8))
                    .fixedSize()
            }
        }
        .id(field)
        .padding(.horizontal, 14)
        .frame(height: 52)
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = field }
    }
}

/// A sum of money in large digits.
struct BusinessAmountField<Field: Hashable>: View {
    @Binding var text: String
    var label: String?
    let currency: String
    var size: CGFloat = 24
    let field: Field
    let focused: FocusState<Field?>.Binding
    let identifier: String

    var body: some View {
        HStack(spacing: 8) {
            if let label {
                Text(label)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            TextField("0", text: $text)
                .focused(focused, equals: field)
                .keyboardType(.decimalPad)
                .font(.system(size: size, weight: .heavy))
                .monospacedDigit()
                .minimumScaleFactor(0.6)
                .accessibilityLabel(["business.service.price".localized, label].compactMap(\.self).joined(separator: " "))
                .accessibilityIdentifier(identifier)
                .onChange(of: text) { _, value in
                    let clean = BusinessAmount.clean(value)
                    if clean != value { text = clean }
                }
            Text(currency)
                .font(.system(size: 14, weight: .black))
                .foregroundColor(JourneyVisual.accentText)
        }
        .id(field)
        .padding(.horizontal, 14)
        .frame(height: 58)
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = field }
    }
}

enum BusinessAmount {
    /// In whole francs or euros.
    static let most = 1_000_000

    /// Digits with at most two after the comma, whatever the keyboard or the clipboard brings.
    static func clean(_ text: String) -> String {
        var whole = "", rest: String?
        var mark: Character = ","
        for sign in text {
            if ("0"..."9").contains(sign) {
                if let digits = rest { if digits.count < 2 { rest = digits + String(sign) } } else { whole.append(sign) }
            } else if sign == "," || sign == ".", rest == nil, !whole.isEmpty {
                mark = sign
                rest = ""
            }
        }
        while whole.count > 1, whole.hasPrefix("0") { whole.removeFirst() }
        if whole.count > 7 || Int(whole) ?? 0 >= most { return whole.isEmpty ? "" : String(most) }
        return rest.map { "\(whole)\(mark)\($0)" } ?? whole
    }

    /// 7950 → "79,50", the way it would have been typed.
    static func typed(_ cents: Int) -> String {
        let (whole, rest) = cents.quotientAndRemainder(dividingBy: 100)
        guard rest > 0 else { return "\(whole)" }
        return "\(whole)\(AppLanguage.current.locale.decimalSeparator ?? ",")\(rest < 10 ? "0" : "")\(rest)"
    }
}

/// How long something takes: a step at a time, or one tap for the usual lengths.
struct BusinessLengthRows: View {
    static let range = 15...480
    static let step = 15
    static let usual = [30, 45, 60, 90, 120, 180]

    @Binding var minutes: Int
    let identifier: String

    static func changed(_ minutes: Int, by step: Int) -> Int { min(max(minutes + step, range.lowerBound), range.upperBound) }

    var body: some View {
        HStack(spacing: 12) {
            stepButton("minus", by: -Self.step, isOff: minutes <= Self.range.lowerBound)
            Text(BusinessText.duration(minutes))
                .font(Editorial.display(26))
                .tracking(-0.4)
                .monospacedDigit()
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText(value: Double(minutes)))
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("\(identifier).length")
            stepButton("plus", by: Self.step, isOff: minutes >= Self.range.upperBound)
        }
        .padding(12)
        PostingDivider()
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Self.usual, id: \.self) { length in
                BusinessFormPill(title: BusinessText.duration(length), isOn: minutes == length) { minutes = length }
                    .accessibilityIdentifier("\(identifier).length.\(length)")
            }
        }
        .padding(12)
    }

    private func stepButton(_ icon: String, by step: Int, isOff: Bool) -> some View {
        BusinessStepButton(icon: icon, label: (step < 0 ? "business.service.length.less" : "business.service.length.more").localized, isOff: isOff) {
            minutes = Self.changed(minutes, by: step)
        }
        .accessibilityIdentifier(step < 0 ? "\(identifier).length.less" : "\(identifier).length.more")
    }
}

struct BusinessStepButton: View {
    let icon: String
    let label: String
    let isOff: Bool
    var size: CGFloat = 48
    let action: () -> Void

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { action() }
        } label: {
            Image(systemName: icon)
                .font(.system(size: size * 0.35, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(width: size, height: size)
                .background(JourneyVisual.softSurface, in: Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
        .buttonRepeatBehavior(.enabled)
        .disabled(isOff)
        .opacity(isOff ? 0.4 : 1)
        .accessibilityLabel(label)
    }
}

/// A short answer among others of the same width.
struct BusinessFormPill: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { action() }
        } label: {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 6)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Things that are there already and one tap away, side by side: customers, services, ready texts.
struct BusinessQuickPicks<Item>: View {
    let items: [Item]
    let title: (Item) -> String
    var isOn: (Item) -> Bool = { _ in false }
    let identifier: String
    let pick: (Item) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    BusinessChip(title: title(item), isOn: isOn(item)) { pick(item) }
                        .accessibilityIdentifier("\(identifier).\(index)")
                }
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 46)
        .padding(.horizontal, -16)
    }
}

/// A row that opens a menu.
struct BusinessMenuRow<Choices: View>: View {
    let icon: String
    let title: String
    let identifier: String
    @ViewBuilder let choices: Choices

    var body: some View {
        Menu { choices } label: {
            HStack(spacing: 10) {
                BusinessFormIcon(icon)
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(identifier)
    }
}

/// A quiet line under what it explains, or a warning.
struct BusinessFormNote: View {
    let text: String
    var isWarning = false

    var body: some View {
        Group {
            if isWarning {
                Label(text, systemImage: "exclamationmark.circle").foregroundColor(Theme.Colors.warning)
            } else {
                Text(text).foregroundColor(JourneyVisual.secondaryText)
            }
        }
        .font(.system(size: 13, weight: isWarning ? .medium : .regular))
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Languages customers write in, each named in itself. What was saved before in another way stays selectable.
struct BusinessLanguagePicks: View {
    static let names = [("uk", "Українська"), ("de", "Deutsch"), ("en", "English"), ("fr", "Français"), ("it", "Italiano")]

    let isOn: (String) -> Bool
    var others: [String] = []
    let identifier: String
    let pick: (String) -> Void

    static func name(_ code: String) -> String { names.first { $0.0 == code }?.1 ?? code }

    var body: some View {
        BusinessFlow(spacing: 8) {
            ForEach(Self.names.map(\.0) + others.filter { code in !Self.names.contains { $0.0 == code } }, id: \.self) { code in
                BusinessChip(title: Self.name(code), isOn: isOn(code)) { pick(code) }
                    .accessibilityIdentifier("\(identifier).language.\(code)")
            }
        }
    }
}

// MARK: - On the tickets

/// The night over the owner's street, the ground every ticket of the business stands on.
struct BusinessCoverNight<Content: View>: View {
    /// Where the street is, as a share of the width.
    var ground: CGFloat = 0.5
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        GeometryReader { poster in
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [Color(red: 0.055, green: 0.075, blue: 0.13), Color(red: 0.12, green: 0.15, blue: 0.21)],
                    startPoint: .top, endPoint: .bottom
                )
                BusinessNight(ground: min(poster.size.width * ground, 228))
                content(poster.size)
            }
            .frame(width: poster.size.width, height: poster.size.height, alignment: .top)
        }
        .environment(\.colorScheme, .dark)
    }
}

/// The lower part of a ticket: the answer that matters in large type, one line below it and something to look at.
struct BusinessStub<Sign: View>: View {
    let headline: String
    /// Lime once it is the owner's own answer.
    let isAnswered: Bool
    var line = ""
    var lines = 1
    @ViewBuilder let sign: Sign

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(Editorial.display(isAnswered ? 32 : 22))
                    .tracking(-0.6)
                    .monospacedDigit()
                    .foregroundColor(isAnswered ? JourneyVisual.lime : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                if !line.isEmpty {
                    Text(line)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(.white.opacity(0.65))
                        .lineLimit(lines)
                        .multilineTextAlignment(.leading)
                        .contentTransition(.numericText())
                }
            }
            Spacer(minLength: 0)
            sign
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.2), value: headline)
        .animation(.easeOut(duration: 0.2), value: line)
    }
}

/// A round sign on the stub, lime like the clock.
struct BusinessStubSign: View {
    let icon: String

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 20, weight: .bold))
            .foregroundColor(.black)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 48, height: 48)
            .background(JourneyVisual.lime, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A clock whose hands follow the time or the length that is chosen.
struct BusinessClock: View {
    let minutes: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(JourneyVisual.lime)
            ForEach(0..<4) { quarter in
                Capsule().fill(.black.opacity(0.35)).frame(width: 2, height: 4).offset(y: -18).rotationEffect(.degrees(Double(quarter) * 90))
            }
            hand(length: 10, width: 3.5, degrees: Double(minutes) * 0.5)
            hand(length: 15, width: 2.5, degrees: Double(minutes) * 6)
            Circle().fill(.black).frame(width: 6, height: 6)
        }
        .frame(width: 48, height: 48)
        .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.75), value: minutes)
        .accessibilityHidden(true)
    }

    private func hand(length: CGFloat, width: CGFloat, degrees: Double) -> some View {
        Capsule().fill(.black).frame(width: width, height: length).offset(y: -length / 2).rotationEffect(.degrees(degrees))
    }
}
