import SwiftUI

/// What is drawn on the map besides the filter, and what the pins mean.
struct MapLayersPanel: View {
    struct Row: Identifiable {
        let id: String
        let icon: String
        let swatch: JourneyCategorySwatch
        let title: String
        let text: String
        let isOn: Binding<Bool>
        /// Shows only these places on the map.
        var focus: (() -> Void)?
    }

    let rows: [Row]
    let onClose: () -> Void
    let onAdd: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("map.layers".localized)
                        .font(.system(size: 26, weight: .black))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    MapCircleButton(icon: "xmark", size: 40, label: "common.close".localized, action: onClose)
                }
                .padding(.bottom, 8)

                ForEach(rows) { row in
                    layer(row)
                    divider
                }

                Button(action: onAdd) {
                    HStack(spacing: 13) {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 44, height: 44)
                            .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("place.suggest.card.title".localized).font(.system(size: 16, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                            Text("place.suggest.card.subtitle".localized).font(.system(size: 13)).foregroundStyle(JourneyVisual.secondaryText)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("map.suggest_place")

                legend
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .background(JourneyVisual.pageBackground)
        .accessibilityIdentifier("map.layers.panel")
    }

    private func layer(_ row: Row) -> some View {
        HStack(spacing: 13) {
            Button {
                if let focus = row.focus { focus() } else { row.isOn.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 13) {
                    Image(systemName: row.icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(row.swatch.ink)
                        .frame(width: 44, height: 44)
                        .background(row.swatch.fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(row.title).font(.system(size: 16, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                            if row.focus != nil {
                                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(JourneyVisual.secondaryText)
                            }
                        }
                        Text(row.text).font(.system(size: 13)).foregroundStyle(JourneyVisual.secondaryText)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(row.id)
            Toggle("", isOn: row.isOn)
                .labelsHidden()
                .tint(JourneyVisual.accentStrong)
                .accessibilityLabel(row.title)
                .accessibilityIdentifier(row.id + ".toggle")
        }
        .padding(.vertical, 11)
    }

    private var divider: some View {
        Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
    }

    // MARK: Legend

    private var legend: some View {
        VStack(alignment: .leading, spacing: 0) {
            divider
            Text("map.legend.title".localized)
                .font(.system(size: 20, weight: .heavy))
                .foregroundStyle(JourneyVisual.primaryText)
                .padding(.top, 20)
                .padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            sample(MapPinStyle(symbol: "building.columns", swatch: JourneyCategoryPalette.sky), "map.legend.place.title", "map.legend.place")
            sample(MapPinStyle(symbol: "storefront", swatch: JourneyCategoryPalette.graphite, kind: .business), "map.origin.business", "map.legend.business")
            HStack(spacing: 13) {
                Text("map.origin.ad".localized)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(JourneyVisual.lime)
                    .padding(.horizontal, 7)
                    .frame(height: 23)
                    .background(Color(MapPinArt.ink), in: Capsule())
                    .fixedSize()
                    .frame(width: 60)
                words("map.origin.ad", "map.legend.ad")
            }
            .padding(.vertical, 9)
            sample(MapPinStyle(symbol: "basket", swatch: JourneyCategoryPalette.sand, isUkrainian: true), "map.legend.ukrainian.title", "map.legend.ukrainian")
            sample(MapPinStyle(symbol: "fork.knife", swatch: JourneyCategoryPalette.sand, isClosed: true), "map.legend.closed.title", "map.legend.closed")
            HStack(spacing: 13) {
                Image(uiImage: MapPinArt.ring(count: 5, slices: [JourneyCategoryPalette.sky, JourneyCategoryPalette.teal, JourneyCategoryPalette.sand], dark: false))
                    .resizable().scaledToFit().frame(width: 60, height: 54)
                words("map.legend.group.title", "map.legend.group")
            }
            .padding(.vertical, 5)
            Text("map.legend.osm".localized)
                .font(.system(size: 12))
                .foregroundStyle(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
        }
    }

    private func sample(_ style: MapPinStyle, _ title: String, _ text: String) -> some View {
        HStack(spacing: 13) {
            Image(uiImage: MapPinArt.pin(style, chosen: false, snow: false))
                .frame(width: 60, height: 56)
            words(title, text)
        }
        .padding(.vertical, 4)
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.localized).font(.system(size: 15, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
            Text(text.localized).font(.system(size: 13)).foregroundStyle(JourneyVisual.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
