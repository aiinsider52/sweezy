import SwiftUI

/// What a card on the map can do. The screen owns the behaviour, the cards only draw.
struct MapCardActions {
    var open: () -> Void = {}
    var route: () -> Void = {}
    var call: (() -> Void)?
    var save: () -> Void = {}
    var close: () -> Void = {}
    var why: () -> Void = {}
}

extension Color {
    /// "Open" in green that stays readable on white and on the dark card.
    static let mapOpen = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.45, green: 0.86, blue: 0.45, alpha: 1)
        : UIColor(red: 0.09, green: 0.46, blue: 0.18, alpha: 1) })
    static let mapClosed = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 1, green: 0.66, blue: 0.45, alpha: 1)
        : UIColor(red: 0.70, green: 0.27, blue: 0.10, alpha: 1) })
}

extension PlaceOpenState {
    var color: Color {
        if isOpen { return .mapOpen }
        return isClosed ? .mapClosed : JourneyVisual.secondaryText
    }
}

/// "● Open until 18:30".
struct MapStateLine: View {
    let state: PlaceOpenState
    var size: CGFloat = 13

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(state.color).frame(width: size * 0.55, height: size * 0.55)
            Text(state.text)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(state.color)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Who stands behind a place: checked by us, run by its owner, suggested by a user, or a paid spot.
struct MapOriginBadge: View {
    let place: Place

    var body: some View {
        if place.isSponsored {
            badge("map.origin.ad".localized, icon: nil, ink: JourneyVisual.lime, fill: Color(MapPinArt.ink))
                .accessibilityLabel("business.sponsored.accessibility".localized)
        } else if place.businessID != nil {
            badge("map.origin.business".localized, icon: "storefront", ink: JourneyVisual.primaryText, fill: JourneyVisual.softSurface)
        } else if place.isCommunitySuggested {
            badge("place.suggest.badge".localized, icon: "person.2", ink: JourneyCategoryPalette.lilac.ink, fill: JourneyCategoryPalette.lilac.fill)
        } else if place.isFromOpenStreetMap {
            badge("map.origin.osm".localized, icon: "map", ink: JourneyVisual.primaryText, fill: JourneyVisual.softSurface)
        } else if place.verifiedAt != nil {
            badge("map.origin.checked".localized, icon: "checkmark.shield", ink: JourneyCategoryPalette.teal.ink, fill: JourneyCategoryPalette.teal.fill)
        }
    }

    private func badge(_ text: String, icon: String?, ink: Color, fill: Color) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).accessibilityHidden(true) }
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11, weight: .bold))
        .foregroundStyle(ink)
        .padding(.horizontal, 9)
        .frame(height: 23)
        .background(fill, in: Capsule())
        .fixedSize()
    }
}

struct MapCircleButton: View {
    let icon: String
    var size: CGFloat = 44
    var isActive = false
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.36, weight: .bold))
                .foregroundStyle(isActive ? JourneyVisual.accentStrong : JourneyVisual.primaryText)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(JourneyVisual.chrome, in: Circle())
                .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
        .accessibilityLabel(label)
    }
}

/// The picture of anything the map shows.
struct MapItemPicture: View {
    let item: MapItem
    var symbolSize: CGFloat = 30

    var body: some View {
        switch item.content {
        case .place(let place):
            PlacePhotoView(place: place, symbolSize: symbolSize)
        case .highlight(let place):
            filled { BundledPicture(name: place.imageName, size: .tile) }
        case .market(let event):
            filled { JourneyRemoteImage(url: event.imageURL, fallbackAsset: EventCoverImage.fallbackName(for: event), size: .tile) }
        }
    }

    private func filled<Picture: View>(@ViewBuilder _ picture: () -> Picture) -> some View {
        Color.clear.overlay { picture() }.cropped()
    }
}

/// Second line of a card: "Birmensdorferstr. 50 · 590 m", or the town when the distance is unknown.
enum MapCardText {
    static func where_(_ item: MapItem, distance: String?) -> String {
        switch item.content {
        case .place(let place):
            let street = [place.address.street, place.address.houseNumber].filter { !$0.isEmpty }.joined(separator: " ")
            let city = MapRegions.cityName(place.address.city)
            let first = street.isEmpty ? city : street
            return [first, distance ?? (street.isEmpty ? nil : city)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        case .highlight(let place):
            return [place.region, distance].compactMap { $0 }.joined(separator: " · ")
        case .market(let event):
            return FestiveMarketText.placeLine(event)
        }
    }
}

/// A card of the row at the bottom: the closest places, one swipe apart.
struct MapRailCard: View {
    let item: MapItem
    let distance: String?
    let isSaved: Bool
    let actions: MapCardActions

    static let height: CGFloat = 168

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                MapItemPicture(item: item)
                    .frame(width: 84, height: 84)
                    .cropped(to: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if let place = item.place, place.isSponsored || place.businessID != nil {
                        MapOriginBadge(place: place)
                    }
                    if case .market(let event) = item.content, let until = FestiveMarketText.until(event) {
                        Text(until)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                            .background(JourneyVisual.lime, in: Capsule())
                    }
                    Text(item.title)
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                    Text(MapCardText.where_(item, distance: distance))
                        .font(.system(size: 13))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .lineLimit(1)
                    status
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .frame(height: 84)

            HStack(spacing: 8) {
                MapPanelButton(title: "map.directions".localized, icon: "arrow.triangle.turn.up.right.diamond", look: .black, height: 44, action: actions.route)
                MapCircleButton(icon: isSaved ? "heart.fill" : "heart", isActive: isSaved, label: "journey.map.save_place".localized, action: actions.save)
            }
        }
        .padding(13)
        .frame(height: Self.height)
        .mapSurface(RoundedRectangle(cornerRadius: 25, style: .continuous), shadow: 0.12, radius: 12, y: 5)
        .contentShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
        .onTapGesture(perform: actions.open)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "journey.map.open_place".localized, actions.open)
        .accessibilityIdentifier(identifier)
    }

    private var identifier: String {
        switch item.content {
        case .place: return "map.card.\(item.id)"
        case .highlight(let place): return "journey.map.discovery.card.\(place.id)"
        case .market(let event): return "journey.map.market.card.\(event.id)"
        }
    }

    @ViewBuilder private var status: some View {
        switch item.content {
        case .place:
            MapStateLine(state: item.openState)
        case .highlight(let place):
            Text(place.duration)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(JourneyVisual.accentText)
                .lineLimit(1)
        case .market(let event):
            if let today = FestiveMarketText.todayHours(event) {
                Text(today)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.mapOpen)
                    .lineLimit(1)
            }
        }
    }
}

/// The card of the pin the person tapped: big picture, one main button.
struct MapOpenCard: View {
    let item: MapItem
    let distance: String?
    /// "12 min on foot", once the route is known.
    let travel: String?
    let isRouting: Bool
    let isSaved: Bool
    let actions: MapCardActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MapItemPicture(item: item, symbolSize: 46)
                .frame(maxWidth: .infinity)
                .frame(height: 148)
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 8) {
                        MapCircleButton(icon: isSaved ? "heart.fill" : "heart", size: 42, isActive: isSaved, label: "journey.map.save_place".localized, action: actions.save)
                        MapCircleButton(icon: "xmark", size: 42, label: "common.close".localized, action: actions.close)
                            .accessibilityIdentifier("map.card.close")
                    }
                    .padding(11)
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: actions.open)

            VStack(alignment: .leading, spacing: 6) {
                if let place = item.place {
                    HStack(spacing: 10) {
                        MapOriginBadge(place: place)
                        if place.isSponsored {
                            Button(action: actions.why) {
                                Text("map.ad.why".localized)
                                    .font(.system(size: 13, weight: .semibold))
                                    .underline()
                                    .foregroundStyle(JourneyVisual.primaryText)
                                    .frame(minHeight: 30)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text(item.title)
                    .font(.system(size: 21, weight: .heavy))
                    .tracking(-0.2)
                    .foregroundStyle(JourneyVisual.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                details
                HStack(spacing: 8) {
                    MapPanelButton(title: "map.directions".localized, icon: "arrow.triangle.turn.up.right.diamond", look: .lime, height: 50, isBusy: isRouting, action: actions.route)
                    if let call = actions.call {
                        MapCircleButton(icon: "phone", size: 50, label: "map.call".localized, action: call)
                    }
                    MapCircleButton(icon: "chevron.right", size: 50, label: "journey.map.open_place".localized, action: actions.open)
                        .accessibilityIdentifier("map.card.open")
                }
                .padding(.top, 8)
            }
            .padding(15)
            .contentShape(Rectangle())
            .onTapGesture(perform: actions.open)
        }
        .cropped(to: RoundedRectangle(cornerRadius: 27, style: .continuous))
        .mapSurface(RoundedRectangle(cornerRadius: 27, style: .continuous), shadow: 0.16, radius: 18, y: 7)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.card")
    }

    @ViewBuilder private var details: some View {
        let far = [distance.map { "map.distance_from_you".localized(with: $0) }, travel].compactMap { $0 }.joined(separator: " · ")
        switch item.content {
        case .place(let place):
            MapStateLine(state: item.openState, size: 14)
            if !far.isEmpty { quiet(far) } else { quiet(MapCardText.where_(item, distance: nil)) }
            if !place.checkedLanguages.isEmpty {
                quiet("map.speaks".localized(with: PlaceLanguages.names(place.checkedLanguages)))
            }
        case .highlight(let place):
            quiet([place.region, place.duration].joined(separator: " · "))
            quiet(place.summary)
        case .market(let event):
            quiet(FestiveMarketText.placeLine(event))
            if let today = FestiveMarketText.todayHours(event) {
                Text(today).font(.system(size: 14, weight: .bold)).foregroundStyle(Color.mapOpen)
            }
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(JourneyVisual.secondaryText)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// "українською, німецькою" is a grammar trap in three languages, so names stay in their base form.
enum PlaceLanguages {
    static func names(_ codes: [String]) -> String {
        let locale = AppLanguage.current.locale
        return codes.compactMap { locale.localizedString(forLanguageCode: $0) }.joined(separator: ", ")
    }
}

/// Holiday closing days of public offices as one more card in the row.
struct MapOfficeHolidayCard: View {
    let country: ResidenceCountry
    let canton: Canton?

    var body: some View {
        let lines = FestiveOfficeHours.lines(country: country, canton: canton)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: "snowflake").font(.system(size: 14, weight: .bold)).foregroundStyle(JourneyVisual.accentText)
                Text("map.offices.holidays".localized)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.bottom, 3)
            ForEach(lines.prefix(4)) { line in
                HStack {
                    Text(line.dates).foregroundStyle(JourneyVisual.primaryText)
                    Spacer(minLength: 8)
                    Text(line.value).foregroundStyle(line.closed ? Color.mapClosed : JourneyVisual.secondaryText)
                }
                .font(.system(size: 14, weight: .semibold))
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            Text("festive.map.offices_footnote".localized)
                .font(.system(size: 11))
                .foregroundStyle(JourneyVisual.secondaryText)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
        }
        .padding(15)
        .frame(height: MapRailCard.height)
        .mapSurface(RoundedRectangle(cornerRadius: 25, style: .continuous), shadow: 0.12, radius: 12, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("festive.map.offices")
    }
}
