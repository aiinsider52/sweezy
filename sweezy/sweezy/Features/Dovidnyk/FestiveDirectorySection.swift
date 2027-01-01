import SwiftUI

/// The guide tab in the festive season: what is closed over the next days for the person's canton,
/// and a short to-do list for before the holidays.
struct FestiveDirectorySection: View {
    let country: ResidenceCountry
    let canton: Canton?
    let openAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            EditorialKicker(text: kicker)
            FestiveClosuresCard(country: country, canton: canton, openAll: openAll)
            if FestiveSeason.isBeforeHolidays(Date()) {
                FestiveBeforeHolidaysList(country: country)
                    .padding(.top, 6)
            }
        }
    }

    private var kicker: String {
        if country == .switzerland, let canton {
            return "festive.directory.kicker.canton".localized(with: canton.localizedName)
        }
        return "festive.directory.kicker.country".localized(with: country.name)
    }
}

/// Black card with the next three closed or short days and the calendar export.
struct FestiveClosuresCard: View {
    let country: ResidenceCountry
    let canton: Canton?
    let openAll: () -> Void

    @StateObject private var calendarService = EventCalendarService()
    @State private var calendarState: CalendarState = .idle

    private enum CalendarState: Equatable {
        case idle, adding, added, failed
    }

    private var seasonStartYear: Int { FestiveSeason.seasonStartYear(for: Date()) }
    private var allRows: [FestiveClosure] { FestiveClosures.rows(for: country, canton: canton) }
    private var nextRows: [FestiveClosure] {
        let upcoming = FestiveClosures.upcoming(for: country, canton: canton)
        return Array((upcoming.isEmpty ? allRows : upcoming).prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("festive.closures.home_title".localized)
                    .font(.system(size: 21, weight: .heavy))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Image(systemName: "snowflake")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(JourneyVisual.lime)
                    .accessibilityHidden(true)
            }
            .padding(.bottom, 6)

            ForEach(Array(nextRows.enumerated()), id: \.element.id) { index, row in
                closureRow(row)
                if index < nextRows.count - 1 {
                    Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                }
            }

            HStack(spacing: 8) {
                calendarButton
                Button(action: openAll) {
                    HStack(spacing: 6) {
                        Text("festive.directory.all_days".localized(with: "\(allRows.count)"))
                        Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold))
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .overlay(Capsule().stroke(Color.white.opacity(0.35), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
                .accessibilityIdentifier("festive.directory.all")
            }
            .padding(.top, 16)
        }
        .padding(18)
        .background(JourneyVisual.black, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityIdentifier("festive.directory.closures")
    }

    private func closureRow(_ row: FestiveClosure) -> some View {
        let date = row.date(seasonStartYear: seasonStartYear)
        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(row.day)")
                    .font(.system(size: 28, weight: .heavy))
                    .monospacedDigit()
                    .foregroundColor(.white)
                Text(Self.dayLine(date))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.6))
                    .lineLimit(1)
                    .fixedSize()
            }
            .frame(width: 58, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(row.name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(row.note)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.66))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            FestiveDarkStatusChip(status: row.status)
                .padding(.top, 4)
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var calendarButton: some View {
        if calendarState == .failed {
            ShareLink(item: calendarFile, preview: SharePreview(calendarFile.fileName)) {
                calendarLabel(title: "festive.closures.ics".localized, icon: "square.and.arrow.up")
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        } else {
            Button(action: addToCalendar) {
                calendarLabel(
                    title: calendarState == .added ? "festive.closures.added".localized : "festive.closures.add_calendar".localized,
                    icon: calendarState == .added ? "checkmark" : "calendar.badge.plus"
                )
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .medium))
            .disabled(calendarState == .adding || calendarState == .added)
            .accessibilityIdentifier("festive.directory.calendar")
        }
    }

    private func calendarLabel(title: String, icon: String) -> some View {
        HStack(spacing: 7) {
            if calendarState == .adding {
                ProgressView().tint(.black).controlSize(.small)
            } else {
                Image(systemName: icon).font(.system(size: 13, weight: .bold))
            }
            Text(title).lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.system(size: 14, weight: .bold))
        .foregroundColor(.black)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(JourneyVisual.lime, in: Capsule())
        .contentShape(Capsule())
    }

    private func addToCalendar() {
        calendarState = .adding
        let items = allRows.map { row in
            (title: "\(row.name) · \(row.status.title)", notes: row.note, date: row.date(seasonStartYear: seasonStartYear))
        }
        Task { @MainActor in
            do {
                _ = try await calendarService.addAllDay(items)
                calendarState = .added
            } catch {
                calendarState = .failed
            }
        }
    }

    private var calendarFile: FestiveCalendarFile {
        FestiveCalendarFile(
            fileName: "Sweezy-\(country.rawValue)-\(seasonStartYear).ics",
            text: FestiveClosures.icsCalendar(
                for: country,
                canton: canton,
                seasonStartYear: seasonStartYear,
                calendarName: "festive.closures.calendar_name".localized(with: country.name)
            )
        )
    }

    /// "груд., чт" under the day number.
    static func dayLine(_ date: Date) -> String {
        let locale = AppLanguage.current.locale
        let month = DateFormatter()
        month.locale = locale
        month.dateFormat = "LLL"
        let weekday = DateFormatter()
        weekday.locale = locale
        weekday.dateFormat = "EEE"
        return "\(month.string(from: date)), \(weekday.string(from: date))"
    }
}

/// The closure status on the black card: lime for a day off, an outline for a short day.
struct FestiveDarkStatusChip: View {
    let status: FestiveClosure.Status

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .lineLimit(1)
            .fixedSize()
            .foregroundColor(status == .dayOff ? .black : .white)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(background, in: Capsule())
            .overlay(Capsule().stroke(status == .shortDay ? Color.white.opacity(0.45) : .clear, lineWidth: 1))
    }

    private var title: String {
        status == .shortDay ? "festive.closures.status.short_chip".localized : status.title
    }

    private var background: Color {
        switch status {
        case .dayOff: return JourneyVisual.lime
        case .shortDay: return .clear
        case .partial: return Color.white.opacity(0.14)
        }
    }
}

/// "Before the holidays": two jobs worth doing while offices and pharmacies keep normal hours.
/// Ticks are kept per season, so next December starts clean.
struct FestiveBeforeHolidaysList: View {
    let country: ResidenceCountry

    @AppStorage("festive.todo.done") private var storedDone = ""

    private struct Item: Identifiable {
        let id: String
        let icon: String
        let title: String
        let note: String
    }

    private var items: [Item] {
        let region = country == .switzerland ? "ch" : "de"
        return [
            Item(id: "bills", icon: "doc.text", title: "festive.todo.bills".localized, note: "festive.todo.bills.note.\(region)".localized),
            Item(id: "meds", icon: "cross.case", title: "festive.todo.meds".localized, note: "festive.todo.meds.note".localized)
        ]
    }

    private var seasonPrefix: String { "\(FestiveSeason.seasonStartYear(for: Date()))." }

    private var done: Set<String> {
        Set(storedDone.split(separator: ",").map(String.init).filter { $0.hasPrefix(seasonPrefix) }.map { String($0.dropFirst(seasonPrefix.count)) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("festive.todo.title".localized)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(done.count)/\(items.count)")
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(.bottom, 2)

            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                row(item)
                if index < items.count - 1 {
                    Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
                }
            }
        }
        .accessibilityIdentifier("festive.directory.todo")
    }

    private func row(_ item: Item) -> some View {
        let isDone = done.contains(item.id)
        return Button {
            toggle(item.id)
        } label: {
            HStack(alignment: .top, spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isDone ? JourneyVisual.lime : Color.clear)
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(isDone ? Color.clear : JourneyVisual.softBorder, lineWidth: 1.5)
                    if isDone {
                        Image(systemName: "checkmark")
                            .font(.system(size: 13, weight: .heavy))
                            .foregroundColor(.black)
                    }
                }
                .frame(width: 26, height: 26)
                .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(isDone ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
                        .strikethrough(isDone, color: JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(item.note)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: item.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .padding(.top, 3)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: isDone) { _, new in new }
        .accessibilityAddTraits(isDone ? [.isSelected] : [])
        .accessibilityIdentifier("festive.todo.\(item.id)")
    }

    private func toggle(_ id: String) {
        var current = done
        if current.contains(id) { current.remove(id) } else { current.insert(id) }
        withAnimation(.easeOut(duration: 0.2)) {
            storedDone = current.sorted().map { seasonPrefix + $0 }.joined(separator: ",")
        }
    }
}
