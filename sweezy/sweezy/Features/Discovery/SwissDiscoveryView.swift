import MapKit
import SwiftUI
import UIKit

private enum SwissDiscoveryPresentation: String, CaseIterable, Identifiable {
    case list
    case map

    var id: String { rawValue }
    var title: String { "swiss.discovery.view.\(rawValue)".localized }
    var icon: String { self == .list ? "square.grid.2x2.fill" : "map.fill" }
}

struct SwissDiscoveryView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appContainer: AppContainer

    @State private var query = ""
    @State private var selectedFilter: SwissDiscoveryFilter = .all
    @State private var selectedSetting: SwissDiscoverySetting = .all
    @State private var selectedPlace: SwissDiscoveryPlace?
    @State private var savedPlaceIDs = Set<String>()
    @State private var showsSavedOnly = false
    @State private var showsHiddenOnly = false
    @State private var presentation: SwissDiscoveryPresentation = .list
    @State private var ratingSummaries: [String: APIClient.DiscoveryRatingSummary] = [:]
    @State private var showPlanner = false
    @State private var showPaywall = false
    /// Read only by the cover and the top bar, never here: see `ScrollTracker`.
    @State private var scroll = ScrollTracker(coverHeight: SwissDiscoveryHeroCarousel.height)
    @StateObject private var subscription = SubscriptionManager.shared

    private var filteredPlaces: [SwissDiscoveryPlace] {
        SwissDiscoveryCatalog.places.filter { place in
            place.matches(query: query, filter: selectedFilter)
                && place.matches(setting: selectedSetting)
                && (!showsSavedOnly || savedPlaceIDs.contains(place.id))
                && (!showsHiddenOnly || Self.hiddenPlaceIDs.contains(place.id))
        }
    }

    var body: some View {
        let shownPlaces = filteredPlaces
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                JourneyPageBackground()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        SwissDiscoveryHeroCarousel(
                            places: Self.heroPlaces,
                            width: proxy.size.width,
                            topInset: proxy.safeAreaInsets.top,
                            scroll: scroll,
                            savedPlaceIDs: savedPlaceIDs,
                            open: { selectedPlace = $0 },
                            toggleSaved: { toggleSaved($0) }
                        )

                        LazyVStack(alignment: .leading, spacing: 20) {
                            searchAndFilters
                            moodTiles
                            plusTravelCard

                            if presentation == .map, !shownPlaces.isEmpty {
                                SwissDiscoveryMapView(places: shownPlaces, ratings: ratingSummaries) { selectedPlace = $0 }
                            } else if shownPlaces.isEmpty {
                                emptyState
                            } else {
                                sectionHeader(
                                    title: showsSavedOnly ? "swiss.discovery.saved_title".localized : "swiss.discovery.all_places".localized,
                                    count: shownPlaces.count
                                )
                                magazineGrid
                            }

                            sourceFooter
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 24)
                        .padding(.bottom, 128)
                        .background(
                            JourneyVisual.pageBackground,
                            in: UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
                        )
                        .padding(.top, -30)
                    }
                    .frame(width: proxy.size.width)
                }
                .ignoresSafeArea(edges: .top)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    scroll.update(offset: offset, collapsesAt: SwissDiscoveryHeroCarousel.height - proxy.safeAreaInsets.top - 70)
                }

                CollapsingBar(tracker: scroll) { topBar(collapsed: $0) }
            }
        }
        .navigationBarHidden(true)
        .interactiveSwipeBackEnabled()
        .navigationDestination(item: $selectedPlace) { place in
            SwissDiscoveryDetailView(
                place: place,
                isSaved: savedPlaceIDs.contains(place.id),
                toggleSaved: { toggleSaved(place) }
            )
        }
        .sheet(isPresented: $showPlanner, onDismiss: {
            // The planner can open a place and save it; pick that up when the sheet closes.
            savedPlaceIDs = SwissDiscoveryProgressStore.savedPlaceIDs()
        }) { SwissTripPlannerView() }
        .fullScreenCover(isPresented: $showPaywall) { SubscriptionView(source: .discovery) }
        .onAppear {
            savedPlaceIDs = SwissDiscoveryProgressStore.savedPlaceIDs()
            appContainer.telemetry.retention(
                .contentOpened,
                source: "swiss_discovery",
                meta: ["places": String(SwissDiscoveryCatalog.places.count)]
            )
        }
        .task {
            guard let summaries = try? await APIClient.fetchDiscoveryRatings() else { return }
            ratingSummaries = Dictionary(uniqueKeysWithValues: summaries.map { ($0.placeID, $0) })
        }
        // Keeps the identifiers of the buttons inside; without it every one of them gets this name.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("swiss.discovery.screen")
    }

    /// Places for the cover carousel: one per mood, the postcard views of the country.
    static let heroPlaces: [SwissDiscoveryPlace] = ["matterhorn", "lucerne", "lavaux", "oeschinensee", "jungfraujoch", "lugano"]
        .compactMap { id in SwissDiscoveryCatalog.places.first { $0.id == id } }

    /// Back and saved over the cover photo; a paper bar with the title once the cover has scrolled away.
    private func topBar(collapsed: Bool) -> some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(collapsed ? JourneyVisual.primaryText : .white)
                    .frame(width: 44, height: 44)
                    .background(collapsed ? AnyShapeStyle(Theme.Colors.card) : AnyShapeStyle(.ultraThinMaterial), in: Circle())
                    .overlay(Circle().stroke(collapsed ? JourneyVisual.softBorder : Color.white.opacity(0.28), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("swiss.discovery.back")
            .accessibilityLabel("common.back".localized)

            Text("journey.tool.discover_switzerland.title".localized)
                .font(.system(size: 16, weight: .heavy))
                .foregroundStyle(JourneyVisual.primaryText)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(collapsed ? 1 : 0)
                .accessibilityHidden(!collapsed)

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    showsSavedOnly.toggle()
                    if showsSavedOnly { presentation = .list }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: showsSavedOnly ? "bookmark.fill" : "bookmark")
                    Text(String(savedPlaceIDs.count))
                        .contentTransition(.numericText(value: Double(savedPlaceIDs.count)))
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(showsSavedOnly ? .black : (collapsed ? JourneyVisual.primaryText : .white))
                .padding(.horizontal, 15)
                .frame(height: 44)
                .background(
                    showsSavedOnly ? AnyShapeStyle(JourneyVisual.lime)
                        : (collapsed ? AnyShapeStyle(Theme.Colors.card) : AnyShapeStyle(.ultraThinMaterial)),
                    in: Capsule()
                )
                .overlay(Capsule().stroke(showsSavedOnly ? Color.clear : (collapsed ? JourneyVisual.softBorder : Color.white.opacity(0.28)), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("swiss.discovery.saved".localized)
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .background {
            JourneyVisual.pageBackground
                .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.softBorder).frame(height: 1) }
                .ignoresSafeArea(edges: .top)
                .opacity(collapsed ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.2), value: collapsed)
    }

    /// "Where to?": mountains, lakes or cities as three photo tiles; tap again to show everything.
    private var moodTiles: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("swiss.discovery.moods.title".localized)
                .font(.system(size: 20, weight: .heavy))
                .tracking(-0.3)
                .foregroundStyle(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 10) {
                ForEach(SwissDiscoverySetting.allCases.filter { $0 != .all }) { setting in
                    SwissDiscoveryMoodTile(
                        setting: setting,
                        place: representativePlace(for: setting),
                        count: SwissDiscoveryCatalog.places.filter { $0.matches(setting: setting) }.count,
                        selected: selectedSetting == setting
                    ) {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            selectedSetting = selectedSetting == setting ? .all : setting
                        }
                    }
                }
            }
        }
    }

    /// A magazine page: one wide photo, then two pairs of tall ones, numbered like an issue.
    private var magazineGrid: some View {
        let places = filteredPlaces
        let blocks = stride(from: 0, to: places.count, by: 5).map { Array(places[$0..<min($0 + 5, places.count)]) }
        return LazyVStack(spacing: 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { blockIndex, block in
                let base = blockIndex * 5
                if let wide = block.first {
                    SwissDiscoveryWideCard(
                        place: wide,
                        number: base + 1,
                        rating: ratingSummaries[wide.id],
                        isSaved: savedPlaceIDs.contains(wide.id),
                        action: { selectedPlace = wide },
                        toggleSaved: { toggleSaved(wide) }
                    )
                }
                let rest = Array(block.dropFirst())
                ForEach(Array(stride(from: 0, to: rest.count, by: 2)), id: \.self) { pairStart in
                    HStack(spacing: 12) {
                        ForEach(pairStart..<min(pairStart + 2, rest.count), id: \.self) { index in
                            let place = rest[index]
                            SwissDiscoveryEditorialCard(
                                place: place,
                                number: base + 2 + index,
                                rating: ratingSummaries[place.id],
                                isSaved: savedPlaceIDs.contains(place.id),
                                action: { selectedPlace = place },
                                toggleSaved: { toggleSaved(place) }
                            )
                        }
                        if pairStart + 1 >= rest.count {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
    }

    /// Search and the list/map switch share one row; "where" is a menu at the head of the topic row.
    private var searchAndFilters: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                JourneySearchField(text: $query, prompt: "swiss.discovery.search".localized)

                HStack(spacing: 2) {
                    ForEach(SwissDiscoveryPresentation.allCases) { option in
                        let selected = presentation == option
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                                presentation = option
                            }
                        } label: {
                            Image(systemName: option.icon)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(selected ? .black : JourneyVisual.secondaryText)
                                .frame(width: 42, height: 40)
                                .background(selected ? JourneyVisual.lime : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(4)
                .background(Theme.Colors.card, in: Capsule())
                .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    // Scenery (city, mountains, lake) is picked with the photo tiles below.
                    ForEach(SwissDiscoveryFilter.allCases) { filter in
                        compactChip(
                            title: filter.title,
                            icon: filter.icon,
                            selected: selectedFilter == filter
                        ) {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                selectedFilter = filter
                            }
                        }
                    }
                }
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
        }
    }

    /// Where to go (anywhere / cities / mountains / lakes) as one menu chip instead of a second chip row.
    private func compactChip(title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(selected ? .black : JourneyVisual.primaryText)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(selected ? JourneyVisual.lime : Theme.Colors.card, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The Plus extras: the AI planner as a proper card, hidden places as a quiet toggle row under it.
    private var plusTravelCard: some View {
        VStack(spacing: 10) {
            if Sales.isOpen || subscription.isPremium { plannerCard }
            hiddenPlacesRow
        }
    }

    private var plannerCard: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return Button {
            if subscription.isPremium { showPlanner = true } else { showPaywall = true }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(JourneyVisual.kicker)
                    EditorialKicker(text: "AI-план поїздки".localized)
                    Spacer(minLength: 8)
                    if !subscription.isPremium { plusBadge }
                }

                Text("swiss.discovery.planner.title".localized)
                    .font(.system(size: 21, weight: .heavy))
                    .tracking(-0.3)
                    .foregroundStyle(JourneyVisual.primaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                Text("swiss.discovery.planner.subtitle".localized)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)

                HStack(spacing: 12) {
                    plannerPhotoStack
                    Text("swiss.discovery.places_count".localized(with: SwissDiscoveryCatalog.places.count))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 48, height: 48)
                        .background(JourneyVisual.lime, in: Circle())
                }
                .padding(.top, 14)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(JourneyVisual.softSurface, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\("AI-план поїздки".localized). \("swiss.discovery.planner.subtitle".localized)")
        .accessibilityIdentifier("swiss.discovery.planner")
    }

    /// Three overlapping place photos: a hint of where the plan can take you.
    private var plannerPhotoStack: some View {
        HStack(spacing: -12) {
            ForEach(["lucerne", "aletsch", "lavaux"], id: \.self) { id in
                Image("swiss-discovery-\(id)")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 36, height: 36)
                    .cropped(to: Circle())
                    .overlay(Circle().stroke(JourneyVisual.pageBackground, lineWidth: 2.5))
            }
        }
        .accessibilityHidden(true)
    }

    private var plusBadge: some View {
        Text("PLUS")
            .font(.system(size: 9, weight: .black))
            .tracking(0.6)
            .foregroundStyle(.black)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(JourneyVisual.lime, in: Capsule())
    }

    private var hiddenPlacesRow: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button {
            guard subscription.hasFreeExtras else { showPaywall = true; return }
            withAnimation(.easeInOut(duration: 0.2)) {
                showsHiddenOnly.toggle()
                showsSavedOnly = false
                presentation = .list
            }
        } label: {
            HStack(spacing: 12) {
                JourneyCategoryIcon(
                    symbol: showsHiddenOnly ? "square.grid.2x2.fill" : "eye.slash.fill",
                    swatch: JourneyCategoryPalette.lilac,
                    size: 38
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(showsHiddenOnly ? "Усі місця".localized : "Приховані місця".localized)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .lineLimit(1)
                    Text(showsHiddenOnly ? "swiss.discovery.hidden.reset_subtitle".localized : "swiss.discovery.hidden.subtitle".localized)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                Spacer(minLength: 8)
                if !subscription.hasFreeExtras { plusBadge }
                Image(systemName: showsHiddenOnly ? "xmark" : "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(JourneyVisual.secondaryText)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 62)
            .background(showsHiddenOnly ? JourneyVisual.softSurface : Color.clear, in: shape)
            .overlay(shape.stroke(showsHiddenOnly ? JourneyVisual.accentStrong : JourneyVisual.softBorder, lineWidth: showsHiddenOnly ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityAddTraits(showsHiddenOnly ? .isSelected : [])
        .accessibilityIdentifier("swiss.discovery.hidden")
    }

    private func representativePlace(for setting: SwissDiscoverySetting) -> SwissDiscoveryPlace {
        let preferredID: String
        switch setting {
        case .city: preferredID = "bern"
        case .mountain: preferredID = "matterhorn"
        case .lake: preferredID = "oeschinensee"
        case .all: preferredID = "bern-region"
        }
        return SwissDiscoveryCatalog.places.first(where: { $0.id == preferredID })
            ?? SwissDiscoveryCatalog.places[0]
    }

    /// Editorial section title ("ВАРТО ПОБАЧИТИ") with the place count on the right.
    private func sectionHeader(title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased())
                .font(.system(size: 22, weight: .black))
                .tracking(-0.2)
                .foregroundStyle(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Text("swiss.discovery.places_count".localized(with: count))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(JourneyVisual.secondaryText)
        }
        .padding(.top, 6)
    }

    private var emptyState: some View {
        JourneyGlassPanel(cornerRadius: 26) {
            VStack(spacing: 13) {
                Image(systemName: showsSavedOnly ? "bookmark.slash" : "binoculars.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Theme.Colors.textPrimary)
                Text("swiss.discovery.empty.title".localized)
                    .font(.system(size: 19, weight: .bold, design: .default))
                    .foregroundStyle(JourneyVisual.primaryText)
                Text("swiss.discovery.empty.subtitle".localized)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .multilineTextAlignment(.center)
                Button("swiss.discovery.empty.reset".localized) {
                    query = ""
                    selectedFilter = .all
                    selectedSetting = .all
                    showsSavedOnly = false
                    showsHiddenOnly = false
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background(JourneyVisual.lime)
                .clipShape(Capsule())
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    private var sourceFooter: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(Theme.Colors.textPrimary)
            Text("swiss.discovery.source_footer".localized(with: SwissDiscoveryCatalog.verifiedAt))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }

    private func toggleSaved(_ place: SwissDiscoveryPlace) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if savedPlaceIDs.contains(place.id) {
            savedPlaceIDs.remove(place.id)
        } else {
            if !subscription.hasFreeExtras && savedPlaceIDs.count >= SwissDiscoveryProgressStore.freeSavedLimit {
                showPaywall = true
                return
            }
            savedPlaceIDs.insert(place.id)
        }
        SwissDiscoveryProgressStore.save(savedPlaceIDs)
    }

    private static let hiddenPlaceIDs: Set<String> = ["creux-du-van", "ruinaulta", "monte-generoso", "st-gallen-abbey"]
}

private struct SwissDiscoveryMapView: View {
    let places: [SwissDiscoveryPlace]
    let ratings: [String: APIClient.DiscoveryRatingSummary]
    let openPlace: (SwissDiscoveryPlace) -> Void

    @State private var selectedPlace: SwissDiscoveryPlace?
    @State private var position: MapCameraPosition = .camera(
        MapCamera(
            centerCoordinate: CLLocationCoordinate2D(latitude: 46.82, longitude: 8.23),
            distance: 430_000,
            heading: 0,
            pitch: 38
        )
    )

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("swiss.discovery.map.title".localized.uppercased())
                .font(.system(size: 15, weight: .black))
                .tracking(0.6)
                .foregroundStyle(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)

            Map(position: $position) {
                ForEach(places) { place in
                    Annotation(place.title, coordinate: place.coordinate, anchor: .bottom) {
                        Button {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                                selectedPlace = place
                            }
                        } label: {
                            VStack(spacing: 0) {
                                Image(systemName: selectedPlace?.id == place.id ? "mappin.circle.fill" : "mappin.circle")
                                    .font(.system(size: selectedPlace?.id == place.id ? 38 : 31, weight: .bold))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.black, JourneyVisual.lime)
                                    .shadow(color: .black.opacity(0.46), radius: 6, y: 4)
                                Text(place.title)
                                    .font(.system(size: 9, weight: .bold, design: .default))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .padding(.horizontal, 7)
                                    .frame(height: 23)
                                    .background(Color.black.opacity(0.8))
                                    .clipShape(Capsule())
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .mapStyle(.imagery(elevation: .realistic))
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .frame(height: 560)
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(alignment: .bottom) {
                if let selectedPlace {
                    Button { openPlace(selectedPlace) } label: {
                        HStack(spacing: 12) {
                            BundledPicture(name: selectedPlace.imageName, size: .thumbnail)
                                .frame(width: 72, height: 72)
                                .cropped(to: RoundedRectangle(cornerRadius: 17, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(selectedPlace.title)
                                    .font(.system(size: 16, weight: .bold, design: .default))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                Text(selectedPlace.region)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.62))
                                if let rating = ratings[selectedPlace.id], rating.reviewCount > 0 {
                                    Label(String(format: "%.1f", rating.averageRating), systemImage: "star.fill")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(JourneyVisual.accentText)
                                }
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 42, height: 42)
                                .background(JourneyVisual.lime)
                                .clipShape(Circle())
                        }
                        .padding(10)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.24), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 30).stroke(Color.white.opacity(0.28), lineWidth: 1))
        }
    }
}

/// Full-bleed cover: the postcard places swipe by on their own, like stories, with a slow drift on the photo.
private struct SwissDiscoveryHeroCarousel: View {
    static let height: CGFloat = 610
    private static let dwell: Double = 6

    let places: [SwissDiscoveryPlace]
    let width: CGFloat
    let topInset: CGFloat
    let scroll: ScrollTracker
    let savedPlaceIDs: Set<String>
    let open: (SwissDiscoveryPlace) -> Void
    let toggleSaved: (SwissDiscoveryPlace) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    /// The current photo zooms and its bar fills. Core Animation does both, see `SlowZoom`.
    @State private var isPlaying = false

    /// Words on the cover are gone after this many points of scrolling.
    private static let fadeDistance: CGFloat = 280

    var body: some View {
        let pull = scroll.pull
        ZStack(alignment: .top) {
            TabView(selection: $index) {
                ForEach(Array(places.enumerated()), id: \.element.id) { position, place in
                    page(place, position: position, height: Self.height + pull)
                        .tag(position)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: width, height: Self.height + pull)
            .offset(y: -pull)

            storyBars
                .padding(.horizontal, 20)
                .padding(.top, topInset + 62)
                .offset(y: -pull)
                .fades(with: scroll, over: Self.fadeDistance)
        }
        .frame(width: width, height: Self.height, alignment: .top)
        .task(id: "\(index)-\(scroll.isCoverVisible)") { await advance() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("swiss.discovery.hero")
    }

    private func page(_ place: SwissDiscoveryPlace, position: Int, height: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            SlowZoom(scale: 1.09, duration: Self.dwell + 2, isMoving: position == index && isPlaying) {
                Image(place.imageName)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .cropped()
            }
            .frame(width: width, height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.5), location: 0),
                    .init(color: .clear, location: 0.24),
                    .init(color: .clear, location: 0.42),
                    .init(color: .black.opacity(0.55), location: 0.7),
                    .init(color: .black.opacity(0.9), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 12) {
                Text("\("swiss.discovery.eyebrow".localized.uppercased())  ·  \(String(format: "%02d", position + 1))/\(String(format: "%02d", places.count))")
                    .font(.system(size: 11, weight: .black).monospacedDigit())
                    .tracking(1)
                    .foregroundStyle(.white.opacity(0.78))

                Text(place.title.uppercased())
                    .font(.system(size: 40, weight: .black))
                    .tracking(-1)
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.55)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                Label(place.region, systemImage: "mappin.and.ellipse")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(JourneyVisual.lime, in: Capsule())

                Text(place.summary)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button { open(place) } label: {
                        HStack(spacing: 8) {
                            Text("swiss.discovery.hero.open".localized)
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20)
                        .frame(height: 48)
                        .background(JourneyVisual.lime, in: Capsule())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
                    .accessibilityIdentifier("swiss.discovery.hero.open.\(place.id)")

                    let saved = savedPlaceIDs.contains(place.id)
                    Button { toggleSaved(place) } label: {
                        Image(systemName: saved ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(saved ? .black : .white)
                            .frame(width: 48, height: 48)
                            .background(saved ? AnyShapeStyle(JourneyVisual.lime) : AnyShapeStyle(.ultraThinMaterial), in: Circle())
                            .overlay(Circle().stroke(Color.white.opacity(saved ? 0 : 0.3), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(saved ? "swiss.discovery.unsave".localized : "swiss.discovery.save".localized)
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 58)
            .frame(width: width, alignment: .leading)
            .fades(with: scroll, over: Self.fadeDistance)
        }
        .frame(width: width, height: height)
        .contentShape(Rectangle())
        .onTapGesture { open(place) }
    }

    /// One bar per place; the current one fills while it is on screen.
    private var storyBars: some View {
        HStack(spacing: 5) {
            ForEach(places.indices, id: \.self) { position in
                StoryBar(fill: fill(for: position))
                    .frame(height: 3)
            }
        }
        .accessibilityHidden(true)
    }

    private func fill(for position: Int) -> StoryBar.Fill {
        if position < index { return .full }
        if position > index { return .empty }
        if reduceMotion { return .full }
        return isPlaying ? .running(seconds: Self.dwell) : .empty
    }

    private func advance() async {
        isPlaying = false
        guard !reduceMotion, scroll.isCoverVisible, places.count > 1 else { return }
        isPlaying = true
        try? await Task.sleep(for: .seconds(Self.dwell))
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.7)) { index = (index + 1) % places.count }
    }
}

/// One bar over the cover. The running one fills by itself, without waking the app on every frame.
private struct StoryBar: UIViewRepresentable {
    enum Fill: Equatable {
        case empty, full
        case running(seconds: Double)
    }

    let fill: Fill

    func makeUIView(context: Context) -> BarView { BarView() }
    func updateUIView(_ view: BarView, context: Context) { view.fill = fill }

    final class BarView: UIView {
        private let bar = CALayer()
        var fill = Fill.empty {
            didSet { if fill != oldValue { show() } }
        }

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            clipsToBounds = true
            backgroundColor = UIColor.white.withAlphaComponent(0.3)
            bar.backgroundColor = UIColor.white.cgColor
            bar.anchorPoint = CGPoint(x: 0, y: 0)
            layer.addSublayer(bar)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            layer.cornerRadius = bounds.height / 2
            show()
        }

        private func show() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bar.bounds = CGRect(origin: .zero, size: bounds.size)
            bar.position = .zero
            bar.isHidden = fill == .empty
            CATransaction.commit()
            guard case .running(let seconds) = fill else {
                bar.removeAnimation(forKey: "fill")
                return
            }
            guard bar.animation(forKey: "fill") == nil else { return }
            let grow = CABasicAnimation(keyPath: "transform.scale.x")
            grow.fromValue = 0
            grow.toValue = 1
            grow.duration = seconds
            grow.isRemovedOnCompletion = false
            bar.add(grow, forKey: "fill")
        }
    }
}

/// "Mountains / lakes / cities" photo tile; the chosen one gets a lime frame.
private struct SwissDiscoveryMoodTile: View {
    let setting: SwissDiscoverySetting
    let place: SwissDiscoveryPlace
    let count: Int
    let selected: Bool
    let action: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        Button(action: action) {
            Color.clear
                .frame(height: 156)
                .frame(maxWidth: .infinity)
                .overlay {
                    BundledPicture(name: place.imageNames.count > 1 ? place.imageNames[1] : place.imageName, size: .tile)
                }
                .overlay {
                    LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .center, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Image(systemName: setting.icon)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 28, height: 28)
                            .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        Text(setting.title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Text("swiss.discovery.places_count".localized(with: count))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .padding(11)
                }
                .cropped(to: shape)
                .overlay(shape.stroke(selected ? JourneyVisual.lime : Color.white.opacity(0.2), lineWidth: selected ? 3 : 1))
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .black))
                            .foregroundStyle(.black)
                            .frame(width: 26, height: 26)
                            .background(JourneyVisual.lime, in: Circle())
                            .padding(8)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel(setting.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Issue number on a place card: "07".
private struct SwissDiscoveryNumberBadge: View {
    let number: Int

    var body: some View {
        Text(String(format: "%02d", number))
            .font(.system(size: 12, weight: .black).monospacedDigit())
            .foregroundStyle(JourneyVisual.lime)
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(Color.black.opacity(0.6), in: Capsule())
            .accessibilityHidden(true)
    }
}

/// The wide card that opens each page of the grid.
private struct SwissDiscoveryWideCard: View {
    let place: SwissDiscoveryPlace
    let number: Int
    let rating: APIClient.DiscoveryRatingSummary?
    let isSaved: Bool
    let action: () -> Void
    let toggleSaved: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

    var body: some View {
        Button(action: action) {
            Color.clear
                .frame(height: 300)
                .frame(maxWidth: .infinity)
                .overlay {
                    BundledPicture(name: place.imageName, size: .cover)
                }
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.35),
                            .init(color: .black.opacity(0.5), location: 0.65),
                            .init(color: .black.opacity(0.88), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(place.region, systemImage: "mappin")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(JourneyVisual.lime)
                        Text(place.title)
                            .font(.system(size: 26, weight: .heavy))
                            .tracking(-0.4)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 14) {
                            Label(place.season, systemImage: "sun.max.fill")
                            Label(place.duration, systemImage: "clock.fill")
                            if let rating, rating.reviewCount > 0 {
                                Label(String(format: "%.1f", rating.averageRating), systemImage: "star.fill")
                            }
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1)
                    }
                    .padding(18)
                }
                .overlay(alignment: .topLeading) {
                    SwissDiscoveryNumberBadge(number: number).padding(14)
                }
                .cropped(to: shape)
                .overlay(shape.stroke(Color.white.opacity(0.28), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(place.title), \(place.region)")
        .accessibilityIdentifier("swiss.discovery.place.\(place.id)")
        .overlay(alignment: .topTrailing) {
            SwissDiscoverySaveButton(isSaved: isSaved, action: toggleSaved).padding(12)
        }
        .shadow(color: .black.opacity(0.14), radius: 14, y: 7)
    }
}

/// Portrait photo tile for the two-column grid: the photo carries the card, text sits on a short fade.
private struct SwissDiscoveryEditorialCard: View {
    let place: SwissDiscoveryPlace
    var number: Int = 0
    let rating: APIClient.DiscoveryRatingSummary?
    let isSaved: Bool
    let action: () -> Void
    let toggleSaved: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        Button(action: action) {
            Color.clear
                .frame(height: 250)
                .frame(maxWidth: .infinity)
                .overlay {
                    BundledPicture(name: place.imageName, size: .tile)
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black.opacity(0.45), location: 0.45),
                            .init(color: .black.opacity(0.85), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 130)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(place.title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Label(place.region, systemImage: "mappin")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Image(systemName: "clock")
                            Text(place.duration)
                                .lineLimit(1)
                            if let rating, rating.reviewCount > 0 {
                                Image(systemName: "star.fill")
                                Text(String(format: "%.1f", rating.averageRating))
                            }
                        }
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(JourneyVisual.lime)
                    }
                    .padding(12)
                }
                .cropped(to: shape)
                .overlay(shape.stroke(Color.white.opacity(0.28), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(place.title), \(place.region)")
        .accessibilityIdentifier("swiss.discovery.place.\(place.id)")
        .overlay(alignment: .topTrailing) {
            SwissDiscoverySaveButton(isSaved: isSaved, action: toggleSaved, compact: true)
                .padding(8)
        }
        .overlay(alignment: .topLeading) {
            if number > 0 {
                SwissDiscoveryNumberBadge(number: number).padding(10)
            }
        }
        .shadow(color: .black.opacity(0.14), radius: 10, y: 5)
    }
}

private struct SwissDiscoverySaveButton: View {
    let isSaved: Bool
    let action: () -> Void
    var compact = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                .font(.system(size: compact ? 13 : 15, weight: .bold))
                .foregroundStyle(isSaved ? .black : .white)
                .frame(width: compact ? 38 : 44, height: compact ? 38 : 44)
                .background(isSaved ? JourneyVisual.lime : Color.black.opacity(0.52))
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.white.opacity(isSaved ? 0 : 0.28), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isSaved ? "swiss.discovery.unsave".localized : "swiss.discovery.save".localized)
    }
}

private struct SavedMapPicture: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// The saved picture of the map, large enough to read the names of villages; it moves sideways under the finger.
private struct SavedMapView: View {
    let title: String
    let image: UIImage
    let remove: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(height: max(geometry.size.height, geometry.size.width * image.size.height / max(image.size.width, 1)))
                        .accessibilityLabel(title)
                }
                .defaultScrollAnchor(.center)
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .destructive) {
                        remove()
                        dismiss()
                    } label: { Image(systemName: "trash") }
                    .accessibilityLabel("deadline.delete".localized)
                }
                ToolbarItem(placement: .topBarTrailing) { Button("common.close".localized) { dismiss() } }
            }
        }
        .tint(JourneyVisual.primaryText)
    }
}

struct SwissDiscoveryDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager

    let place: SwissDiscoveryPlace
    let isSaved: Bool
    let toggleSaved: () -> Void

    @State private var visitedPlaceIDs = Set<String>()
    @State private var selectedPhotoIndex = 0
    @State private var reviewPage: APIClient.DiscoveryReviewPage?
    @State private var myReview: APIClient.DiscoveryReview?
    @State private var isLoadingReviews = false
    @State private var showReviewEditor = false
    @State private var showAuth = false
    @State private var pendingReviewAfterAuth = false
    @State private var reviewNotice: String?
    @State private var reviewLoadError: String?
    @State private var offlineNotice: String?
    @State private var downloadingOffline = false
    @State private var savedMap: SavedMapPicture?
    @ObservedObject private var network = GlobalNetworkMonitor.shared
    @StateObject private var offlineCache = OfflineMapCacheService()
    @StateObject private var subscription = SubscriptionManager.shared
    @State private var showPaywall = false

    private var isVisited: Bool { visitedPlaceIDs.contains(place.id) }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Read only by the cover and the top bar, never here: see `ScrollTracker`.
    @State private var scroll = ScrollTracker(coverHeight: Self.heroHeight)
    @State private var similarPlace: SwissDiscoveryPlace?
    @State private var savedRevision = 0

    private static let heroHeight: CGFloat = 600

    /// Places with the same scenery, closest match first.
    private var similarPlaces: [SwissDiscoveryPlace] {
        let scored: [(place: SwissDiscoveryPlace, score: Int)] = SwissDiscoveryCatalog.places.compactMap { other in
            guard other.id != place.id else { return nil }
            let sharedSettings: Int = other.settings.intersection(place.settings).count
            let sharedFilters: Int = other.filters.intersection(place.filters).count
            let score = sharedSettings * 2 + sharedFilters
            return score > 1 ? (other, score) : nil
        }
        return scored.sorted { $0.score > $1.score }.prefix(8).map { $0.place }
    }

    private var screen: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                JourneyPageBackground()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        PullStretch(tracker: scroll) { pull in
                            hero(width: proxy.size.width, topInset: proxy.safeAreaInsets.top, pull: pull)
                        }
                        detailContent
                    }
                    .frame(width: proxy.size.width)
                }
                .ignoresSafeArea(edges: .top)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top
                } action: { _, offset in
                    scroll.update(offset: offset, collapsesAt: Self.heroHeight - proxy.safeAreaInsets.top - 80)
                }

                CollapsingBar(tracker: scroll) { stickyHeader(collapsed: $0) }
            }
        }
    }

    private var screenWithLifecycle: some View {
        screen
        .safeAreaInset(edge: .bottom) { bottomBar }
        .navigationBarHidden(true)
        .interactiveSwipeBackEnabled()
        .hidesJourneyBottomBar()
        .onAppear {
            visitedPlaceIDs = SwissDiscoveryProgressStore.visitedPlaceIDs()
            appContainer.telemetry.retention(
                .contentOpened,
                source: "swiss_discovery_detail",
                meta: ["place": place.id]
            )
        }
        .navigationDestination(item: $similarPlace) { other in
            let _ = savedRevision
            SwissDiscoveryDetailView(
                place: other,
                isSaved: SwissDiscoveryProgressStore.savedPlaceIDs().contains(other.id),
                toggleSaved: { toggleStoredSave(other) }
            )
        }
    }

    var body: some View {
        screenWithLifecycle
        .task(id: sessionManager.isAuthenticated) {
            await loadReviews()
        }
        .onChange(of: sessionManager.isAuthenticated) { _, authenticated in
            guard authenticated, pendingReviewAfterAuth else { return }
            pendingReviewAfterAuth = false
            showAuth = false
            showReviewEditor = true
        }
        .sheet(isPresented: $showAuth) {
            AuthEntryView(showsCloseButton: true) { showAuth = false }
                .environment(\.locale, appContainer.currentLocale)
                .environmentObject(appContainer)
                .environmentObject(lockManager)
                .environmentObject(sessionManager)
        }
        .sheet(isPresented: $showReviewEditor) {
            SwissDiscoveryReviewEditor(
                place: place,
                existingReview: myReview,
                onChanged: {
                    showReviewEditor = false
                    Task { await loadReviews() }
                }
            )
        }
        .fullScreenCover(isPresented: $showPaywall) { SubscriptionView(source: .discovery) }
        .alert("swiss.discovery.offline.title".localized, isPresented: Binding(get: { offlineNotice != nil }, set: { if !$0 { offlineNotice = nil } })) {
            Button("common.ok".localized) {}
        } message: { Text(offlineNotice ?? "") }
        .sheet(item: $savedMap) { map in
            SavedMapView(title: place.title, image: map.image) { offlineCache.removeSnapshot(for: place.id) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("swiss.discovery.detail.\(place.id)")
    }

    /// Saving a place opened from "similar places": same free limit as the list.
    private func toggleStoredSave(_ other: SwissDiscoveryPlace) {
        var ids = SwissDiscoveryProgressStore.savedPlaceIDs()
        if ids.contains(other.id) {
            ids.remove(other.id)
        } else {
            guard subscription.hasFreeExtras || ids.count < SwissDiscoveryProgressStore.freeSavedLimit else {
                showPaywall = true
                return
            }
            ids.insert(other.id)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        SwissDiscoveryProgressStore.save(ids)
        savedRevision &+= 1
    }

    /// Glass buttons over the photo; a paper bar with the place name once the photo has scrolled away.
    private func stickyHeader(collapsed: Bool) -> some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("common.back".localized)
            .accessibilityIdentifier("swiss.discovery.detail.back")

            Text(place.title)
                .font(.system(size: 16, weight: .heavy))
                .foregroundStyle(JourneyVisual.primaryText)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(collapsed ? 1 : 0)
                .accessibilityHidden(!collapsed)

            ShareLink(item: place.officialURL) {
                Image(systemName: "square.and.arrow.up")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("common.share".localized)
        }
        .font(.system(size: 16, weight: .bold))
        .foregroundStyle(collapsed ? JourneyVisual.primaryText : .white)
        .buttonStyle(SwissDiscoveryHeaderButtonStyle(onPaper: collapsed))
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .background {
            JourneyVisual.pageBackground
                .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.softBorder).frame(height: 1) }
                .ignoresSafeArea(edges: .top)
                .opacity(collapsed ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.2), value: collapsed)
    }

    /// Full-bleed photos with story bars, a slow drift on the photo and the name set big over it.
    private func hero(width: CGFloat, topInset: CGFloat, pull: CGFloat) -> some View {
        let height = Self.heroHeight + pull
        return ZStack(alignment: .bottomLeading) {
            TabView(selection: $selectedPhotoIndex) {
                ForEach(Array(place.imageNames.enumerated()), id: \.offset) { index, imageName in
                    SlowZoom(scale: 1.1, duration: 14, repeats: true, isMoving: index == selectedPhotoIndex && !reduceMotion) {
                        Image(imageName)
                            .resizable()
                            .scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                            .cropped()
                    }
                    .frame(width: width, height: height)
                    .tag(index)
                    .accessibilityHidden(true)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(width: width, height: height)

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.5), location: 0),
                    .init(color: .clear, location: 0.22),
                    .init(color: .clear, location: 0.4),
                    .init(color: .black.opacity(0.6), location: 0.72),
                    .init(color: .black.opacity(0.92), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 12) {
                Label(place.region, systemImage: "mappin.and.ellipse")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(JourneyVisual.lime, in: Capsule())

                Text(place.title.uppercased())
                    .font(.system(size: 42, weight: .black))
                    .tracking(-1.2)
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.55)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                Text(place.summary)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 58)
            .fades(with: scroll, over: 300)
            .allowsHitTesting(false)

            HStack(spacing: 5) {
                ForEach(place.imageNames.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == selectedPhotoIndex ? Color.white : Color.white.opacity(0.32))
                        .frame(height: 3)
                }
            }
            .padding(.horizontal, 20)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, topInset + 62)
            .animation(.easeOut(duration: 0.2), value: selectedPhotoIndex)
            .accessibilityHidden(true)
        }
        .frame(width: width, height: height)
        .offset(y: -pull)
        .frame(height: Self.heroHeight, alignment: .top)
    }

    private var detailContent: some View {
        VStack(alignment: .leading, spacing: 26) {
            factsStrip

            VStack(alignment: .leading, spacing: 10) {
                sectionKicker(number: 1, title: "swiss.discovery.detail.why".localized)
                Text(place.details)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(JourneyVisual.primaryText.opacity(0.86))
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("swiss.discovery.detail.description")
            }

            gallery

            tipCard

            VStack(alignment: .leading, spacing: 12) {
                sectionKicker(number: 2, title: "swiss.discovery.detail.where".localized)
                whereMap
                detailInfoCard(
                    icon: "figure.walk.motion",
                    swatch: JourneyCategoryPalette.sky,
                    title: "swiss.discovery.detail.route_format".localized,
                    text: place.route
                )
                offlineButton
            }

            if !similarPlaces.isEmpty {
                similarSection
            }

            Link(destination: place.officialURL) {
                HStack(spacing: 12) {
                    JourneyCategoryIcon(symbol: "checkmark.seal.fill", swatch: JourneyCategoryPalette.teal, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("swiss.discovery.detail.official_source".localized)
                            .font(.system(size: 15, weight: .bold, design: .default))
                            .foregroundStyle(JourneyVisual.primaryText)
                        Text("swiss.discovery.detail.verified".localized(with: SwissDiscoveryCatalog.verifiedAt))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(JourneyVisual.secondaryText)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)

            reviewsSection

            Text("swiss.discovery.detail.illustration_note".localized)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(JourneyVisual.secondaryText)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 28)
        // Paper sheet that slides over the photo instead of a hard black-to-white edge.
        .background(
            JourneyVisual.pageBackground,
            in: UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)
        )
        .padding(.top, -30)
    }

    /// Season, time and region in one black strip, read at a glance before the story.
    private var factsStrip: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return HStack(alignment: .top, spacing: 0) {
            fact(icon: "sun.max.fill", label: "swiss.discovery.detail.season".localized, value: place.season)
            Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1).padding(.vertical, 4)
            fact(icon: "clock.fill", label: "swiss.discovery.detail.time".localized, value: place.duration)
            Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1).padding(.vertical, 4)
            fact(icon: "sparkles", label: "swiss.discovery.detail.good_for".localized, value: goodFor)
        }
        .padding(.vertical, 14)
        .background(JourneyVisual.black, in: shape)
        .overlay(shape.stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    /// What the place suits, in the catalog's own filter words.
    private var goodFor: String {
        let titles = SwissDiscoveryFilter.allCases.filter { $0 != .all && place.filters.contains($0) }.map(\.title)
        return titles.isEmpty ? place.region : titles.joined(separator: " · ")
    }

    private func fact(icon: String, label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(label.uppercased(), systemImage: icon)
                .font(.system(size: 9, weight: .black))
                .tracking(0.6)
                .foregroundStyle(JourneyVisual.lime)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func sectionKicker(number: Int, title: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(format: "%02d", number))
                .font(.system(size: 13, weight: .black).monospacedDigit())
                .foregroundStyle(.black)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
            Text(title.uppercased())
                .font(.system(size: 22, weight: .black))
                .tracking(-0.3)
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var tipCard: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            Label("swiss.discovery.detail.tip".localized.uppercased(), systemImage: "lightbulb.max.fill")
                .font(.system(size: 11, weight: .black))
                .tracking(0.8)
                .foregroundStyle(JourneyVisual.lime)
            Text(place.tip)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.black, in: shape)
        .overlay(alignment: .topTrailing) {
            Image(systemName: "quote.closing")
                .font(.system(size: 54, weight: .black))
                .foregroundStyle(JourneyVisual.lime.opacity(0.14))
                .padding(14)
                .accessibilityHidden(true)
        }
    }

    /// A still map with the pin; the route button opens it in Maps. Without internet, the saved picture takes its place.
    private var whereMap: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        let saved = network.isOnline ? nil : offlineCache.loadSnapshot(for: place.id)
        return Group {
            if let saved {
                Color.clear.overlay { Image(uiImage: saved).resizable().scaledToFill() }
            } else {
                Map(
                    initialPosition: .region(MKCoordinateRegion(center: place.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.6))),
                    interactionModes: []
                ) {
                    Marker(place.title, systemImage: "mappin", coordinate: place.coordinate)
                        .tint(JourneyVisual.black)
                }
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
            }
        }
        .frame(height: 210)
        .cropped(to: shape)
        .overlay(shape.stroke(JourneyVisual.softBorder, lineWidth: 1))
        .overlay(alignment: .topLeading) {
            Label(place.region, systemImage: "mappin")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(JourneyVisual.lime)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(JourneyVisual.black, in: Capsule())
                .padding(12)
        }
        .contentShape(shape)
        .onTapGesture { if let saved { savedMap = SavedMapPicture(image: saved) } else { openInMaps() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("swiss.discovery.detail.where".localized + ", " + place.region)
        .accessibilityHint((saved == nil ? "swiss.discovery.detail.open_route" : "swiss.discovery.offline.open").localized)
        .accessibilityAddTraits(.isButton)
    }

    /// Saves a picture of the map; once it is there, opens it.
    private var offlineButton: some View {
        let isSaved = offlineCache.hasSnapshot(for: place.id)
        return Button {
            if let image = offlineCache.loadSnapshot(for: place.id) {
                savedMap = SavedMapPicture(image: image)
                return
            }
            guard subscription.hasFreeExtras else { showPaywall = true; return }
            Task {
                downloadingOffline = true
                defer { downloadingOffline = false }
                do {
                    try await offlineCache.saveSnapshot(for: place.id, center: place.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.22, longitudeDelta: 0.22))
                    offlineNotice = "swiss.discovery.offline.saved".localized
                } catch { offlineNotice = "Не вдалося зберегти карту. Перевір з’єднання й спробуй ще раз.".localized }
            }
        } label: {
            HStack(spacing: 10) {
                if downloadingOffline {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: isSaved ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                }
                Text((isSaved ? "swiss.discovery.offline.open" : "swiss.discovery.offline.save").localized)
                Spacer()
                if Sales.isOpen {
                    Text("PLUS")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(JourneyVisual.lime, in: Capsule())
                }
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(JourneyVisual.primaryText)
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(downloadingOffline)
    }

    private var similarSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionKicker(number: 3, title: "swiss.discovery.detail.similar".localized)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(similarPlaces) { other in
                        Button { similarPlace = other } label: {
                            Color.clear
                                .frame(width: 168, height: 220)
                                .overlay {
                                    BundledPicture(name: other.imageName, size: .tile)
                                }
                                .overlay {
                                    LinearGradient(colors: [.clear, .black.opacity(0.82)], startPoint: .center, endPoint: .bottom)
                                }
                                .overlay(alignment: .bottomLeading) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(other.title)
                                            .font(.system(size: 16, weight: .heavy))
                                            .foregroundStyle(.white)
                                            .multilineTextAlignment(.leading)
                                            .lineLimit(2)
                                        Text(other.region)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(JourneyVisual.lime)
                                            .lineLimit(1)
                                    }
                                    .padding(12)
                                }
                                .cropped(to: RoundedRectangle(cornerRadius: 22, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(CardPressStyle())
                        .accessibilityLabel("\(other.title), \(other.region)")
                        .accessibilityIdentifier("swiss.discovery.similar.\(other.id)")
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollClipDisabled()
        }
    }

    /// Route first, then visited and saved: the three things people do on this page.
    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button(action: openInMaps) {
                HStack(spacing: 8) {
                    Image(systemName: "map.fill")
                    Text("swiss.discovery.detail.open_route".localized)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(JourneyVisual.lime, in: Capsule())
                .festiveSnow(cornerRadius: 27)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
            .accessibilityIdentifier("swiss.discovery.detail.route")

            Button(action: toggleVisited) {
                Image(systemName: isVisited ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(isVisited ? JourneyVisual.lime : JourneyVisual.primaryText)
                    .frame(width: 54, height: 54)
                    .background(isVisited ? AnyShapeStyle(JourneyVisual.black) : AnyShapeStyle(Theme.Colors.card), in: Circle())
                    .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: isVisited ? 0 : 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isVisited ? "swiss.discovery.detail.visited".localized : "swiss.discovery.detail.mark_visited".localized)

            Button(action: toggleSaved) {
                Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(isSaved ? JourneyVisual.lime : JourneyVisual.primaryText)
                    .frame(width: 54, height: 54)
                    .background(isSaved ? AnyShapeStyle(JourneyVisual.black) : AnyShapeStyle(Theme.Colors.card), in: Circle())
                    .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: isSaved ? 0 : 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isSaved ? "swiss.discovery.unsave".localized : "swiss.discovery.save".localized)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(
            JourneyVisual.pageBackground
                .overlay(alignment: .top) { Rectangle().fill(JourneyVisual.softBorder).frame(height: 1) }
                .ignoresSafeArea()
        )
    }

    private func detailInfoCard(icon: String, swatch: JourneyCategorySwatch, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            JourneyCategoryIcon(symbol: icon, swatch: swatch, size: 40)
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 15, weight: .bold, design: .default))
                    .foregroundStyle(JourneyVisual.primaryText)
                Text(text)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
    }

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("swiss.discovery.gallery".localized.uppercased())
                    .font(.system(size: 22, weight: .black))
                    .tracking(-0.3)
                    .foregroundStyle(JourneyVisual.primaryText)
                Spacer()
                Text("swiss.discovery.photos_count".localized(with: place.imageNames.count))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(JourneyVisual.secondaryText)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach(Array(place.imageNames.enumerated()), id: \.offset) { index, imageName in
                        Button {
                            withAnimation(.easeInOut(duration: 0.24)) { selectedPhotoIndex = index }
                        } label: {
                            Image(imageName)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 200, height: 140)
                                .cropped(to: RoundedRectangle(cornerRadius: 19, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 19)
                                        .stroke(index == selectedPhotoIndex ? JourneyVisual.lime : Color.white.opacity(0.18), lineWidth: index == selectedPhotoIndex ? 2 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .contentMargins(.horizontal, 0, for: .scrollContent)
        }
        .accessibilityIdentifier("swiss.discovery.gallery")
    }

    private var reviewsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("swiss.discovery.reviews.title".localized)
                        .font(.system(size: 22, weight: .bold, design: .default))
                        .foregroundStyle(JourneyVisual.primaryText)
                    Text("swiss.discovery.reviews.count".localized(with: reviewPage?.reviewCount ?? 0))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(JourneyVisual.secondaryText)
                }
                Spacer()
                if let reviewPage, reviewPage.reviewCount > 0 {
                    HStack(spacing: 6) {
                        Image(systemName: "star.fill")
                            .foregroundStyle(Theme.Colors.textPrimary)
                        Text(String(format: "%.1f", reviewPage.averageRating))
                            .font(.system(size: 20, weight: .bold, design: .default))
                            .foregroundStyle(JourneyVisual.primaryText)
                    }
                }
            }

            Button(action: reviewButtonTapped) {
                HStack(spacing: 10) {
                    Image(systemName: myReview == nil ? "star.bubble.fill" : "pencil.circle.fill")
                    Text(sessionManager.isAuthenticated
                         ? (myReview == nil ? "swiss.discovery.reviews.write".localized : "swiss.discovery.reviews.edit".localized)
                         : "swiss.discovery.reviews.sign_in".localized)
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 15, weight: .bold, design: .default))
                .foregroundStyle(.black)
                .padding(.horizontal, 17)
                .frame(height: 54)
                .background(JourneyVisual.lime)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)

            if let reviewNotice {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.Colors.textPrimary)
                    Text(reviewNotice)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(JourneyVisual.secondaryText)
                    Spacer()
                    Button { self.reviewNotice = nil } label: {
                        Image(systemName: "xmark")
                            .foregroundStyle(JourneyVisual.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .background(Theme.Colors.card)
                .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            }

            if let reviewLoadError {
                JourneyGlassPanel(cornerRadius: 20) {
                    HStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.orange)
                        Text(reviewLoadError)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(JourneyVisual.secondaryText)
                        Spacer()
                        Button {
                            Task { await loadReviews() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Theme.Colors.textPrimary)
                                .frame(width: 38, height: 38)
                                .background(Theme.Colors.card)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("swiss.discovery.reviews.retry".localized)
                    }
                    .padding(14)
                }
            } else if isLoadingReviews && reviewPage == nil {
                ProgressView()
                    .tint(JourneyVisual.lime)
                    .frame(maxWidth: .infinity, minHeight: 90)
            } else if let items = reviewPage?.items, !items.isEmpty {
                ForEach(items) { review in
                    reviewCard(review)
                }
            } else if reviewPage != nil {
                Text("swiss.discovery.reviews.empty".localized)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
                    .multilineTextAlignment(.center)
            }
        }
        .accessibilityIdentifier("swiss.discovery.reviews")
    }

    private func reviewCard(_ review: APIClient.DiscoveryReview) -> some View {
        JourneyGlassPanel(cornerRadius: 22) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(review.authorLabel)
                            .font(.system(size: 14, weight: .bold, design: .default))
                            .foregroundStyle(JourneyVisual.primaryText)
                        HStack(spacing: 3) {
                            ForEach(1...5, id: \.self) { value in
                                Image(systemName: value <= review.rating ? "star.fill" : "star")
                            }
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(JourneyVisual.accentText)
                    }
                    Spacer()
                    if !review.isMine {
                        Menu {
                            Button("swiss.discovery.reviews.report".localized, role: .destructive) {
                                report(review)
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(JourneyVisual.secondaryText)
                                .frame(width: 36, height: 36)
                        }
                    }
                }
                Text(review.comment)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }

    private func reviewButtonTapped() {
        if sessionManager.isAuthenticated {
            showReviewEditor = true
        } else {
            pendingReviewAfterAuth = true
            showAuth = true
        }
    }

    private func loadReviews() async {
        isLoadingReviews = true
        reviewLoadError = nil
        defer { isLoadingReviews = false }
        do {
            reviewPage = try await APIClient.fetchDiscoveryReviews(placeID: place.id)
            if sessionManager.isAuthenticated {
                myReview = try await APIClient.fetchMyDiscoveryReview(placeID: place.id)
                if let myReview {
                    reviewPage = reviewPage.map {
                        let containsMine = $0.items.contains(where: { $0.id == myReview.id })
                        let items = $0.items.map { $0.id == myReview.id ? myReview : $0 }
                        return APIClient.DiscoveryReviewPage(
                            averageRating: $0.averageRating,
                            reviewCount: $0.reviewCount,
                            items: containsMine ? items : [myReview] + items,
                            myReview: myReview
                        )
                    }
                }
            } else {
                myReview = nil
            }
        } catch {
            reviewLoadError = "swiss.discovery.reviews.load_error".localized
        }
    }

    private func report(_ review: APIClient.DiscoveryReview) {
        guard sessionManager.isAuthenticated else {
            showAuth = true
            return
        }
        Task {
            do {
                try await APIClient.reportDiscoveryReview(reviewID: review.id, reason: "other")
                reviewNotice = "swiss.discovery.reviews.reported".localized
            } catch {
                reviewNotice = error.localizedDescription
            }
        }
    }

    private func openInMaps() {
        let mapItem = MKMapItem(
            location: CLLocation(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude),
            address: nil
        )
        mapItem.name = place.title
        mapItem.openInMaps(launchOptions: [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeTransit
        ])
    }

    private func toggleVisited() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if isVisited {
            visitedPlaceIDs.remove(place.id)
        } else {
            visitedPlaceIDs.insert(place.id)
        }
        SwissDiscoveryProgressStore.saveVisited(visitedPlaceIDs)
    }
}

private struct SwissDiscoveryReviewEditor: View {
    @Environment(\.dismiss) private var dismiss

    let place: SwissDiscoveryPlace
    let existingReview: APIClient.DiscoveryReview?
    let onChanged: () -> Void

    @State private var rating: Int
    @State private var comment: String
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var showDeleteConfirmation = false

    init(place: SwissDiscoveryPlace, existingReview: APIClient.DiscoveryReview?, onChanged: @escaping () -> Void) {
        self.place = place
        self.existingReview = existingReview
        self.onChanged = onChanged
        _rating = State(initialValue: existingReview?.rating ?? 0)
        _comment = State(initialValue: existingReview?.comment ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                JourneyPageBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack(spacing: 13) {
                            BundledPicture(name: place.imageName, size: .thumbnail)
                                .frame(width: 74, height: 74)
                                .cropped(to: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(place.title)
                                    .font(.system(size: 20, weight: .bold, design: .default))
                                    .foregroundStyle(JourneyVisual.primaryText)
                                Text(place.region)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(JourneyVisual.secondaryText)
                            }
                        }

                        VStack(alignment: .leading, spacing: 12) {
                            Text("swiss.discovery.reviews.rating".localized)
                                .font(.system(size: 16, weight: .bold, design: .default))
                                .foregroundStyle(JourneyVisual.primaryText)
                            HStack(spacing: 11) {
                                ForEach(1...5, id: \.self) { value in
                                    Button {
                                        UISelectionFeedbackGenerator().selectionChanged()
                                        rating = value
                                    } label: {
                                        Image(systemName: value <= rating ? "star.fill" : "star")
                                            .font(.system(size: 31, weight: .bold))
                                            .foregroundStyle(value <= rating ? JourneyVisual.lime : JourneyVisual.softBorder)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("\(value)")
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("swiss.discovery.reviews.comment".localized)
                                .font(.system(size: 16, weight: .bold, design: .default))
                                .foregroundStyle(JourneyVisual.primaryText)
                            TextEditor(text: $comment)
                                .font(.system(size: 15, weight: .regular))
                                .foregroundStyle(JourneyVisual.primaryText)
                                .scrollContentBackground(.hidden)
                                .padding(12)
                                .frame(minHeight: 150)
                                .background(Theme.Colors.card)
                                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 20).stroke(JourneyVisual.softBorder, lineWidth: 1))
                                .onChange(of: comment) { _, value in
                                    if value.count > 1000 { comment = String(value.prefix(1000)) }
                                }
                            Text("\(comment.count)/1000")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(JourneyVisual.secondaryText)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.orange)
                        }

                        Button { submit() } label: {
                            HStack {
                                if isSubmitting { ProgressView().tint(.black) }
                                Text(existingReview == nil ? "swiss.discovery.reviews.publish".localized : "swiss.discovery.reviews.update".localized)
                            }
                            .font(.system(size: 16, weight: .bold, design: .default))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 56)
                            .background(JourneyVisual.lime)
                            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isSubmitting)

                        if existingReview != nil {
                            Button(role: .destructive) { showDeleteConfirmation = true } label: {
                                Text("swiss.discovery.reviews.delete".localized)
                                    .font(.system(size: 14, weight: .bold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 48)
                            }
                            .disabled(isSubmitting)
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle(existingReview == nil ? "swiss.discovery.reviews.write".localized : "swiss.discovery.reviews.edit".localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("swiss.discovery.reviews.cancel".localized) { dismiss() }
                }
            }
            .alert("swiss.discovery.reviews.delete_confirm.title".localized, isPresented: $showDeleteConfirmation) {
                Button("swiss.discovery.reviews.delete_confirm.action".localized, role: .destructive) { deleteReview() }
                Button("swiss.discovery.reviews.cancel".localized, role: .cancel) {}
            } message: {
                Text("swiss.discovery.reviews.delete_confirm.body".localized)
            }
        }
    }

    private func submit() {
        let normalized = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...5).contains(rating), normalized.count >= 3 else {
            errorMessage = "swiss.discovery.reviews.validation".localized
            return
        }
        isSubmitting = true
        errorMessage = nil
        Task {
            do {
                _ = try await APIClient.upsertDiscoveryReview(placeID: place.id, rating: rating, comment: normalized)
                onChanged()
            } catch {
                errorMessage = error.localizedDescription
                isSubmitting = false
            }
        }
    }

    private func deleteReview() {
        isSubmitting = true
        Task {
            do {
                try await APIClient.deleteDiscoveryReview(placeID: place.id)
                onChanged()
            } catch {
                errorMessage = error.localizedDescription
                isSubmitting = false
            }
        }
    }
}

private struct SwissDiscoveryHeaderButtonStyle: ButtonStyle {
    var onPaper = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if onPaper {
                    Circle().fill(Theme.Colors.card)
                } else {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(Color.black.opacity(configuration.isPressed ? 0.4 : 0.22))
                }
            }
            .overlay(Circle().stroke(onPaper ? JourneyVisual.softBorder : Color.white.opacity(0.3), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}
