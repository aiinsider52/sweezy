import SwiftUI

/// On the letters screen in the festive season: how deadlines move over the holidays, a worked
/// example from this season's days off, and a reminder to go through the post afterwards.
struct FestiveLetterHint: View {
    let country: ResidenceCountry
    let canton: Canton?

    @EnvironmentObject private var appContainer: AppContainer
    /// The reminder day once it is set ("2027-01-04"), so the button stays checked.
    @AppStorage("festive.letters.reminder") private var reminderDay = ""
    @State private var reminderFailed = false

    private var calendar: Calendar { .current }
    private var locale: Locale { AppLanguage.current.locale }
    private var seasonStartYear: Int { FestiveSeason.seasonStartYear(for: Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            rules
            if let example {
                exampleCard(example)
                    .padding(.top, 14)
            }
            if let reminderDate {
                reminderButton(reminderDate)
                    .padding(.top, 12)
            }
        }
        .accessibilityIdentifier("festive.letters.hint")
    }

    // MARK: Rules

    private var rules: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "snowflake")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 38, height: 38)
                .background(JourneyVisual.lime, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("festive.letters.title".localized)
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text("festive.letters.rule.shift".localized)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if country == .switzerland {
                    Text("festive.letters.rule.court_ch".localized)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(JourneyVisual.lime.opacity(0.16), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(JourneyVisual.lime.opacity(0.5), lineWidth: 1))
    }

    // MARK: Example

    private struct Example {
        let written: Date
        let moved: Date
        let reasons: [String]
    }

    /// The next day off this season, moved to the next working day, with the days it skips.
    private var example: Example? {
        let today = calendar.startOfDay(for: Date())
        guard let first = FestiveClosures.upcoming(for: country, canton: canton)
            .first(where: { $0.status == .dayOff && $0.date(seasonStartYear: seasonStartYear) >= today }) else { return nil }
        let written = first.date(seasonStartYear: seasonStartYear)
        let moved = FestiveClosures.nextWorkingDay(onOrAfter: written, country: country, canton: canton)
        guard moved > written else { return nil }

        let rows = FestiveClosures.rows(for: country, canton: canton)
        var reasons: [String] = []
        var day = written
        while day < moved {
            let month = calendar.component(.month, from: day), number = calendar.component(.day, from: day)
            let name = rows.first { $0.month == month && $0.day == number && $0.status == .dayOff }?.name
                ?? Self.weekdayName(day, locale: locale)
            reasons.append("festive.letters.skip".localized(with: "\(number)", name))
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? moved
        }
        return Example(written: written, moved: moved, reasons: reasons)
    }

    private func exampleCard(_ example: Example) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("festive.letters.example".localized.uppercased())
                .font(.system(size: 12, weight: .heavy))
                .tracking(0.7)
                .foregroundColor(JourneyVisual.secondaryText)
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("festive.letters.deadline".localized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                    Text(Self.dayWithWeekday(example.moved, locale: locale))
                        .font(.system(size: 22, weight: .heavy))
                        .foregroundColor(JourneyVisual.primaryText)
                    HStack(spacing: 4) {
                        Text("festive.letters.in_letter".localized)
                        Text(Self.shortDay(example.written, locale: locale))
                            .strikethrough(true, color: JourneyVisual.secondaryText)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                }
                Spacer(minLength: 8)
                Text(example.reasons.joined(separator: ", "))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 160, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(JourneyVisual.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Reminder

    /// The first working day after the holidays (2 January ends the Swiss court break).
    private var reminderDate: Date? {
        let year = FestiveSeason.newYear(for: Date())
        guard let third = calendar.date(from: DateComponents(year: year, month: 1, day: 3)) else { return nil }
        let day = FestiveClosures.nextWorkingDay(onOrAfter: third, country: country, canton: canton)
        guard let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day), morning > Date() else { return nil }
        return morning
    }

    private func reminderButton(_ date: Date) -> some View {
        let key = Self.dayKey(date)
        let isSet = reminderDay == key
        let dayText = date.formatted(.dateTime.day().month(.wide).locale(locale))
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await scheduleReminder(at: date, key: key) }
            } label: {
                Label(
                    isSet ? "festive.letters.reminder_set".localized(with: dayText) : "festive.letters.remind".localized(with: dayText),
                    systemImage: isSet ? "checkmark.circle.fill" : "bell"
                )
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(isSet ? JourneyVisual.accentText : JourneyVisual.primaryText)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(isSet ? JourneyVisual.lime.opacity(0.22) : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(isSet ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
            .disabled(isSet)
            .accessibilityIdentifier("festive.letters.remind")

            Text(reminderFailed ? "festive.letters.reminder_failed".localized : "festive.letters.reminder_note".localized)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(reminderFailed ? Theme.Colors.warning : JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func scheduleReminder(at date: Date, key: String) async {
        let service = appContainer.notificationService
        if !service.isAuthorized {
            _ = await service.requestPermission()
        }
        let ok = await service.scheduleReminder(
            id: "festive.letters.\(key)",
            title: "festive.letters.reminder.title".localized,
            body: "festive.letters.reminder.body".localized,
            at: date
        )
        reminderFailed = !ok
        if ok { reminderDay = key }
    }

    // MARK: Formatting

    private static func dayKey(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "28 груд., пн".
    static func dayWithWeekday(_ date: Date, locale: Locale) -> String {
        "\(shortDay(date, locale: locale)), \(formatter("EEE", locale).string(from: date))"
    }

    /// "26 груд.".
    static func shortDay(_ date: Date, locale: Locale) -> String {
        "\(Calendar.current.component(.day, from: date)) \(formatter("LLL", locale).string(from: date))"
    }

    static func weekdayName(_ date: Date, locale: Locale) -> String {
        let name = formatter("cccc", locale).string(from: date)
        // Ukrainian weekdays are common nouns; German and English capitalise them.
        return locale.language.languageCode?.identifier == "uk" ? name.lowercased(with: locale) : name
    }

    private static func formatter(_ format: String, _ locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = format
        return formatter
    }
}
