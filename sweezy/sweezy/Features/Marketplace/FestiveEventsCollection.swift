import SwiftUI

/// The market tab's events in the festive season: Christmas markets and shows from today to
/// 6 January, the person's canton first, with filters for markets, shows and what runs after Christmas.
struct FestiveEventsCollection: View {
    let events: [EventListing]
    let canton: String?
    let open: (EventListing) -> Void

    enum Filter: String, CaseIterable, Identifiable {
        case all, markets, shows, after
        var id: String { rawValue }
        var title: String { "festive.events.filter.\(rawValue)".localized }
    }

    @State private var filter: Filter = .all

    static let limit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("festive.events.title.line1".localized)
                LimeMark(text: "festive.events.title.line2".localized)
            }
            .font(.system(size: 26, weight: .heavy))
            .foregroundColor(JourneyVisual.primaryText)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Text(Self.subtitle())
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .padding(.top, 4)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases) { item in
                        filterChip(item)
                    }
                }
            }
            .scrollClipDisabled()
            .padding(.top, 14)

            let shown = Self.select(events, filter: filter, canton: canton)
            if shown.isEmpty {
                Text("festive.events.empty".localized)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .padding(.vertical, 18)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, event in
                        row(event)
                        if index < shown.count - 1 {
                            Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
                        }
                    }
                }
                .padding(.top, 8)
                .animation(.easeInOut(duration: 0.2), value: filter)
            }
        }
        .accessibilityIdentifier("festive.events.collection")
    }

    private func filterChip(_ item: Filter) -> some View {
        let selected = filter == item
        return Button {
            filter = item
        } label: {
            Text(item.title)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(selected ? .black : JourneyVisual.primaryText)
                .padding(.horizontal, 13)
                .frame(height: 36)
                .background(selected ? JourneyVisual.lime : Color.clear, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("festive.events.filter.\(item.rawValue)")
    }

    private func row(_ event: EventListing) -> some View {
        Button {
            open(event)
        } label: {
            HStack(alignment: .center, spacing: 12) {
                dateBlock(event)
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Self.meta(event))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                priceChip(event)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("marketplace.open".localized)
    }

    /// Dark tile: "СР 23 груд." for a show, "ДО 24 груд." for a market that is already on.
    private func dateBlock(_ event: EventListing) -> some View {
        let parts = Self.dateParts(event)
        return VStack(spacing: 0) {
            Text(parts.top)
                .font(.system(size: 10, weight: .heavy))
                .tracking(0.6)
                .foregroundColor(JourneyVisual.lime)
            Text(parts.day)
                .font(.system(size: 20, weight: .heavy))
                .monospacedDigit()
                .foregroundColor(.white)
            Text(parts.month)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.75))
        }
        .frame(width: 52, height: 58)
        .background(JourneyVisual.black, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func priceChip(_ event: EventListing) -> some View {
        let free = event.isFree
        let text = free ? "festive.events.free".localized : (event.priceInfo ?? "")
        return Group {
            if !text.isEmpty {
                Text(text)
                    .font(.system(size: 11, weight: .heavy))
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundColor(.black)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(free ? JourneyVisual.lime : Color.clear, in: Capsule())
                    .overlay(Capsule().stroke(free ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
            }
        }
    }

    // MARK: - Selection

    private static func isShow(_ event: EventListing) -> Bool { !FestiveSeason.isChristmasMarket(event) }

    /// Markets still on, and shows that start between today and 6 January.
    static func festiveEvents(_ events: [EventListing], now: Date = Date(), calendar: Calendar = .current) -> [EventListing] {
        let today = calendar.startOfDay(for: now)
        let end = seasonEnd(now: now, calendar: calendar)
        let markets = FestiveSeason.christmasMarkets(in: events, now: today)
        let shows = events.filter { event in
            guard isShow(event), let start = event.startsAt else { return false }
            return (event.endsAt ?? start) >= today && start < end
        }
        return shows + markets
    }

    static func select(_ events: [EventListing], filter: Filter, canton: String?, now: Date = Date(), calendar: Calendar = .current) -> [EventListing] {
        let festive = festiveEvents(events, now: now, calendar: calendar)
        let christmas = calendar.date(from: DateComponents(year: FestiveSeason.seasonStartYear(for: now, calendar: calendar), month: 12, day: 26)) ?? now
        let matching: [EventListing]
        switch filter {
        case .all: matching = festive
        case .markets: matching = festive.filter { FestiveSeason.isChristmasMarket($0) }
        case .shows: matching = festive.filter { isShow($0) }
        case .after: matching = festive.filter { ($0.endsAt ?? $0.startsAt ?? .distantPast) >= christmas }
        }
        // The person's canton first; shows before markets; then by date.
        let ordered = matching.sorted { lhs, rhs in
            let lhsLocal = lhs.canton == canton, rhsLocal = rhs.canton == canton
            if lhsLocal != rhsLocal { return lhsLocal }
            let lhsShow = isShow(lhs), rhsShow = isShow(rhs)
            if lhsShow != rhsShow { return lhsShow }
            return sortDate(lhs) < sortDate(rhs)
        }
        return Array(ordered.prefix(limit))
    }

    private static func sortDate(_ event: EventListing) -> Date {
        isShow(event) ? (event.startsAt ?? .distantFuture) : (event.endsAt ?? event.startsAt ?? .distantFuture)
    }

    /// The day after 6 January of the season.
    private static func seasonEnd(now: Date, calendar: Calendar) -> Date {
        let year = FestiveSeason.newYear(for: now, calendar: calendar)
        return calendar.date(from: DateComponents(year: year, month: 1, day: 7)) ?? now
    }

    // MARK: - Text

    /// "21 груд. – 6 січ. · ярмарки, вистави, Новий рік".
    static func subtitle(now: Date = Date(), calendar: Calendar = .current) -> String {
        let locale = AppLanguage.current.locale
        let year = FestiveSeason.newYear(for: now, calendar: calendar)
        let lastDay = calendar.date(from: DateComponents(year: year, month: 1, day: 6)) ?? now
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(locale)
        return "festive.events.subtitle".localized(with: now.formatted(style), lastDay.formatted(style))
    }

    private static func dateParts(_ event: EventListing) -> (top: String, day: String, month: String) {
        let locale = AppLanguage.current.locale
        let month = DateFormatter()
        month.locale = locale
        month.dateFormat = "LLL"
        let weekday = DateFormatter()
        weekday.locale = locale
        weekday.dateFormat = "EEE"
        let calendar = Calendar.current
        if isShow(event), let start = event.startsAt {
            return (weekday.string(from: start).uppercased(), "\(calendar.component(.day, from: start))", month.string(from: start))
        }
        let end = event.endsAt ?? event.startsAt ?? Date()
        return ("festive.events.until_short".localized.uppercased(), "\(calendar.component(.day, from: end))", month.string(from: end))
    }

    /// "Volkshaus Zürich · 20:00" for a show, "Sechseläutenplatz · Zürich" for a market.
    private static func meta(_ event: EventListing) -> String {
        let venue = event.venueName?.components(separatedBy: CharacterSet(charactersIn: ",(")).first?.trimmingCharacters(in: .whitespaces) ?? ""
        if isShow(event), let start = event.startsAt {
            let time = start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(AppLanguage.current.locale))
            return [venue.isEmpty ? event.city : venue, time].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if venue.isEmpty { return event.city }
        return venue.localizedCaseInsensitiveContains(event.city) ? venue : "\(venue) · \(event.city)"
    }
}
