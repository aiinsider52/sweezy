import SwiftUI

/// What the lower part of the map says when no place is open.
enum MapPanel: Equatable {
    /// First visit: why the map wants the position, before iOS asks.
    case welcome
    case rail
    /// The position is unknown: towns of the canton or the Land from the profile.
    case region
    case abroad(personCountry: String?)
    case locationOff
}

extension View {
    /// The floating surface of the map. The shadow belongs to the background alone:
    /// on the whole view it would also fall under every button inside.
    func mapSurface(_ shape: some Shape, shadow: Double, radius: CGFloat, y: CGFloat) -> some View {
        background { shape.fill(JourneyVisual.chrome).shadow(color: .black.opacity(shadow), radius: radius, y: y) }
            .overlay { shape.stroke(JourneyVisual.softBorder, lineWidth: 1).allowsHitTesting(false) }
    }
}

/// White card the panels share.
struct MapPanelCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .mapSurface(RoundedRectangle(cornerRadius: 26, style: .continuous), shadow: 0.14, radius: 16, y: 6)
    }
}

struct MapPanelButton: View {
    enum Look { case lime, black, outline }

    let title: String
    var icon: String?
    var look: Look = .outline
    var height: CGFloat = 50
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView().controlSize(.small).tint(ink)
                } else if let icon {
                    Image(systemName: icon)
                        .foregroundStyle(look == .black ? JourneyVisual.lime : ink)
                }
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(ink)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(fill, in: Capsule())
            .overlay(Capsule().stroke(look == .outline ? JourneyVisual.secondaryText.opacity(0.35) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
    }

    private var ink: Color {
        switch look {
        case .lime: return .black
        case .black: return .white
        case .outline: return JourneyVisual.primaryText
        }
    }

    private var fill: Color {
        switch look {
        case .lime: return JourneyVisual.lime
        // On the dark theme a black button would melt into the card.
        case .black: return Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.2, alpha: 1) : MapPinArt.ink })
        case .outline: return .clear
        }
    }
}

struct MapWelcomePanel: View {
    let onShowNearby: () -> Void
    let onChooseCity: () -> Void

    var body: some View {
        MapPanelCard {
            Text("map.start.title".localized)
                .font(.system(size: 30, weight: .black))
                .tracking(-0.6)
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.trailing, 116)
                .frame(minHeight: 72, alignment: .bottomLeading)
                .accessibilityAddTraits(.isHeader)
            Text("map.start.text".localized)
                .font(.system(size: 16))
                .foregroundStyle(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
                .padding(.bottom, 18)
            MapPanelButton(title: "map.start.show".localized, icon: "location.fill", look: .lime, height: 54, action: onShowNearby)
                .accessibilityIdentifier("map.start.show")
            MapPanelButton(title: "map.start.city".localized, height: 50, action: onChooseCity)
                .padding(.top, 10)
                .accessibilityIdentifier("map.start.city")
            Text("map.start.once".localized)
                .font(.system(size: 13))
                .foregroundStyle(JourneyVisual.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
        }
        .overlay(alignment: .topTrailing) {
            SweezyCompanionPicture(pose: .guide)
                .frame(width: 128, height: 150)
                .offset(x: -10, y: -64)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.start")
    }
}

struct MapRegionPanel: View {
    let title: String
    let text: String
    let cities: [MapCity]
    let onCity: (MapCity) -> Void
    let onMore: () -> Void

    var body: some View {
        MapPanelCard {
            Text(title)
                .font(.system(size: 21, weight: .heavy))
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
                ForEach(cities.prefix(3)) { city in
                    cell(city.name, count: city.count) { onCity(city) }
                }
                cell("map.region.more".localized, count: nil, action: onMore)
            }
            .padding(.top, 14)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.region")
    }

    private func cell(_ name: String, count: Int?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name)
                    .foregroundStyle(JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if let count {
                    Text("\(count)").foregroundStyle(JourneyVisual.secondaryText)
                } else {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(JourneyVisual.secondaryText)
                }
            }
            .font(.system(size: 16, weight: .bold))
            .padding(.horizontal, 15)
            .frame(height: 50)
            .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
    }
}

struct MapAbroadPanel: View {
    /// The country the person stands in, when it is one of ours.
    let personCountry: ResidenceCountry?
    let mapCountry: ResidenceCountry
    let nearest: String?
    let onShowThere: () -> Void
    let onStay: () -> Void

    var body: some View {
        MapPanelCard {
            Text(personCountry.map { "map.abroad.title.\($0.rawValue.lowercased())".localized } ?? "map.abroad.title_other.\(mapCountry.rawValue.lowercased())".localized)
                .font(.system(size: 21, weight: .heavy))
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(details)
                .font(.system(size: 15))
                .foregroundStyle(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            VStack(spacing: 8) {
                if let personCountry {
                    MapPanelButton(title: "map.abroad.show.\(personCountry.rawValue.lowercased())".localized, look: .lime, action: onShowThere)
                    MapPanelButton(title: "map.abroad.stay".localized, action: onStay)
                } else {
                    MapPanelButton(title: "map.abroad.stay_all".localized(with: mapCountry.name), look: .lime, action: onStay)
                }
            }
            .padding(.top, 14)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.abroad")
    }

    private var details: String {
        let profile = "map.abroad.profile".localized(with: mapCountry.name)
        guard let nearest else { return profile }
        return profile + " " + "map.abroad.nearest".localized(with: nearest)
    }
}

struct MapLocationOffPanel: View {
    let onSettings: () -> Void
    let onLater: () -> Void

    var body: some View {
        MapPanelCard {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: "location.slash.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(JourneyVisual.lime)
                    .frame(width: 46, height: 46)
                    .background(Color(MapPinArt.ink), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("map.location_off.title".localized)
                        .font(.system(size: 19, weight: .heavy))
                        .foregroundStyle(JourneyVisual.primaryText)
                    Text("map.location_off.text".localized)
                        .font(.system(size: 14))
                        .foregroundStyle(JourneyVisual.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            MapPanelButton(title: "map.open_settings".localized, look: .lime, action: onSettings)
                .padding(.top, 14)
            MapPanelButton(title: "map.location_off.later".localized, action: onLater)
                .padding(.top, 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.location_off")
    }
}

/// Without a network Apple's map may stay an empty grid, while the places themselves are on the phone.
struct MapOfflineNote: View {
    let onList: () -> Void
    @ObservedObject private var network = GlobalNetworkMonitor.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if !network.isOnline {
                Button(action: onList) {
                    HStack(spacing: 11) {
                        Image(systemName: "wifi.slash")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(JourneyVisual.primaryText)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("map.offline.text".localized)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(JourneyVisual.primaryText)
                            Text("map.offline.list".localized)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(JourneyVisual.accentText)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(JourneyVisual.secondaryText)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .mapSurface(RoundedRectangle(cornerRadius: 22, style: .continuous), shadow: 0.13, radius: 10, y: 4)
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityIdentifier("map.offline")
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: network.isOnline)
    }
}
