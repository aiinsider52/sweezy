import SwiftUI

enum CVFocus: Hashable {
    case name, title, city, email, phone, link, skill, profile
    case school, degree, company, role, place, details
    case language(UUID)
}

/// A labelled box to type in. Big text, a border one can see, and a tick once it is filled in.
struct CVField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let field: CVFocus
    var focus: FocusState<CVFocus?>.Binding
    let identifier: String
    var keyboard: UIKeyboardType = .default
    var content: UITextContentType?
    var isDone: Bool?
    var submit: SubmitLabel = .next
    var onSubmit: () -> Void = {}

    private var isFocused: Bool { focus.wrappedValue == field }
    private var isLatinOnly: Bool { keyboard == .emailAddress || keyboard == .URL }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .accessibilityHidden(true)
            HStack(spacing: 10) {
                TextField("", text: $text, prompt: Text(placeholder).foregroundColor(JourneyVisual.secondaryText.opacity(0.6)))
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .keyboardType(keyboard)
                    .textContentType(content)
                    .textInputAutocapitalization(isLatinOnly ? .never : (field == .name || field == .city || field == .place ? .words : .sentences))
                    .autocorrectionDisabled(isLatinOnly || field == .name || field == .school)
                    .submitLabel(submit)
                    .focused(focus, equals: field)
                    .onSubmit(onSubmit)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier(identifier)
                if isDone ?? !text.trimmed.isEmpty {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .black))
                        .foregroundColor(.black)
                        .frame(width: 24, height: 24)
                        .background(JourneyVisual.lime, in: Circle())
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 58)
            .cvBox(isFocused: isFocused)
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = field }
            .animation(.spring(response: 0.35, dampingFraction: 0.65), value: isDone ?? !text.trimmed.isEmpty)
        }
    }
}

/// The same box for several lines. It grows with the text.
struct CVTextBox: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let field: CVFocus
    var focus: FocusState<CVFocus?>.Binding
    let identifier: String
    var lines = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(JourneyVisual.secondaryText.opacity(0.6)), axis: .vertical)
                .lineLimit(lines...)
                .font(.system(size: 17, weight: .medium))
                .lineSpacing(3)
                .foregroundColor(JourneyVisual.primaryText)
                .focused(focus, equals: field)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
                .padding(16)
                .cvBox(isFocused: focus.wrappedValue == field)
                .contentShape(Rectangle())
                .onTapGesture { focus.wrappedValue = field }
        }
    }
}

extension View {
    func cvBox(isFocused: Bool = false, cornerRadius: CGFloat = 20) -> some View {
        background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(isFocused ? JourneyVisual.primaryText : JourneyVisual.softBorder, lineWidth: isFocused ? 2 : 1.5)
            }
            .animation(.easeOut(duration: 0.18), value: isFocused)
    }

    /// Tells whether the keyboard is up, so that bars and pictures can make room for it.
    func onKeyboard(_ isUp: Binding<Bool>) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { isUp.wrappedValue = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { isUp.wrappedValue = false }
        }
    }
}

/// Puts the keyboard away. It stands in the app's own bar: a button in the system's bar above the keyboard
/// was the only way out of a form, and with a hardware keyboard it could stop answering.
struct KeyboardAwayButton: View {
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "keyboard.chevron.compact.down")
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(width: 58, height: 58)
                .background(JourneyVisual.softSurface, in: Circle())
                .overlay { Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
                .contentShape(Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
        .accessibilityLabel("keyboard.hide".localized)
        .accessibilityIdentifier(identifier)
        .transition(.scale(scale: 0.5).combined(with: .opacity))
    }
}

struct CVStepTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Editorial.display(30))
            .tracking(-0.9)
            .foregroundColor(JourneyVisual.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

struct CVGroupTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .heavy))
            .tracking(-0.3)
            .foregroundColor(JourneyVisual.primaryText)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A word to tap. Chosen words are black, offers have an outline.
struct CVChip: View {
    let title: String
    var isChosen = false
    var icon: String?
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if !isChosen { Image(systemName: icon ?? "plus").font(.system(size: 12, weight: .black)) }
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if isChosen { Image(systemName: icon ?? "xmark").font(.system(size: 11, weight: .black)).foregroundColor(isDark ? .black : JourneyVisual.lime) }
            }
            .foregroundColor(isChosen ? (isDark ? .black : .white) : JourneyVisual.primaryText)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .frame(minHeight: 44)
            .background(isChosen ? (isDark ? Color.white : PaperworkStyle.ink) : Color.clear, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(isChosen ? Color.clear : JourneyVisual.softBorder, lineWidth: 1.5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .transition(.scale(scale: 0.7).combined(with: .opacity))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// Seven steps from the first words to the mother tongue.
struct CVLanguageRow: View {
    let name: String
    @Binding var level: String
    let remove: () -> Void

    private var current: CVLanguageLevel? { CVLanguageLevel(level) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: 20, weight: .heavy))
                        .foregroundColor(JourneyVisual.primaryText)
                    Text(current.map(Self.title) ?? "cv.level.choose".localized)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 0)
                Button(action: remove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .black))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .frame(width: 44, height: 44, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("cv.remove".localized(with: name))
            }
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(CVLanguageLevel.allCases, id: \.self) { step in
                    let isOn = current.map { step <= $0 } ?? false
                    Button { level = step.stored } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(isOn ? JourneyVisual.lime : JourneyVisual.softBorder)
                                .frame(height: 16 + CGFloat(step.rawValue) * 5)
                            Group {
                                if step == .native { Image(systemName: "heart.fill").font(.system(size: 11, weight: .bold)) } else { Text(verbatim: step.code) }
                            }
                            .font(.system(size: 13, weight: current == step ? .black : .semibold))
                            .foregroundColor(current == step ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
                            .frame(height: 16)
                        }
                        .frame(maxWidth: .infinity, minHeight: 74, alignment: .bottom)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
                    .accessibilityLabel(Self.title(step))
                    .accessibilityAddTraits(current == step ? .isSelected : [])
                }
            }
            .animation(.spring(response: 0.36, dampingFraction: 0.68), value: level)
        }
        .padding(18)
        .cvBox(cornerRadius: 26)
    }

    static func title(_ level: CVLanguageLevel) -> String { "cv.level.\(level)".localized }
}

/// From when to when, set with wheels. No dates to type and none to get wrong.
struct CVPeriodPicker: View {
    enum Side { case start, end }

    @Binding var text: String
    var hasMonths = true
    /// "I still work here".
    let currentTitle: String
    /// Studies can end in the future.
    var yearsAhead = 0
    @State private var period: CVPeriod
    @State private var open: Side?

    init(text: Binding<String>, hasMonths: Bool = true, currentTitle: String, yearsAhead: Int = 0) {
        _text = text
        self.hasMonths = hasMonths
        self.currentTitle = currentTitle
        self.yearsAhead = yearsAhead
        _period = State(initialValue: CVPeriod(text.wrappedValue) ?? CVPeriod())
    }

    private var today: DateComponents { PaperworkDate.calendar.dateComponents([.year, .month], from: Date()) }
    private var thisYear: Int { today.year ?? 2026 }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("cv.period".localized)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    tile(.start, title: "cv.period.from".localized, value: period.start?.text)
                    Image(systemName: "arrow.right").font(.system(size: 14, weight: .black)).foregroundColor(JourneyVisual.secondaryText)
                    tile(.end, title: "cv.period.to".localized, value: period.isCurrent ? "cv.period.now".localized : period.end?.text)
                }
                .padding(8)
                if let open {
                    wheels(open)
                        .frame(height: 150)
                        .clipped()
                        .transition(.opacity)
                }
                Rectangle().fill(JourneyVisual.softBorder).frame(height: 1)
                Toggle(isOn: Binding { period.isCurrent } set: { setCurrent($0) }) {
                    Text(currentTitle).font(.system(size: 16, weight: .bold)).foregroundColor(JourneyVisual.primaryText)
                }
                .tint(JourneyVisual.accentStrong)
                .padding(.horizontal, 16)
                .frame(minHeight: 56)
                .accessibilityIdentifier("cv.period.current")
            }
            .cvBox(cornerRadius: 24)
            if CVPeriod(text) == nil, !text.trimmed.isEmpty {
                Text("cv.period.typed".localized(with: text))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
        }
        .onChange(of: period) { _, new in if new.start != nil { text = new.text(.ukrainian) } }
    }

    private func tile(_ side: Side, title: String, value: String?) -> some View {
        Button { toggle(side) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundColor(open == side ? PaperworkStyle.limeSecondary : JourneyVisual.secondaryText)
                Text(value ?? "—")
                    .font(.system(size: 21, weight: .black))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundColor(open == side ? .black : JourneyVisual.primaryText)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(open == side ? JourneyVisual.lime : Color.clear, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "")
        .accessibilityIdentifier(side == .start ? "cv.period.start" : "cv.period.end")
    }

    private func toggle(_ side: Side) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            if open == side { open = nil; return }
            // The wheels stand somewhere, so what they show is what is written.
            let now = CVPeriod.Mark(year: thisYear, month: hasMonths ? today.month : nil)
            if side == .start, period.start == nil { period.start = CVPeriod.Mark(year: thisYear - 1, month: hasMonths ? 1 : nil) }
            if side == .end {
                if period.start == nil { period.start = CVPeriod.Mark(year: thisYear - 1, month: hasMonths ? 1 : nil) }
                if period.end == nil { period.end = max(now, period.start ?? now) }
                period.isCurrent = false
            }
            open = side
        }
    }

    private func setCurrent(_ isOn: Bool) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            period.isCurrent = isOn
            if isOn {
                period.end = nil
                if open == .end { open = nil }
                if period.start == nil { toggle(.start) }
            }
        }
    }

    private func wheels(_ side: Side) -> some View {
        let mark = Binding<CVPeriod.Mark> {
            (side == .start ? period.start : period.end) ?? CVPeriod.Mark(year: thisYear, month: hasMonths ? 1 : nil)
        } set: { new in
            if side == .start {
                period.start = new
                if let end = period.end, end < new { period.end = new }
            } else {
                period.end = new
                if let start = period.start, new < start { period.start = new }
            }
        }
        return HStack(spacing: 0) {
            if hasMonths {
                Picker("cv.period.month".localized, selection: Binding { mark.wrappedValue.month ?? 1 } set: { mark.wrappedValue.month = $0 }) {
                    ForEach(1...12, id: \.self) { Text(verbatim: Self.months[$0 - 1]).tag($0) }
                }
                .pickerStyle(.wheel)
            }
            Picker("cv.period.year".localized, selection: Binding { mark.wrappedValue.year } set: { mark.wrappedValue.year = $0 }) {
                ForEach((min(1955, mark.wrappedValue.year)...max(thisYear + yearsAhead, mark.wrappedValue.year)).reversed(), id: \.self) { Text(verbatim: "\($0)").tag($0) }
            }
            .pickerStyle(.wheel)
        }
        .id(side)
    }

    private static var months: [String] {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.current.locale
        return formatter.standaloneMonthSymbols.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    }
}

/// A job or a school on the way here.
struct CVTimelineRow: View {
    let period: String
    let title: String
    let place: String
    let details: String
    let isLast: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Circle()
                    .fill(JourneyVisual.lime)
                    .frame(width: 12, height: 12)
                    .overlay { Circle().stroke(PaperworkStyle.ink, lineWidth: 4) }
                    .frame(width: 20, height: 24)
                VStack(alignment: .leading, spacing: 3) {
                    if !period.isEmpty {
                        Text(period).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundColor(JourneyVisual.secondaryText)
                    }
                    Text(title)
                        .font(.system(size: 19, weight: .heavy))
                        .tracking(-0.2)
                        .foregroundColor(JourneyVisual.primaryText)
                    if !place.isEmpty {
                        Text(place).font(.system(size: 15, weight: .semibold)).foregroundColor(JourneyVisual.secondaryText)
                    }
                    if !details.isEmpty {
                        Text(details)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(JourneyVisual.primaryText.opacity(0.85))
                            .lineLimit(2)
                            .padding(.top, 4)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "pencil")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 40, height: 40)
                    .background(JourneyVisual.softSurface, in: Circle())
            }
            .padding(.vertical, 12)
            .background(alignment: .topLeading) {
                if !isLast {
                    Rectangle().fill(JourneyVisual.softBorder).frame(width: 2).padding(.leading, 9).padding(.top, 40).offset(y: 8)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
        .accessibilityElement(children: .combine)
        .accessibilityHint("cv.entry.edit".localized)
    }
}

/// Nothing here yet: one lime card with the first step on it.
struct CVFirstEntryCard: View {
    let title: String
    let note: String
    let pose: SweezyCompanionPose
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title)
                        .font(Editorial.display(24))
                        .tracking(-0.6)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(note)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(PaperworkStyle.limeSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .black))
                        .foregroundColor(JourneyVisual.lime)
                        .frame(width: 58, height: 58)
                        .background(Color.black, in: Circle())
                }
                .multilineTextAlignment(.leading)
                .foregroundColor(.black)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                PaperworkMascot(pose: pose, size: 146).padding(.trailing, 6)
            }
            .frame(minHeight: 196)
            .background(JourneyVisual.lime)
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
        .festiveSnow(cornerRadius: 32)
        .accessibilityElement(children: .combine)
    }
}

struct CVAddButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .black))
                    .foregroundColor(.black)
                    .frame(width: 34, height: 34)
                    .background(JourneyVisual.lime, in: Circle())
                Text(title).font(.system(size: 17, weight: .heavy)).foregroundColor(JourneyVisual.primaryText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 60)
            .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(JourneyVisual.softBorder, style: StrokeStyle(lineWidth: 2, dash: [7, 6])) }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
    }
}
