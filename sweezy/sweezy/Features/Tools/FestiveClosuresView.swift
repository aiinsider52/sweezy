import SwiftUI
import UniformTypeIdentifiers

/// "What's closed over the holidays": 24 December to 6 January for CH, DE and AT, with the short days
/// that the public-holiday list leaves out, and an .ics export for the phone's calendar.
struct FestiveClosuresView: View {
    @State private var country: ResidenceCountry
    /// The person's canton: Swiss days off "in some cantons" read for it.
    private let canton: Canton?
    @StateObject private var calendarService = EventCalendarService()
    @State private var calendarState: CalendarState = .idle

    private enum CalendarState: Equatable {
        case idle, adding, added
        /// No access or no calendar: offer the .ics file instead.
        case failed(String)
    }

    init(country: ResidenceCountry, canton: Canton? = nil) {
        _country = State(initialValue: country)
        self.canton = canton
    }

    private var locale: Locale { AppLanguage.current.locale }
    private var seasonStartYear: Int { FestiveSeason.seasonStartYear(for: Date()) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                EditorialKicker(text: "festive.closures.kicker".localized)
                VStack(alignment: .leading, spacing: 2) {
                    Text("festive.closures.title.line1".localized.uppercased())
                    LimeMark(text: "festive.closures.title.line2".localized.uppercased())
                }
                .font(Editorial.display(30))
                .tracking(-0.6)
                .foregroundColor(JourneyVisual.primaryText)
                .padding(.top, 8)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)

                Text("festive.closures.lead".localized)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)

                countrySwitch
                    .padding(.top, 18)

                VStack(spacing: 0) {
                    ForEach(FestiveClosures.rows(for: country, canton: canton)) { row in
                        closureRow(row)
                    }
                }
                .padding(.top, 14)

                calendarButton
                    .padding(.top, 22)

                Text("festive.closures.footnote".localized)
                    .font(.system(size: 12))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 120)
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("festive.closures")
    }

    /// Adds the country's days to the phone's calendar; if that is not allowed, offers the same days as an .ics file.
    @ViewBuilder
    private var calendarButton: some View {
        let added = calendarState == .added
        Button {
            addToCalendar()
        } label: {
            HStack(spacing: 8) {
                if calendarState == .adding {
                    ProgressView().tint(JourneyVisual.primaryText)
                } else {
                    Image(systemName: added ? "checkmark" : "calendar.badge.plus")
                }
                Text((added ? "festive.closures.added" : "festive.closures.add_calendar").localized)
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(added ? .black : JourneyVisual.primaryText)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(added ? JourneyVisual.lime : Color.clear, in: Capsule())
            .overlay(Capsule().stroke(added ? Color.clear : JourneyVisual.primaryText, lineWidth: 1.2))
            .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .disabled(calendarState == .adding || added)
        .sensoryFeedback(.success, trigger: added)
        .accessibilityIdentifier("festive.closures.calendar")

        if case .failed(let message) = calendarState {
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                ShareLink(
                    item: calendarFile,
                    preview: SharePreview("festive.closures.calendar_name".localized(with: country.name))
                ) {
                    Label("festive.closures.ics".localized, systemImage: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(JourneyVisual.accentText)
                }
                .accessibilityIdentifier("festive.closures.ics")
            }
            .padding(.top, 10)
        }
    }

    private func addToCalendar() {
        calendarState = .adding
        let rows = FestiveClosures.rows(for: country, canton: canton)
        let items = rows.map { row in
            (title: "\(row.name) · \(row.status.title)", notes: row.note, date: row.date(seasonStartYear: seasonStartYear))
        }
        Task { @MainActor in
            do {
                _ = try await calendarService.addAllDay(items)
                calendarState = .added
            } catch {
                calendarState = .failed("festive.closures.calendar_failed".localized(with: error.localizedDescription))
            }
        }
    }

    private var countrySwitch: some View {
        HStack(spacing: 4) {
            ForEach(ResidenceCountry.allCases) { item in
                let selected = item == country
                Button {
                    country = item
                    if calendarState != .adding { calendarState = .idle }
                } label: {
                    Text(item.name)
                        .font(.system(size: 14, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundColor(selected ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(selected ? JourneyVisual.primaryText : Color.clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("festive.closures.country.\(item.rawValue)")
            }
        }
        .padding(4)
        .background(JourneyVisual.softSurface, in: Capsule())
        .sensoryFeedback(.selection, trigger: country)
    }

    private func closureRow(_ row: FestiveClosure) -> some View {
        let date = row.date(seasonStartYear: seasonStartYear)
        return VStack(spacing: 0) {
            Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(date.formatted(.dateTime.day().locale(locale)))
                        .font(.system(size: 30, weight: .black).monospacedDigit())
                        .tracking(-0.6)
                    Text("\(date.formatted(.dateTime.month(.abbreviated).locale(locale))) · \(date.formatted(.dateTime.weekday(.abbreviated).locale(locale)))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(width: 66, alignment: .leading)
                .foregroundColor(JourneyVisual.primaryText)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.name)
                            .font(.system(size: 16, weight: .heavy))
                            .foregroundColor(JourneyVisual.primaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        FestiveStatusChip(status: row.status)
                    }
                    Text(row.note)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 14)
        }
        .accessibilityElement(children: .combine)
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
}

/// Day off (ink), short day (pale lime) or only in some regions (outline).
struct FestiveStatusChip: View {
    let status: FestiveClosure.Status

    var body: some View {
        Text(status.title)
            .font(.system(size: 11, weight: .bold))
            .lineLimit(1)
            .fixedSize()
            .foregroundColor(foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(background, in: Capsule())
            .overlay(Capsule().stroke(status == .partial ? JourneyVisual.softBorder : Color.clear, lineWidth: 1))
    }

    private var foreground: Color {
        switch status {
        case .dayOff: return JourneyVisual.pageBackground
        case .shortDay: return JourneyCategoryPalette.lime.ink
        case .partial: return JourneyVisual.primaryText
        }
    }

    private var background: Color {
        switch status {
        case .dayOff: return JourneyVisual.primaryText
        case .shortDay: return JourneyCategoryPalette.lime.fill
        case .partial: return .clear
        }
    }
}

/// The .ics written to a temporary file when the share sheet asks for it.
struct FestiveCalendarFile: Transferable {
    let fileName: String
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .calendarEvent) { file in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.fileName)
            try Data(file.text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
