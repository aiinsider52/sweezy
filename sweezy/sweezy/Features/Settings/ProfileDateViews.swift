import SwiftUI

extension ProfileDateKind {
    var label: String {
        (self == .arrival ? "settings.profile.arrival" : "settings.profile.expiry").localized
    }

    fileprivate var range: ClosedRange<Date> {
        let calendar = Calendar.current
        let today = Date()
        switch self {
        case .arrival: return (calendar.date(byAdding: .year, value: -60, to: today) ?? today)...today
        case .permitExpiry:
            return (calendar.date(byAdding: .year, value: -5, to: today) ?? today)...(calendar.date(byAdding: .year, value: 15, to: today) ?? today)
        }
    }
}

enum ProfileDateText {
    static func long(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).year().locale(AppLanguage.current.locale))
    }
}

/// Choosing one date of the profile. Nothing is saved until the person presses the button, which names the date.
struct ProfileDateSheet: View {
    let kind: ProfileDateKind
    let hasDate: Bool
    let onSave: (Date?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(kind: ProfileDateKind, date: Date?, onSave: @escaping (Date?) -> Void) {
        self.kind = kind
        self.hasDate = date != nil
        self.onSave = onSave
        let range = kind.range
        _date = State(initialValue: min(max(date ?? Date(), range.lowerBound), range.upperBound))
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(kind.label)
                        .font(.system(size: 26, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Text((kind == .arrival ? "profile.date.arrival.hint" : "profile.date.expiry.hint").localized)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                DatePicker(kind.label, selection: $date, in: kind.range, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .tint(JourneyVisual.accentStrong)
                    .environment(\.locale, AppLanguage.current.locale)
                    .padding(8)
                    .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                if hasDate {
                    Button(role: .destructive) {
                        onSave(nil)
                        dismiss()
                    } label: {
                        Text("profile.date.remove".localized)
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .accessibilityIdentifier("profile.date.remove")
                }
            }
            .padding(20)
            .padding(.top, 8)
        }
        .background(JourneyPageBackground())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            AuthPrimaryButton(title: "profile.date.save".localized(with: ProfileDateText.long(date)), identifier: "profile.date.save") {
                onSave(UserProfile.chosenDate(date))
                dismiss()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

/// Asks once about a date that version 2.5 may have filled in by itself. Shows nothing when all dates are the person's own.
struct ConfirmProfileDateCard: View {
    /// Inside the card, so that no gap is left when there is nothing to ask.
    var topPadding: CGFloat = 0
    @EnvironmentObject private var appContainer: AppContainer
    @State private var editing: ProfileDateKind?

    var body: some View {
        // The sheet hangs on the container: the card itself goes away as soon as a date is answered.
        VStack(spacing: 0) {
            if let kind = appContainer.userProfile?.datesToConfirm.first, let date = appContainer.userProfile?[date: kind] {
                card(kind, date).padding(.top, topPadding)
            }
        }
        .sheet(item: $editing) { kind in
            ProfileDateSheet(kind: kind, date: appContainer.userProfile?[date: kind]) { appContainer.setProfileDate($0, for: kind) }
        }
    }

    private func card(_ kind: ProfileDateKind, _ date: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                JourneyCategoryIcon(symbol: "calendar.badge.exclamationmark", swatch: JourneyCategoryPalette.sand, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text((kind == .arrival ? "profile.date.confirm.arrival" : "profile.date.confirm.expiry").localized(with: ProfileDateText.long(date)))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("profile.date.confirm.why".localized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)

            FlowLayout(spacing: 8) {
                answer("profile.date.confirm.yes", filled: true, identifier: "profile.date.confirm.yes") {
                    appContainer.setProfileDate(date, for: kind)
                }
                answer("profile.date.confirm.change", identifier: "profile.date.confirm.change") { editing = kind }
                answer("profile.date.confirm.remove", identifier: "profile.date.confirm.remove") {
                    appContainer.setProfileDate(nil, for: kind)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        .accessibilityIdentifier("profile.date.confirm")
    }

    private func answer(_ key: String, filled: Bool = false, identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2), action)
        } label: {
            Text(key.localized)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(filled ? .black : JourneyVisual.primaryText)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(filled ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityIdentifier(identifier)
    }
}
