import CoreLocation
import SwiftUI

/// Search by name, street or town. The map behind filters along.
struct MapSearchSheet: View {
    @ObservedObject var model: MapScreenModel
    let onChoose: (MapItem) -> Void
    let onAdd: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                    TextField("map.search.prompt".localized, text: $text)
                        .font(.system(size: 16, weight: .medium))
                        .focused($isTyping)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("map.search.field")
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(JourneyVisual.secondaryText) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("map.search.clear".localized)
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
                .background(JourneyVisual.softSurface, in: Capsule())
                Button("common.done".localized) { dismiss() }
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(JourneyVisual.primaryText)
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
            .padding(.bottom, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.results) { item in
                        row(item)
                        Rectangle().fill(JourneyVisual.hairline).frame(height: 1).padding(.leading, 60)
                    }
                    if model.results.isEmpty { nothing }
                    add
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(JourneyVisual.pageBackground)
        .onAppear {
            text = model.query
            isTyping = true
        }
        .task(id: text) {
            // Wait for a pause in typing before the map and the list are filtered again.
            if text != model.query { try? await Task.sleep(for: .milliseconds(160)) }
            guard !Task.isCancelled else { return }
            model.setQuery(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func row(_ item: MapItem) -> some View {
        Button { onChoose(item) } label: {
            HStack(spacing: 13) {
                Image(systemName: item.pin.style.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(item.pin.style.swatch.ink)
                    .frame(width: 46, height: 46)
                    .background(item.pin.style.swatch.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(item.title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(JourneyVisual.primaryText)
                            .lineLimit(2)
                        if let place = item.place, place.isSponsored || place.businessID != nil { MapOriginBadge(place: place) }
                    }
                    Text(MapCardText.where_(item, distance: model.distance(to: item.coordinate).map(MapWords.distance)))
                        .font(.system(size: 13))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .lineLimit(1)
                    if item.place != nil, item.openState != .unknown { MapStateLine(state: item.openState, size: 12) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("map.result.\(item.id)")
    }

    private var nothing: some View {
        HStack(spacing: 13) {
            SweezyCompanion(pose: .guide, size: 74)
            VStack(alignment: .leading, spacing: 3) {
                Text("journey.map.nothing_found".localized).font(.system(size: 17, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                Text("journey.map.change_search_or_category".localized).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 18)
    }

    private var add: some View {
        MapPanelButton(title: "place.suggest.title".localized, icon: "plus", action: onAdd)
            .padding(.top, 18)
            .accessibilityIdentifier("map.suggest_place")
    }
}

/// Country and town for the map, also for a place the person is only planning to go to.
struct MapCitySheet: View {
    @ObservedObject var model: MapScreenModel
    let country: ResidenceCountry
    let onCountry: (ResidenceCountry) -> Void
    let onCity: (MapCity) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    private var cities: [MapCity] {
        let words = MapItem.plain(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !words.isEmpty else { return model.cities }
        return model.cities.filter { MapItem.plain($0.name + " " + $0.official).contains(words) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("map.city.title".localized)
                    .font(.system(size: 26, weight: .black))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                MapCircleButton(icon: "xmark", size: 40, label: "common.close".localized) { dismiss() }
            }
            .padding(.top, 18)

            HStack(spacing: 6) {
                ForEach(ResidenceCountry.allCases) { option in
                    Button { onCountry(option) } label: {
                        Text(option.name)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(option == country ? Color.black : JourneyVisual.primaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .padding(.horizontal, 8)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(option == country ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(option == country ? .isSelected : [])
                    .accessibilityIdentifier("map.country.\(option.rawValue)")
                }
            }
            .padding(.top, 12)

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                TextField("map.city.prompt".localized, text: $text)
                    .font(.system(size: 16, weight: .medium))
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(JourneyVisual.softSurface, in: Capsule())
            .padding(.top, 10)
            .padding(.bottom, 6)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(cities) { city in
                        Button { onCity(city) } label: {
                            HStack {
                                Text(city.name).font(.system(size: 17, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                                if city.name != city.official {
                                    Text(city.official).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText)
                                }
                                Spacer(minLength: 8)
                                Text("\(city.count)").font(.system(size: 15, weight: .bold)).foregroundStyle(JourneyVisual.secondaryText)
                            }
                            .lineLimit(1)
                            .frame(height: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(MapWords.places(city.count))
                        .accessibilityIdentifier("map.city.\(city.official)")
                        Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.horizontal, 20)
        .background(JourneyVisual.pageBackground)
    }
}
