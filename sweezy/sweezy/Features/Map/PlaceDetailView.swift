import MapKit
import SwiftUI

/// Full page of a place: what it is, whether it is open now, how to get there and where the data comes from.
struct PlaceDetailView: View {
    let place: Place
    var distance: String?
    var travel: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var appContainer: AppContainer

    private var now: Date { Date() }
    private var state: PlaceOpenState { place.openState(at: now, holiday: place.holidayName(on:)) }
    private var directions: URL? { MapDirections.url(to: place.coordinate.clLocationCoordinate, name: place.name) }

    /// Services minus the one the category already says.
    private var services: [String] {
        place.services.filter { $0.caseInsensitiveCompare(place.category.localizedName) != .orderedSame }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                PlacePhotoView(place: place, symbolSize: 64)
                    .frame(maxWidth: .infinity)
                    .frame(height: 270)
                    .accessibilityHidden(true)
                page.padding(.top, -26)
            }
            .padding(.bottom, 24)
        }
        .background(JourneyVisual.pageBackground)
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .top) { controls }
        .accessibilityIdentifier("place.detail")
    }

    private var controls: some View {
        HStack(spacing: 9) {
            MapCircleButton(icon: "chevron.left", label: "common.close".localized) { dismiss() }
                .accessibilityIdentifier("place.detail.close")
            Spacer()
            if let directions {
                ShareLink(item: directions, subject: Text(place.name), message: Text("\(place.name), \(address)")) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .frame(width: 44, height: 44)
                        .background(JourneyVisual.chrome, in: Circle())
                        .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
                }
                .accessibilityLabel("common.share".localized)
            }
            let saved = appContainer.savedItems.isPlaceSaved(place.id)
            MapCircleButton(icon: saved ? "heart.fill" : "heart", isActive: saved, label: "journey.map.save_place".localized) {
                appContainer.savedItems.togglePlace(place.id)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            buttons.padding(.top, 18)
            if let description = place.localizedDescription(for: appContainer.currentLocale), !description.isEmpty {
                Text(description)
                    .font(.system(size: 16))
                    .lineSpacing(3)
                    .foregroundStyle(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
            }
            if !services.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(services, id: \.self) { service in
                        Text(service)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(JourneyVisual.primaryText)
                            .padding(.horizontal, 12)
                            .frame(height: 32)
                            .background(JourneyVisual.softSurface, in: Capsule())
                    }
                }
                .padding(.top, 14)
            }
            hours
            location
            language
            origin
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.pageBackground, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Label(place.category.localizedName, systemImage: place.mapSymbol)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(place.mapSwatch.ink)
                if place.isForUkrainians {
                    Text("map.filter.ukrainian.title".localized)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(JourneyVisual.secondaryText)
                }
            }
            Text(place.name)
                .font(.system(size: 28, weight: .black))
                .tracking(-0.5)
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            MapStateLine(state: state, size: 15)
            let way = [distance.map { "map.distance_from_you".localized(with: $0) }, travel].compactMap { $0 }.joined(separator: " · ")
            if !way.isEmpty {
                Text(way).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
            }
        }
    }

    private var buttons: some View {
        VStack(spacing: 8) {
            MapPanelButton(title: "place.detail.route".localized, icon: "arrow.triangle.turn.up.right.diamond", look: .lime, height: 54) {
                if let directions { openURL(directions) }
            }
            HStack(spacing: 8) {
                if let phone { MapPanelButton(title: "place.detail.call".localized, icon: "phone") { openURL(phone) } }
                if let website { MapPanelButton(title: "place.detail.site".localized, icon: "globe") { openURL(website) } }
                if phone == nil || website == nil, let mail { MapPanelButton(title: "place.detail.mail".localized, icon: "envelope") { openURL(mail) } }
            }
        }
    }

    private var phone: URL? {
        guard let number = place.phoneNumber, !number.isEmpty else { return nil }
        return URL(string: "tel:\(number.filter { $0.isNumber || $0 == "+" })")
    }

    private var website: URL? {
        guard let site = place.website, !site.isEmpty else { return nil }
        return URL(string: site.contains("://") ? site : "https://\(site)")
    }

    private var mail: URL? {
        guard let address = place.email, !address.isEmpty else { return nil }
        return URL(string: "mailto:\(address)")
    }

    // MARK: Hours

    @ViewBuilder private var hours: some View {
        let rows = PlaceWeek.rows(of: place, today: Place.localCalendar.component(.weekday, from: now))
        section("place.detail.when".localized)
        if rows.isEmpty {
            Text("place.detail.hours_unknown".localized)
                .font(.system(size: 15))
                .foregroundStyle(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    HStack(alignment: .top) {
                        Text(row.days)
                        Spacer(minLength: 12)
                        Text(row.hours).multilineTextAlignment(.trailing)
                    }
                    .font(.system(size: 15, weight: row.isToday ? .bold : .regular))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .padding(.vertical, 11)
                    .accessibilityElement(children: .combine)
                    if row.id != rows.last?.id { line }
                }
            }
        }
        if let note = holidayNote {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: "calendar.badge.exclamationmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(JourneyVisual.primaryText)
                Text(note)
                    .font(.system(size: 14))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .padding(.top, 10)
        }
    }

    /// Days off the place announced itself, otherwise the public holidays of the next two weeks.
    private var holidayNote: AttributedString? {
        let calendar = Place.localCalendar
        let today = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 14, to: today) else { return nil }
        let parser = HolidayCatalog.dayFormatter
        func name(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide).locale(AppLanguage.current.locale)) }
        let own = (place.closedPeriods ?? []).compactMap { period -> String? in
            guard let from = parser.date(from: period.from), let to = parser.date(from: period.to), to >= today, from <= end else { return nil }
            return from == to ? name(from) : "\(name(from)) – \(name(to))"
        }
        var title = AttributedString("place.detail.holidays".localized + " ")
        title.font = .system(size: 14, weight: .bold)
        if !own.isEmpty {
            return title + AttributedString("place.detail.holidays_closed".localized(with: own.joined(separator: ", ")))
        }
        guard let country = ResidenceCountry(rawValue: place.countryCode) else { return nil }
        let soon = HolidayCatalog.holidays(country: country, region: place.subdivisionCode, from: now)
            .filter { $0.kind == .public }
            .compactMap { holiday in parser.date(from: holiday.date).flatMap { $0 <= end ? $0 : nil } }
        guard !soon.isEmpty else { return nil }
        return title + AttributedString("place.detail.holidays_check".localized(with: soon.map(name).joined(separator: ", ")))
    }

    // MARK: Place, language, source

    @ViewBuilder private var location: some View {
        section("place.detail.where".localized)
        Button { if let directions { openURL(directions) } } label: {
            PlaceMiniMap(place: place)
                .frame(height: 150)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("place.detail.route".localized)
        Text(address)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(JourneyVisual.primaryText)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 10)
        line.padding(.top, 18)
    }

    private var language: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("place.detail.language".localized).font(.system(size: 17, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText)
                Text(place.checkedLanguages.isEmpty ? "place.detail.language_unknown".localized : PlaceLanguages.names(place.checkedLanguages))
                    .font(.system(size: 14))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if place.checkedLanguages.isEmpty {
                Button("place.detail.language_tell".localized) { write("place.detail.language_subject".localized(with: place.name)) }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .padding(.horizontal, 16)
                    .frame(height: 42)
                    .overlay(Capsule().stroke(JourneyVisual.secondaryText.opacity(0.35), lineWidth: 1))
                    .contentShape(Capsule())
                    .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 16)
    }

    private var origin: some View {
        VStack(alignment: .leading, spacing: 4) {
            line.padding(.bottom, 14)
            if let link = place.source.flatMap(URL.init(string:)), link.scheme?.hasPrefix("http") == true {
                Button { openURL(link) } label: { originLine }.buttonStyle(.plain)
            } else {
                originLine
            }
            Button { write("place.detail.mistake_subject".localized(with: place.name)) } label: {
                Text("place.detail.mistake".localized)
                    .font(.system(size: 14, weight: .bold))
                    .underline()
                    .foregroundStyle(JourneyVisual.primaryText)
                    .frame(minHeight: 40)
            }
            .buttonStyle(.plain)
        }
    }

    private var originLine: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: place.isFromOpenStreetMap ? "map" : place.verifiedAt == nil ? "info.circle" : "checkmark.shield")
                .foregroundStyle(JourneyCategoryPalette.teal.ink)
                .accessibilityHidden(true)
            Text(originText).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13))
        .foregroundStyle(JourneyVisual.secondaryText)
        .multilineTextAlignment(.leading)
    }

    private var originText: String {
        if place.isFromOpenStreetMap { return "place.detail.osm".localized }
        if place.isCommunitySuggested { return "place.detail.community".localized }
        let host = place.source.flatMap(URL.init(string:))?.host()?.replacingOccurrences(of: "www.", with: "")
        let day = place.verifiedAt?.formatted(.dateTime.day().month(.wide).year().locale(AppLanguage.current.locale))
        switch (host, day) {
        case (let host?, let day?): return "place.detail.checked".localized(with: host, day)
        case (let host?, nil): return "place.detail.source_host".localized(with: host)
        default: return "place.detail.unchecked".localized
        }
    }

    private func write(_ subject: String) {
        let text = subject.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        if let url = URL(string: "mailto:support@sweezy.world?subject=\(text)") { openURL(url) }
    }

    private var address: String {
        let street = [place.address.street, place.address.houseNumber].filter { !$0.isEmpty }.joined(separator: " ")
        let city = [place.address.postalCode, place.address.city].filter { !$0.isEmpty }.joined(separator: " ")
        return [street, city].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func section(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 19, weight: .heavy))
            .foregroundStyle(JourneyVisual.primaryText)
            .padding(.top, 26)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private var line: some View { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
}

/// The week as a person reads it: today first, then days with equal hours as one line.
enum PlaceWeek {
    struct Row: Identifiable, Equatable {
        let id: Int
        let days: String
        let hours: String
        let isToday: Bool
    }

    static func rows(of place: Place, today: Int, language: AppLanguage = .current) -> [Row] {
        guard !place.openingHours.isEmpty else { return [] }
        func text(_ weekday: Int) -> String {
            let hours = place.hours(on: weekday)
            if hours.isEmpty { return "place.detail.closed".localized }
            if hours.contains(where: \.isRoundTheClock) { return "map.state.all_day".localized }
            return hours.map { "\($0.openTime.formatted)–\($0.closeTime.formatted)" }.joined(separator: "\n")
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = language.locale
        let names = calendar.standaloneWeekdaySymbols
        func name(_ weekday: Int) -> String { names[weekday - 1] }
        func capital(_ text: String) -> String { text.prefix(1).uppercased(with: language.locale) + text.dropFirst() }

        var rows = [Row(id: today, days: capital("place.detail.today".localized(with: name(today))), hours: text(today), isToday: true)]
        // The six days after today, in order.
        let rest = (1...6).map { (today - 1 + $0) % 7 + 1 }
        var index = 0
        while index < rest.count {
            var end = index
            while end + 1 < rest.count, text(rest[end + 1]) == text(rest[index]) { end += 1 }
            let days = end == index ? name(rest[index]) : "\(name(rest[index])) – \(name(rest[end]))"
            rows.append(Row(id: rest[index], days: capital(days), hours: text(rest[index]), isToday: false))
            index = end + 1
        }
        return rows
    }
}

/// A still picture of the surroundings with the pin of the place.
private struct PlaceMiniMap: View {
    let place: Place
    @Environment(\.colorScheme) private var colorScheme
    @State private var picture: UIImage?

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                JourneyVisual.softSurface
                if let picture { Image(uiImage: picture).resizable().scaledToFill().transition(.opacity) }
                Image(uiImage: MapPinArt.pin(MapPinStyle(symbol: place.mapSymbol, swatch: place.mapSwatch, kind: place.businessID == nil ? .verified : .business), chosen: true, snow: false))
                    // The tip of the pin stands on the address.
                    .offset(y: -28)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .task(id: colorScheme) {
                let options = MKMapSnapshotter.Options()
                options.region = MKCoordinateRegion(center: place.coordinate.clLocationCoordinate, latitudinalMeters: 420, longitudinalMeters: 900)
                options.size = geometry.size
                options.traitCollection = UITraitCollection(userInterfaceStyle: colorScheme == .dark ? .dark : .light)
                let style = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
                style.pointOfInterestFilter = MKPointOfInterestFilter(including: [.publicTransport])
                options.preferredConfiguration = style
                guard geometry.size.width > 0, let shot = try? await MKMapSnapshotter(options: options).start() else { return }
                withAnimation(.easeOut(duration: 0.2)) { picture = shot.image }
            }
        }
    }
}
