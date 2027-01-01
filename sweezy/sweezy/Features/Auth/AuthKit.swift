import SwiftUI

/// Shared frame for the account screens: kicker and close on top, the story picture as an
/// inset card, an uppercase headline with a lime marker on its second line, then the form.
struct AuthScaffold<Content: View>: View {
    let scene: String?
    let eyebrow: String
    let headline: String
    let headlineMark: String
    let subtitle: String
    var closeIdentifier = "auth.close"
    let onClose: () -> Void
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack {
            JourneyPageBackground()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    AuthTopBar(eyebrow: eyebrow, closeIdentifier: closeIdentifier, onClose: onClose)

                    if let scene {
                        AuthSceneCard(scene: scene)
                            .padding(.top, 14)
                            .scaleEffect(appeared || reduceMotion ? 1 : 0.97)
                    }

                    AuthHeadline(line: headline, mark: headlineMark, subtitle: subtitle)
                        .padding(.top, scene == nil ? 18 : 22)
                        .opacity(appeared || reduceMotion ? 1 : 0)
                        .offset(y: appeared || reduceMotion ? 0 : 12)

                    content
                        .padding(.top, 24)
                        .opacity(appeared || reduceMotion ? 1 : 0)
                        .offset(y: appeared || reduceMotion ? 0 : 18)
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.88)) {
                appeared = true
            }
        }
    }
}

/// Lime dot and kicker on the left, an outlined close button on the right.
struct AuthTopBar<Leading: View>: View {
    let eyebrow: String
    var closeIdentifier = "auth.close"
    var closeDisabled = false
    let onClose: () -> Void
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: 10) {
            leading
            HStack(spacing: 7) {
                Circle().fill(JourneyVisual.lime).frame(width: 8, height: 8)
                EditorialKicker(text: eyebrow, color: JourneyVisual.primaryText)
            }
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1))
                    .contentShape(Circle())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
            .disabled(closeDisabled)
            .accessibilityLabel("common.close".localized)
            .accessibilityIdentifier(closeIdentifier)
        }
        .frame(minHeight: 44)
    }
}

extension AuthTopBar where Leading == EmptyView {
    init(eyebrow: String, closeIdentifier: String = "auth.close", closeDisabled: Bool = false, onClose: @escaping () -> Void) {
        self.init(eyebrow: eyebrow, closeIdentifier: closeIdentifier, closeDisabled: closeDisabled, onClose: onClose) { EmptyView() }
    }
}

/// The story picture as a rounded inset card, like the tool screens.
struct AuthSceneCard: View {
    let scene: String
    var height: CGFloat = 150
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    /// The mascot wears a tall hat during the season, so the crop moves up to keep it in the picture.
    private var focusY: CGFloat { festiveDecor && FestiveSeason.isSeasonNow ? 0.1 : 0.42 }

    var body: some View {
        Color.clear
            .frame(height: height)
            .frame(maxWidth: .infinity)
            .overlay { FocusedSceneImage(name: "story-\(scene)", focusY: focusY) }
            .cropped(to: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// "КОНТО / ERSTELLEN": heavy uppercase, the second line under a lime marker.
struct AuthHeadline: View {
    let line: String
    let mark: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(line.uppercased())
                LimeMark(text: mark.uppercased())
            }
            .font(Editorial.display(34))
            .tracking(-0.9)
            .foregroundColor(JourneyVisual.primaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Six digit cells over one hidden field, so paste and the keyboard's code suggestion work.
struct AuthCodeField: View {
    @Binding var code: String
    var focus: FocusState<Bool>.Binding
    var label: String
    var identifier = "auth.code"

    private var digits: [Character] { Array(code.filter(\.isNumber).prefix(6)) }

    var body: some View {
        ZStack {
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused(focus)
                .foregroundStyle(.clear)
                .tint(.clear)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)

            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { index in
                    cell(at: index)
                }
            }
            .allowsHitTesting(false)
        }
        .frame(height: 62)
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
        .onChange(of: code) { _, newValue in
            let filtered = String(newValue.filter(\.isNumber).prefix(6))
            if filtered != newValue { code = filtered }
        }
    }

    private func cell(at index: Int) -> some View {
        let hasValue = index < digits.count
        let isCurrent = focus.wrappedValue && digits.count < 6 && index == digits.count

        return Text(hasValue ? String(digits[index]) : "")
            .font(.system(size: 26, weight: .heavy).monospacedDigit())
            .foregroundStyle(JourneyVisual.primaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 60)
            .background(hasValue ? Theme.Colors.card : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isCurrent ? JourneyVisual.primaryText : (hasValue ? JourneyVisual.primaryText.opacity(0.28) : JourneyVisual.softBorder),
                        lineWidth: isCurrent ? 2 : 1
                    )
            )
            .overlay(alignment: .bottom) {
                if isCurrent {
                    Capsule().fill(JourneyVisual.lime).frame(width: 18, height: 3).padding(.bottom, 10)
                }
            }
            .animation(.easeOut(duration: 0.15), value: digits.count)
    }
}

/// Quiet text action under a form ("Code erneut senden").
struct AuthTextButton: View {
    let title: String
    var icon: String? = nil
    var isEnabled = true
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon { Image(systemName: icon) }
                Text(title).underline(isEnabled, color: JourneyVisual.lime)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(isEnabled ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityIdentifier(identifier ?? title)
    }
}

/// Labelled input: the caption sits inside the field, the icon chip turns lime on focus.
struct AuthField<Field: Hashable>: View {
    let label: String
    let placeholder: String
    let icon: String
    @Binding var text: String
    var focus: FocusState<Field?>.Binding
    let field: Field
    var isSecure = false
    var contentType: UITextContentType? = nil
    var keyboardType: UIKeyboardType = .default
    var capitalization: TextInputAutocapitalization = .never
    var submitLabel: SubmitLabel = .next
    var identifier: String? = nil
    var onSubmit: () -> Void = {}

    @State private var revealed = false

    private var isFocused: Bool { focus.wrappedValue == field }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(isFocused ? .black : JourneyVisual.primaryText)
                .frame(width: 36, height: 36)
                .background(isFocused ? JourneyVisual.lime : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isFocused ? JourneyVisual.accentText : JourneyVisual.secondaryText)
                input
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(JourneyVisual.primaryText)
                    .textContentType(contentType)
                    .keyboardType(keyboardType)
                    .textInputAutocapitalization(capitalization)
                    .autocorrectionDisabled()
                    .focused(focus, equals: field)
                    .submitLabel(submitLabel)
                    .onSubmit(onSubmit)
                    .accessibilityIdentifier(identifier ?? label)
            }

            if isSecure {
                Button { revealed.toggle() } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealed ? "auth.password.hide".localized : "auth.password.show".localized)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, isSecure ? 6 : 14)
        .frame(height: 64)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isFocused ? JourneyVisual.primaryText : JourneyVisual.softBorder, lineWidth: isFocused ? 1.5 : 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = field }
        .animation(.easeOut(duration: 0.18), value: isFocused)
    }

    @ViewBuilder
    private var input: some View {
        if isSecure && !revealed {
            SecureField("", text: $text, prompt: Text(placeholder).foregroundColor(JourneyVisual.secondaryText.opacity(0.7)))
        } else {
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(JourneyVisual.secondaryText.opacity(0.7)))
        }
    }
}

/// Ink capsule with the arrow in a lime disc, the app's main call to action.
struct AuthPrimaryButton: View {
    let title: String
    var isLoading = false
    var isEnabled = true
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                ZStack {
                    Circle().fill(isEnabled ? JourneyVisual.lime : JourneyVisual.primaryText.opacity(0.12))
                    if isLoading {
                        ProgressView().tint(.black).scaleEffect(0.8)
                    } else {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(isEnabled ? .black : JourneyVisual.secondaryText)
                    }
                }
                .frame(width: 40, height: 40)
            }
            .foregroundColor(isEnabled ? JourneyVisual.pageBackground : JourneyVisual.secondaryText)
            .padding(.leading, 22)
            .padding(.trailing, 8)
            .frame(height: 56)
            .background(isEnabled ? JourneyVisual.primaryText : JourneyVisual.softSurface, in: Capsule())
            .festiveSnow(cornerRadius: 28, when: isEnabled)
            .overlay(Capsule().strokeBorder(isEnabled ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
        .disabled(!isEnabled || isLoading)
        .accessibilityIdentifier(identifier ?? title)
        .animation(.easeOut(duration: 0.2), value: isEnabled)
    }
}

/// Inline message under the form: errors in coral, hints in neutral.
struct AuthNotice: View {
    let text: String
    var icon = "exclamationmark.circle.fill"
    var tint = Color(red: 0.86, green: 0.36, blue: 0.27)

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(tint)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 1))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

/// "Already have an account? Sign in" style row.
struct AuthSwitchRow: View {
    let prompt: String
    let action: String
    var identifier: String? = nil
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                Text(prompt).foregroundColor(JourneyVisual.secondaryText)
                Text(action)
                    .fontWeight(.bold)
                    .foregroundColor(JourneyVisual.primaryText)
                    .underline(color: JourneyVisual.lime)
            }
            .font(.system(size: 15))
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier ?? action)
    }
}

/// Small print with a shield: where the account data lives.
struct AuthSecurityNote: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield.fill")
                .foregroundColor(JourneyVisual.accentText)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
    }
}
