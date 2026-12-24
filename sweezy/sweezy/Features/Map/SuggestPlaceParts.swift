import MapKit
import SwiftUI

/// The place as a ticket: a real map with its pin on top, the name typed right on it, the address on the stub.
struct SuggestedPlaceTicket: View {
    @Binding var name: String
    let category: PlaceSuggestionCategory
    let address: PostalAddress
    let country: ResidenceCountry
    let spot: SuggestedSpot?
    var isLooking = false
    var status: ListingStatus?
    var isFixed = false
    var focus: FocusState<SuggestPlaceField?>.Binding
    var onNameSubmit: () -> Void = {}
    var onStubTap: () -> Void = {}

    var body: some View {
        PostingTicket(
            title: $name,
            prompt: "place.suggest.name_prompt".localized,
            limit: SuggestPlaceDraft.Limit.name,
            category: category.title,
            place: "",
            status: status,
            isFixed: isFixed,
            focus: focus,
            field: .name,
            identifier: "place.suggest",
            onTitleSubmit: onNameSubmit,
            onStubTap: onStubTap
        ) {
            SuggestedPlaceMap(category: category, country: country, spot: spot, isSent: status != nil)
        } stub: {
            SuggestedPlaceStub(address: address, spot: spot, isLooking: isLooking)
        }
    }
}

/// Flies to the address as it is typed. The pin waits in the air and lands once the house is found.
private struct SuggestedPlaceMap: View {
    let category: PlaceSuggestionCategory
    let country: ResidenceCountry
    let spot: SuggestedSpot?
    let isSent: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @State private var camera: MapCameraPosition = .automatic
    @State private var ripple = 0

    private static let height: CGFloat = 236
    /// Where the tip of the pin stands: in the part of the poster above the name.
    private static let tip: CGFloat = 92
    /// The legal line of the map keeps to the top corner, or below the state of the review. The name needs the bottom.
    private var top: CGFloat { isSent ? 72 : 40 }

    private var hasLanded: Bool { spot?.precision == .house }

    var body: some View {
        Map(position: $camera, interactionModes: [])
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControlVisibility(.hidden)
            .safeAreaPadding(EdgeInsets(top: 0, leading: 12, bottom: Self.height - top, trailing: 12))
            .overlay(alignment: .top) { pin.frame(height: Self.tip, alignment: .bottom) }
            .allowsHitTesting(false)
            .onAppear { camera = .camera(view) }
            .onChange(of: spot) { _, spot in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.1)) { camera = .camera(view) }
                if spot?.precision == .house { ripple += 1 }
            }
    }

    private var view: MapCamera {
        if let spot { return look(at: spot.center, across: spot.precision == .house ? 420 : 5_000) }
        let area = MapRegions.mainCity(country: country.rawValue, region: APIClient.subdivisionCode) ?? MapRegions.country(country.rawValue)
        return look(at: area.center, across: area.radius * 1.5)
    }

    /// The map puts the middle of its free area, the strip at the top, over a point. The point asked for belongs under the pin.
    private func look(at point: CLLocationCoordinate2D, across meters: CLLocationDistance) -> MapCamera {
        let north = (Self.tip - top / 2) / Self.height * meters / 111_195
        // The camera sees 30 degrees from top to bottom.
        return MapCamera(
            centerCoordinate: CLLocationCoordinate2D(latitude: point.latitude + north, longitude: point.longitude),
            distance: meters / (2 * tan(.pi / 12))
        )
    }

    private var pin: some View {
        ZStack(alignment: .bottom) {
            Circle()
                .stroke(JourneyVisual.lime, lineWidth: 3)
                .frame(width: 24, height: 24)
                .keyframeAnimator(initialValue: Ripple(), trigger: ripple) { ring, value in
                    ring.scaleEffect(value.scale).opacity(value.opacity)
                } keyframes: { _ in
                    KeyframeTrack(\.scale) {
                        LinearKeyframe(0.2, duration: 0.9)
                        CubicKeyframe(4, duration: 0.8)
                    }
                    KeyframeTrack(\.opacity) {
                        LinearKeyframe(0, duration: 0.88)
                        LinearKeyframe(reduceMotion ? 0 : 0.9, duration: 0.02)
                        LinearKeyframe(0, duration: 0.8)
                    }
                }
                .offset(y: 12)
            Ellipse()
                .fill(.black.opacity(hasLanded ? 0.4 : 0.22))
                .frame(width: hasLanded ? 14 : 24, height: hasLanded ? 5 : 7)
                .blur(radius: hasLanded ? 1 : 2.5)
                .offset(y: 3)
            Image(uiImage: MapPinArt.pin(
                MapPinStyle(symbol: category.icon, swatch: category.swatch),
                chosen: true, snow: festiveDecor && FestiveSeason.isSeasonNow
            ))
            .id(category)
            .transition(.scale(scale: 0.5, anchor: .bottom).combined(with: .opacity))
            .offset(y: MapPinArt.margin - (hasLanded ? 0 : 14))
        }
        .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.55), value: category)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.5).delay(hasLanded ? 0.8 : 0), value: hasLanded)
    }

    private struct Ripple {
        var scale = 0.2
        var opacity = 0.0
    }
}

/// The address in white and lime, and whether the map knows it.
private struct SuggestedPlaceStub: View {
    let address: PostalAddress
    let spot: SuggestedSpot?
    let isLooking: Bool

    private var town: String { "\(address.postcode) \(address.town.trimmed)".trimmed }

    private var lines: (title: String, note: String, isPlace: Bool) {
        let street = address.street.trimmed
        if !street.isEmpty { return (street, town, true) }
        if !town.isEmpty { return (town, "place.suggest.stub.street".localized, false) }
        return ("place.suggest.stub.empty".localized, "place.suggest.stub.empty_note".localized, false)
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(lines.title)
                    .font(Editorial.display(22))
                    .tracking(-0.4)
                    .foregroundColor(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Text(lines.note)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(lines.isPlace ? JourneyVisual.lime : .white.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            state
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .contentTransition(.opacity)
        .animation(.easeOut(duration: 0.2), value: address)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: spot)
    }

    @ViewBuilder private var state: some View {
        ZStack {
            if isLooking {
                ProgressView().tint(JourneyVisual.lime)
            } else if spot?.precision == .house {
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .black))
                    .foregroundColor(.black)
                    .frame(width: 44, height: 44)
                    .background(JourneyVisual.lime, in: Circle())
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("place.suggest.stub.found".localized)
            } else {
                Image(systemName: "mappin")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white.opacity(0.6))
                    .frame(width: 44, height: 44)
                    .overlay(Circle().strokeBorder(.white.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])))
                    .accessibilityHidden(true)
            }
        }
        .frame(width: 44, height: 44)
    }
}

/// One kind of place: its picture and its whole name.
struct SuggestedPlaceTile: View {
    let category: PlaceSuggestionCategory
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: category.icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(isOn ? JourneyVisual.lime : category.swatch.ink)
                    .frame(width: 40, height: 40)
                    .background(isOn ? Color.black : category.swatch.fill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Text(category.title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 88)
            .background(isOn ? JourneyVisual.lime : Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(isOn ? .clear : JourneyVisual.softBorder))
            .festiveSnow(cornerRadius: 20, when: isOn)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .accessibilityLabel(category.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("place.suggest.category.\(category.rawValue)")
    }
}

/// Sent, being checked, on the map.
struct SuggestedPlaceTrack: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUnderWay = false

    private let steps: [(icon: String, title: String)] = [
        ("checkmark", "place.suggest.step.sent"), ("hourglass", "place.suggest.step.review"), ("mappin", "place.suggest.step.live")
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(steps.indices, id: \.self) { index in
                VStack(spacing: 10) {
                    Image(systemName: steps[index].icon)
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundColor(index == 0 ? .black : index == 1 ? JourneyVisual.accentText : JourneyVisual.secondaryText)
                        .frame(width: 46, height: 46)
                        .background(index == 0 ? JourneyVisual.lime : Theme.Colors.card, in: Circle())
                        .overlay(Circle().strokeBorder(index == 1 ? JourneyVisual.accentStrong : index == 2 ? JourneyVisual.softBorder : .clear, lineWidth: 2))
                    Text(steps[index].title.localized)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(index == 2 ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .background(alignment: .top) {
            GeometryReader { geometry in
                let step = geometry.size.width / 3
                Capsule().fill(JourneyVisual.softBorder).frame(width: step * 2, height: 3).offset(x: step / 2, y: 21.5)
                Capsule().fill(JourneyVisual.lime).frame(width: isUnderWay ? step : 0, height: 3).offset(x: step / 2, y: 21.5)
            }
        }
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.9).delay(0.5)) { isUnderWay = true }
        }
    }
}
