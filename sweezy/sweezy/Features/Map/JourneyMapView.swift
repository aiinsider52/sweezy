import MapKit
import SwiftUI
import UIKit

struct JourneyMapView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.openURL) private var openURL

    private static var defaultCenter: CLLocationCoordinate2D {
        switch APIClient.countryCode {
        case "DE": return CLLocationCoordinate2D(latitude: 52.5200, longitude: 13.4050)
        case "AT": return CLLocationCoordinate2D(latitude: 48.2082, longitude: 16.3738)
        default: return CLLocationCoordinate2D(latitude: 47.3769, longitude: 8.5417)
        }
    }
    private static let minCameraDistance: CLLocationDistance = 700
    private static let maxCameraDistance: CLLocationDistance = 520_000
    private static let defaultCameraDistance: CLLocationDistance = 6_800
    private static let defaultHeading: CLLocationDirection = 18
    private static let defaultPitch: CGFloat = 58

    @State private var cameraDistance: CLLocationDistance = Self.defaultCameraDistance
    @State private var cameraCenter: CLLocationCoordinate2D = Self.defaultCenter
    @State private var cameraHeading: CLLocationDirection = Self.defaultHeading
    @State private var cameraPitch: CGFloat = Self.defaultPitch
    @State private var cameraPosition: MapCameraPosition = .camera(
        MapCamera(
            centerCoordinate: Self.defaultCenter,
            distance: Self.defaultCameraDistance,
            heading: Self.defaultHeading,
            pitch: Self.defaultPitch
        )
    )
    @State private var selectedType: PlaceType?
    @State private var selectedPlace: Place?
    @State private var selectedDiscoveryPlace: SwissDiscoveryPlace?
    @State private var presentedDiscoveryPlace: SwissDiscoveryPlace?
    @State private var presentedPlace: Place?
    @State private var discoverySavedPlaceIDs = Set<String>()
    @State private var showDiscoveryPaywall = false
    @ObservedObject private var subscription = SubscriptionManager.shared
    @State private var showsDiscoveryOnly = false
    @State private var ukrainianOnly = false
    @State private var searchText = ""
    @State private var activeRoute: MKRoute?
    @State private var isCalculatingRoute = false
    @State private var showsPlaceList = false
    @State private var showsSuggestPlace = false
    @State private var businessPage: BusinessPageTarget?
    @State private var showsNearbyRail = true
    @StateObject private var festiveMarkets = FestiveMarketsModel()
    @StateObject private var marketLocator = FestiveMarketLocator()
    @State private var showsMarketsOnly = false
    @State private var selectedMarketID: String?
    @State private var presentedMarket: EventListing?
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    private let filters: [(PlaceType?, String, String)] = [
        (nil, "common.all".localized, "square.grid.2x2"),
        (.government, "map.type.government".localized, "building.columns"),
        (.healthcare, "map.type.healthcare".localized, "cross.case"),
        (.education, "map.type.education".localized, "graduationcap"),
        (.social, "map.type.social".localized, "hands.sparkles"),
        (.employment, "map.type.employment".localized, "briefcase")
    ]

    var body: some View {
        ZStack {
            mapLayer


            VStack(spacing: 10) {
                topControls
                filterBar
                Spacer(minLength: 16)
                    .allowsHitTesting(false)
                if showsOfficeHours {
                    FestiveOfficeHoursPanel(country: festiveCountry, canton: festiveCanton)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if showsNearbyRail {
                    nearbyPlacesRail
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    collapsedNearbyRailChip
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(response: 0.36, dampingFraction: 0.86), value: showsNearbyRail)
            .animation(.spring(response: 0.36, dampingFraction: 0.86), value: showsOfficeHours)
        }
        .overlay(alignment: .trailing) {
            zoomStepper
                .padding(.trailing, 16)
                .padding(.bottom, (showsNearbyRail ? 210 : 96) + (showsOfficeHours ? 110 : 0))
        }
        .task {
            if appContainer.contentService.places.isEmpty {
                await appContainer.contentService.refreshContent()
            }
            if appContainer.locationService.isLocationEnabled {
                appContainer.locationService.startLocationUpdates()
            }
            applyPendingMapFocus()
            discoverySavedPlaceIDs = SwissDiscoveryProgressStore.savedPlaceIDs()
            selectFirstVisiblePlace()
        }
        .task(id: APIClient.countryCode) {
            guard isFestive else { return }
            await festiveMarkets.load(countryCode: APIClient.countryCode)
            await marketLocator.locate(festiveMarkets.all)
        }
        .sheet(item: $presentedMarket) { event in
            EventDetailView(eventId: event.id, initialEvent: event)
                .presentationDetents([.large])
        }
        .onAppear {
            applyPendingMapFocus()
            applyPendingDeepLinkFilter()
        }
        .onChange(of: appContainer.locationService.authorizationStatus) { _, status in
            if status == .authorizedWhenInUse || status == .authorizedAlways {
                appContainer.locationService.startLocationUpdates()
            }
        }
        .onChange(of: appContainer.userProfile?.country) { _, _ in
            showsDiscoveryOnly = false
            showsMarketsOnly = false
            selectedMarketID = nil
            selectedDiscoveryPlace = nil
            selectedPlace = nil
            moveCamera(to: Self.defaultCenter, distance: Self.defaultCameraDistance)
            selectFirstVisiblePlace()
        }
        .fullScreenCover(isPresented: $showDiscoveryPaywall) { SubscriptionView(source: .discovery) }
        .fullScreenCover(item: $businessPage) { target in
            BusinessPageView(businessID: target.id)
                .environmentObject(appContainer)
                .environmentObject(lockManager)
                .environmentObject(sessionManager)
        }
        .onChange(of: selectedPlace?.id) { _, _ in
            guard let selectedPlace else {
                activeRoute = nil
                return
            }
            Task { await calculateRoute(to: selectedPlace) }
        }
        .onChange(of: searchText) { _, _ in
            keepSelectionVisible()
            keepDiscoverySelectionVisible()
        }
        .sheet(isPresented: $showsPlaceList) {
            placeListSheet
        }
        .sheet(item: $presentedPlace) { place in
            PlaceDetailView(
                place: place,
                fallbackAsset: imageName(for: place),
                categoryTitle: place.category.localizedName,
                categoryIcon: icon(for: place),
                locationLine: locationLine(for: place)
            )
            .environmentObject(appContainer)
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $presentedDiscoveryPlace) { place in
            NavigationStack {
                SwissDiscoveryDetailView(
                    place: place,
                    isSaved: discoverySavedPlaceIDs.contains(place.id),
                    toggleSaved: { toggleDiscoverySaved(place) }
                )
            }
        }
        .accessibilityIdentifier("map.screen")
    }

    private func applyPendingDeepLinkFilter() {
        guard let type = MapDeepLinkRouter.pendingFilter else { return }
        MapDeepLinkRouter.pendingFilter = nil
        selectedType = type
        showsDiscoveryOnly = false
        showsMarketsOnly = false
        ukrainianOnly = false
        selectFirstVisiblePlace()
    }

    @MapContentBuilder
    private func placeAnnotation(_ place: Place) -> some MapContent {
        Annotation(place.name, coordinate: place.coordinate.clLocationCoordinate) {
            Button {
                focus(on: place)
            } label: {
                JourneyMapPin(
                    icon: icon(for: place),
                    swatch: swatch(for: place.type),
                    isSelected: selectedPlace?.id == place.id,
                    ukrainian: place.isForUkrainians
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(place.name)
        }
    }

    @MapContentBuilder
    private func discoveryAnnotation(_ place: SwissDiscoveryPlace) -> some MapContent {
        Annotation(place.title, coordinate: place.coordinate) {
            Button {
                focus(on: place)
            } label: {
                JourneyMapPin(
                    icon: "sparkles",
                    swatch: JourneyCategoryPalette.lime,
                    isSelected: selectedDiscoveryPlace?.id == place.id
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(place.title), \(place.region)")
            .accessibilityIdentifier("journey.map.discovery.pin.\(place.id)")
        }
    }

    private var mapLayer: some View {
        Map(position: $cameraPosition, interactionModes: [.pan, .zoom, .rotate, .pitch]) {
            if let activeRoute {
                MapPolyline(activeRoute.polyline)
                    .stroke(
                        JourneyVisual.lime,
                        style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
                    )
            }

            UserAnnotation()

            if !showsDiscoveryOnly && !showsMarketsOnly {
                // The selected pin is drawn last (below) so neighbours never cover it.
                ForEach(mapAnnotationPlaces.filter { $0.id != selectedPlace?.id }) { place in
                    placeAnnotation(place)
                }
            }

            if selectedType == nil && !ukrainianOnly && !showsMarketsOnly {
                ForEach(displayedDiscoveryPlaces.filter { $0.id != selectedDiscoveryPlace?.id }) { place in
                    discoveryAnnotation(place)
                }
            }

            if !showsDiscoveryOnly, !showsMarketsOnly, let selectedPlace,
               mapAnnotationPlaces.contains(where: { $0.id == selectedPlace.id }) {
                placeAnnotation(selectedPlace)
            }
            if !showsMarketsOnly, let selectedDiscoveryPlace,
               displayedDiscoveryPlaces.contains(where: { $0.id == selectedDiscoveryPlace.id }) {
                discoveryAnnotation(selectedDiscoveryPlace)
            }

            if showsMarketsOnly {
                ForEach(locatedMarkets.filter { $0.id != selectedMarketID }) { market in
                    marketAnnotation(market)
                }
                if let selected = locatedMarkets.first(where: { $0.id == selectedMarketID }) {
                    marketAnnotation(selected)
                }
            }
        }
        // Apple's own shop, café and brand pins (Coop, Lidl, Globus…) drown out the help points;
        // keep only what someone new in the country may need in a hurry.
        .mapStyle(.standard(
            elevation: .realistic,
            emphasis: .muted,
            pointsOfInterest: .including([.hospital, .pharmacy, .police, .publicTransport])
        ))
        // Apple's compass sat on top of the battery icon; ours lives in the zoom stepper.
        .mapControls { MapCompass().mapControlVisibility(.hidden) }
        .onMapCameraChange(frequency: .continuous) { context in
            cameraCenter = context.camera.centerCoordinate
            cameraDistance = context.camera.distance
            cameraHeading = context.camera.heading
            cameraPitch = context.camera.pitch
        }
        .ignoresSafeArea()
        // Warm paper wash over the muted map so it reads like the app's illustrations, and a soft
        // paper fade top and bottom where the controls float.
        .overlay {
            ZStack {
                Color(red: 1.0, green: 0.95, blue: 0.84)
                    .opacity(0.32)
                    .blendMode(.multiply)
                VStack(spacing: 0) {
                    LinearGradient(colors: [JourneyVisual.pageBackground.opacity(0.85), JourneyVisual.pageBackground.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 200)
                    Spacer()
                    LinearGradient(colors: [JourneyVisual.pageBackground.opacity(0), JourneyVisual.pageBackground.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 160)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    /// Compact paper stepper; pinch still drives the map, this is the tidy fallback.
    private var zoomStepper: some View {
        VStack(spacing: 2) {
            zoomButton(icon: "plus", label: "journey.map.zoom_in".localized) {
                adjustZoom(factor: 0.62)
            }
            Rectangle()
                .fill(JourneyVisual.softBorder)
                .frame(width: 26, height: 1)
            zoomButton(icon: "minus", label: "journey.map.zoom_out".localized) {
                adjustZoom(factor: 1.55)
            }
            Rectangle()
                .fill(JourneyVisual.softBorder)
                .frame(width: 26, height: 1)
            Button {
                resetNorth()
            } label: {
                Image(systemName: "location.north.line.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(JourneyVisual.coral)
                    .rotationEffect(.degrees(-cameraHeading))
                    .frame(width: 44, height: 40)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("journey.map.north".localized)
        }
        .padding(.vertical, 4)
        .background(JourneyVisual.chrome)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(JourneyVisual.softBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .accessibilityElement(children: .contain)
    }

    private func zoomButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(width: 44, height: 40)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var topControls: some View {
        HStack(spacing: 10) {
            JourneySearchField(text: $searchText, prompt: "journey.map.search_placeholder".localized)

            Button {
                showsPlaceList = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 48, height: 48)
                    .background(JourneyVisual.chrome)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("journey.map.show_list".localized)

            Button {
                activateUserLocation()
            } label: {
                Image(systemName: appContainer.locationService.isLocationEnabled ? "location.fill" : "location")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(appContainer.locationService.isLocationEnabled ? .black : JourneyVisual.primaryText)
                    .frame(width: 48, height: 48)
                    .background(appContainer.locationService.isLocationEnabled ? JourneyVisual.lime : JourneyVisual.chrome)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(appContainer.locationService.isLocationEnabled ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("map.center_on_me.label".localized)
            .accessibilityHint("journey.map.location_hint".localized)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let all = filters.first {
                    JourneyFilterChip(
                        title: all.1,
                        icon: all.2,
                        isSelected: !showsDiscoveryOnly && !ukrainianOnly && !showsMarketsOnly && selectedType == nil
                    ) {
                        applyFilter(nil)
                    }
                }

                if isFestive {
                    JourneyFilterChip(
                        title: "festive.map.markets_filter".localized,
                        icon: "snowflake",
                        isSelected: showsMarketsOnly
                    ) {
                        applyMarketsFilter()
                    }
                    .accessibilityIdentifier("journey.map.markets.filter")
                }

                UkrainianFilterChip(isSelected: ukrainianOnly) {
                    applyUkrainianFilter()
                }
                .accessibilityIdentifier("journey.map.ukrainian.filter")

                ForEach(filters.dropFirst(), id: \.1) { type, title, icon in
                    JourneyFilterChip(
                        title: title,
                        icon: icon,
                        isSelected: !showsDiscoveryOnly && !ukrainianOnly && selectedType == type
                    ) {
                        applyFilter(type)
                    }
                }

                if APIClient.countryCode == "CH" {
                    JourneyFilterChip(
                        title: "swiss.discovery.map_filter".localized,
                        icon: "sparkles",
                        isSelected: showsDiscoveryOnly
                    ) {
                        applyDiscoveryFilter()
                    }
                    .accessibilityIdentifier("journey.map.discovery.filter")
                }
            }
        }
        .contentMargins(.horizontal, 1, for: .scrollContent)
    }

    private var nearbyPlacesRail: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(railTitle)
                    .font(.system(size: 16, weight: .bold, design: .default))
                    .foregroundColor(JourneyVisual.primaryText)

                Text("\(railCount)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(JourneyVisual.lime)
                    .clipShape(Capsule())

                Spacer(minLength: 8)

                Button {
                    showsPlaceList = true
                } label: {
                    Label("journey.map.all_places".localized, systemImage: "list.bullet")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(JourneyVisual.softSurface)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                        showsNearbyRail = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .frame(width: 30, height: 30)
                        .background(JourneyVisual.softSurface)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("journey.map.hide_card".localized)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)

            if railCount == 0 {
                emptyPlacesCard
            } else if showsMarketsOnly {
                marketCarousel
            } else if showsDiscoveryOnly || selectedDiscoveryPlace != nil {
                discoveryCarousel
            } else {
                placeCarousel
            }
        }
        // One surface over the live map instead of a stack of floating chips and cards.
        .background(JourneyVisual.chrome)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(JourneyVisual.softBorder, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.16), radius: 18, y: 6)
    }

    private var collapsedNearbyRailChip: some View {
        HStack {
            Button {
                withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                    showsNearbyRail = true
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "rectangle.bottomthird.inset.filled")
                        .font(.system(size: 13, weight: .bold))
                    Text("journey.map.show_card".localized)
                        .font(.system(size: 13, weight: .bold, design: .default))
                    Text("\(railCount)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(JourneyVisual.lime)
                        .clipShape(Capsule())
                }
                .foregroundColor(JourneyVisual.primaryText)
                .padding(.horizontal, 14)
                .frame(height: 42)
                .background(JourneyVisual.chrome)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("journey.map.show_card".localized)

            Spacer(minLength: 0)
        }
    }

    private var placeCarousel: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(carouselPlaces) { place in
                            placeCard(place)
                                .frame(width: geometry.size.width)
                                .id(place.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .onChange(of: selectedPlace?.id) { _, placeID in
                    guard let placeID else { return }
                    // The selected card may have just been added to the carousel; scroll once it exists.
                    DispatchQueue.main.async {
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                            proxy.scrollTo(placeID, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(height: Self.mapCardHeight + 16)
    }

    /// The twelve nearest places, plus the one the user tapped on the map when it is farther away;
    /// otherwise the carousel cannot scroll to it and keeps showing the first card.
    private var carouselPlaces: [Place] {
        var places = Array(displayedPlaces.prefix(12))
        if let selectedPlace, !places.contains(where: { $0.id == selectedPlace.id }) {
            places.insert(selectedPlace, at: 0)
        }
        return places
    }

    private var discoveryCarousel: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(displayedDiscoveryPlaces) { place in
                            discoveryPlaceCard(place)
                                .frame(width: geometry.size.width)
                                .id(place.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .onChange(of: selectedDiscoveryPlace?.id) { _, placeID in
                    guard let placeID else { return }
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                        proxy.scrollTo(placeID, anchor: .center)
                    }
                }
            }
        }
        .frame(height: Self.mapCardHeight + 16)
    }

    private var emptyPlacesCard: some View {
        JourneyGlassPanel(cornerRadius: 24) {
            HStack(spacing: 13) {
                SweezyCompanion(pose: .guide, size: 60)
                VStack(alignment: .leading, spacing: 3) {
                    Text("journey.map.nothing_found".localized)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                    Text("journey.map.change_search_or_category".localized)
                        .font(.system(size: 12))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
                Spacer()
            }
            .padding(18)
        }
        .frame(height: 96)
    }

    /// Photo height drives the whole card, so the text column and buttons line up with it.
    private static let mapCardHeight: CGFloat = 126

    private func placeCard(_ place: Place) -> some View {
        let saved = appContainer.savedItems.isPlaceSaved(place.id)
        let status = [todayHours(for: place), distanceText(to: place)].compactMap { $0 }.joined(separator: " · ")

        return HStack(alignment: .top, spacing: 14) {
            mapCardPhoto(badge: badgeTitle(for: place), badgeIcon: icon(for: place)) {
                PlacePhotoView(place: place, fallbackAsset: imageName(for: place))
            }

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    mapCardTitle(place.name)
                    mapCardCircleButton(
                        icon: saved ? "heart.fill" : "heart",
                        active: saved,
                        label: "journey.map.save_place".localized
                    ) {
                        appContainer.savedItems.togglePlace(place.id)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    if place.isCommunitySuggested {
                        communityBadge
                    }
                    if place.businessID != nil {
                        businessBadge
                    }
                    mapMetaRow(locationLine(for: place)) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    mapMetaRow(status) {
                        Circle()
                            .fill(statusColor(for: place))
                            .frame(width: 7, height: 7)
                    }
                }
                .padding(.top, 6)

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    mapCardPrimaryButton(
                        title: "map.directions".localized,
                        icon: "arrow.triangle.turn.up.right.diamond.fill",
                        loading: isCalculatingRoute && selectedPlace?.id == place.id
                    ) {
                        openDirections(to: place)
                    }

                    if let businessID = place.businessID {
                        mapCardCircleButton(
                            icon: "storefront.fill",
                            size: 40,
                            label: "business.open_page".localized
                        ) {
                            businessPage = BusinessPageTarget(id: businessID)
                        }
                    }

                    if let bookingURL = bookingURL(for: place) {
                        mapCardCircleButton(
                            icon: "calendar.badge.plus",
                            size: 40,
                            label: "journey.map.book_appointment".localized
                        ) {
                            openURL(bookingURL)
                        }
                    }
                }
            }
            .frame(height: Self.mapCardHeight)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .contentShape(Rectangle())
        .onTapGesture {
            focus(on: place)
            presentedPlace = place
        }
        .accessibilityAction(named: "journey.map.open_place".localized) { presentedPlace = place }
    }

    private func discoveryPlaceCard(_ place: SwissDiscoveryPlace) -> some View {
        let saved = discoverySavedPlaceIDs.contains(place.id)

        return HStack(alignment: .top, spacing: 14) {
            mapCardPhoto(
                place.imageName,
                badge: "swiss.discovery.setting.\(place.settings.first?.rawValue ?? "all")".localized,
                badgeIcon: "sparkles"
            )

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    mapCardTitle(place.title)
                    mapCardCircleButton(
                        icon: saved ? "bookmark.fill" : "bookmark",
                        active: saved,
                        label: "journey.map.save_place".localized
                    ) {
                        toggleDiscoverySaved(place)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    mapMetaRow(place.region) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    mapMetaRow(place.summary) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                    }
                }
                .padding(.top, 6)

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    mapCardPrimaryButton(title: "swiss.discovery.open_place".localized, icon: "arrow.up.right") {
                        presentedDiscoveryPlace = place
                    }
                    mapCardCircleButton(
                        icon: "arrow.triangle.turn.up.right.diamond.fill",
                        size: 40,
                        label: "map.directions".localized
                    ) {
                        openDirections(to: place)
                    }
                }
            }
            .frame(height: Self.mapCardHeight)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .contentShape(Rectangle())
        .onTapGesture { focus(on: place) }
        .accessibilityIdentifier("journey.map.discovery.card.\(place.id)")
    }

    // MARK: - Card parts

    /// Fixed frame first, image as overlay: `scaledToFill` can no longer push the badge
    /// or the text column out of line, which is what made the old card look shifted.
    private func mapCardPhoto(_ asset: String, badge: String, badgeIcon: String) -> some View {
        mapCardPhoto(badge: badge, badgeIcon: badgeIcon) {
            Image(asset)
                .resizable()
                .scaledToFill()
        }
    }

    private func mapCardPhoto<Photo: View>(badge: String, badgeIcon: String, @ViewBuilder photo: () -> Photo) -> some View {
        Color.clear
            .frame(width: 100, height: Self.mapCardHeight)
            .overlay { photo() }
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 54)
            }
            .overlay(alignment: .bottomLeading) {
                Label(badge, systemImage: badgeIcon)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(JourneyVisual.lime)
                    .clipShape(Capsule())
                    .padding(7)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func mapCardTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(JourneyVisual.primaryText)
            .lineLimit(2)
            .minimumScaleFactor(0.85)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Icon column has a fixed width so the location and status texts start on the same x.
    private func mapMetaRow<Leading: View>(_ text: String, @ViewBuilder leading: () -> Leading) -> some View {
        HStack(spacing: 6) {
            leading()
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(text)
                .lineLimit(1)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundColor(JourneyVisual.secondaryText)
    }

    private func mapCardPrimaryButton(title: String, icon: String, loading: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if loading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.black)
                } else {
                    Image(systemName: icon)
                }
                Text(title)
                    .lineLimit(1)
            }
            .font(.system(size: 13, weight: .bold))
            .foregroundColor(.black)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(JourneyVisual.lime)
            .clipShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
    }

    private func mapCardCircleButton(
        icon: String,
        size: CGFloat = 32,
        active: Bool = false,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size * 0.36, weight: .bold))
                .foregroundColor(active ? JourneyVisual.accentStrong : JourneyVisual.primaryText)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(JourneyVisual.softSurface)
                .clipShape(Circle())
                .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var placeListSheet: some View {
        NavigationStack {
            ZStack {
                JourneyVisual.pageBackground
                    .ignoresSafeArea()

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 11) {
                        if selectedType == nil {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("swiss.discovery.map_title".localized)
                                        .font(.system(size: 22, weight: .bold, design: .default))
                                        .foregroundStyle(JourneyVisual.primaryText)
                                    Text("swiss.discovery.map_subtitle".localized)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(JourneyVisual.secondaryText)
                                }
                                Spacer()
                                Text("\(displayedDiscoveryPlaces.count)")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background(JourneyVisual.lime)
                                    .clipShape(Capsule())
                            }
                            .padding(.horizontal, 2)
                            .padding(.bottom, 3)

                            ForEach(displayedDiscoveryPlaces) { place in
                                discoveryPlaceListRow(place)
                            }
                        }

                        if !showsDiscoveryOnly {
                            if selectedType == nil, !displayedPlaces.isEmpty {
                                Text("journey.map.near_you".localized)
                                    .font(.system(size: 18, weight: .bold, design: .default))
                                    .foregroundStyle(JourneyVisual.primaryText)
                                    .padding(.top, 10)
                            }
                            suggestPlaceCard

                            ForEach(displayedPlaces) { place in
                                placeListRow(place)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 28)
                }
            }
            .navigationTitle("journey.map.places_nearby".localized(with: displayedPlaces.count))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showsSuggestPlace = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .foregroundColor(Theme.Colors.textPrimary)
                    .accessibilityLabel("place.suggest.title".localized)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("common.done".localized) {
                        showsPlaceList = false
                    }
                    .foregroundColor(Theme.Colors.textPrimary)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(.ultraThinMaterial)
        .sheet(isPresented: $showsSuggestPlace) {
            SuggestPlaceView()
                .environment(\.locale, appContainer.currentLocale)
                .environmentObject(appContainer)
                .environmentObject(lockManager)
                .environmentObject(sessionManager)
        }
    }

    private var suggestPlaceCard: some View {
        Button {
            showsSuggestPlace = true
        } label: {
            HStack(spacing: 12) {
                SweezyCompanion(pose: .plan, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("place.suggest.card.title".localized)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("place.suggest.card.subtitle".localized)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 38, height: 38)
                    .background(JourneyVisual.lime)
                    .clipShape(Circle())
            }
            .padding(12)
            .background(Theme.Colors.card)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(JourneyVisual.accentStrong.opacity(0.5), style: StrokeStyle(lineWidth: 1.4, dash: [6, 5]))
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("map.suggest_place")
    }

    private func placeListRow(_ place: Place) -> some View {
        Button {
            focus(on: place)
            showsPlaceList = false
        } label: {
            HStack(spacing: 13) {
                Color.clear
                    .frame(width: 86, height: 92)
                    .overlay { PlacePhotoView(place: place, fallbackAsset: imageName(for: place)) }
                    .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: icon(for: place))
                        Text(badgeTitle(for: place))
                        if place.isCommunitySuggested {
                            communityBadge
                        }
                        if place.businessID != nil {
                            businessBadge
                        }
                    }
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(JourneyVisual.accentText)

                    Text(place.name)
                        .font(.system(size: 15, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor(for: place))
                            .frame(width: 6, height: 6)
                        Text(locationLine(for: place))
                            .lineLimit(1)
                        if let distance = distanceText(to: place) {
                            Text("· \(distance)")
                                .lineLimit(1)
                        }
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(10)
            .background(Theme.Colors.card)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(JourneyVisual.softBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var businessBadge: some View {
        Label("business.map.badge".localized, systemImage: "storefront.fill")
            .labelStyle(.titleAndIcon)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(JourneyCategoryPalette.sky.ink)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(JourneyCategoryPalette.sky.fill)
            .clipShape(Capsule())
            .lineLimit(1)
    }

    private var communityBadge: some View {
        Label("place.suggest.badge".localized, systemImage: "person.2.fill")
            .labelStyle(.titleAndIcon)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(JourneyVisual.lime)
            .clipShape(Capsule())
            .lineLimit(1)
    }

    private func discoveryPlaceListRow(_ place: SwissDiscoveryPlace) -> some View {
        Button {
            focus(on: place)
            showsPlaceList = false
        } label: {
            ZStack(alignment: .bottomLeading) {
                FittedAssetImage(name: place.imageName, height: 190)

                LinearGradient(
                    colors: [.clear, .black.opacity(0.9)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text(place.region.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.7)
                        .foregroundStyle(JourneyVisual.lime)
                    Text(place.title)
                        .font(.system(size: 22, weight: .bold, design: .default))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(place.summary)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(2)
                    Label(place.duration, systemImage: "clock")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .padding(15)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 38, height: 38)
                    .background(JourneyVisual.lime)
                    .clipShape(Circle())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(14)
            }
            .frame(height: 190)
            .clipShape(RoundedRectangle(cornerRadius: 25, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .stroke(Color.white.opacity(0.2), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var displayedPlaces: [Place] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = appContainer.contentService.places.filter { place in
            let matchesCountry = place.countryCode == APIClient.countryCode
            let matchesType = selectedType == nil || place.type == selectedType
            let matchesAudience = !ukrainianOnly || place.isForUkrainians
            let matchesSearch = query.isEmpty
                || place.name.localizedCaseInsensitiveContains(query)
                || place.formattedAddress.localizedCaseInsensitiveContains(query)
            return matchesCountry && matchesType && matchesAudience && matchesSearch
        }

        guard let location = appContainer.locationService.currentLocation else {
            return matches
        }
        return matches.sorted { $0.distance(from: location) < $1.distance(from: location) }
    }

    /// Nearest official places plus every business page in view, so businesses never drop off the map
    /// just because the list is long or the user's location is unknown.
    private var mapAnnotationPlaces: [Place] {
        let places = displayedPlaces
        let nearest = places.prefix(24)
        let rest = places.dropFirst(24)
        let businesses = rest.filter { $0.businessID != nil }.prefix(40)
        // Ukrainian parishes and hubs are few and far apart; keep every one on the map.
        let ukrainian = rest.filter { $0.isForUkrainians && $0.businessID == nil }
        return Array(nearest) + Array(businesses) + Array(ukrainian)
    }

    private var displayedDiscoveryPlaces: [SwissDiscoveryPlace] {
        guard APIClient.countryCode == "CH", selectedType == nil, !ukrainianOnly else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return SwissDiscoveryCatalog.places.filter { place in
            query.isEmpty
                || place.title.localizedCaseInsensitiveContains(query)
                || place.region.localizedCaseInsensitiveContains(query)
                || place.summary.localizedCaseInsensitiveContains(query)
        }
    }

    private var railTitle: String {
        if showsMarketsOnly { return "festive.markets.title".localized }
        if showsDiscoveryOnly || selectedDiscoveryPlace != nil {
            return "swiss.discovery.map_title".localized
        }
        if ukrainianOnly { return "map.filter.ukrainian.title".localized }
        return selectedType == nil ? "journey.map.near_you".localized : filterTitle
    }

    private var railCount: Int {
        if showsMarketsOnly { return sortedMarkets.count }
        if showsDiscoveryOnly || selectedDiscoveryPlace != nil {
            return displayedDiscoveryPlaces.count
        }
        return displayedPlaces.count
    }

    private var filterTitle: String {
        filters.first(where: { $0.0 == selectedType })?.1 ?? "journey.map.near_you".localized
    }

    private func applyFilter(_ type: PlaceType?) {
        withAnimation(.easeInOut(duration: 0.22)) {
            showsMarketsOnly = false
            selectedMarketID = nil
            showsDiscoveryOnly = false
            ukrainianOnly = false
            selectedDiscoveryPlace = nil
            selectedType = type
            activeRoute = nil
        }
        selectFirstVisiblePlace()
    }

    /// Embassy, consulates, parishes and hubs sit in a handful of cities, so the camera
    /// pulls back to the whole country instead of staying on the user's street.
    private func applyUkrainianFilter() {
        withAnimation(.easeInOut(duration: 0.24)) {
            showsMarketsOnly = false
            selectedMarketID = nil
            showsDiscoveryOnly = false
            selectedDiscoveryPlace = nil
            selectedType = nil
            ukrainianOnly = true
            activeRoute = nil
        }
        selectFirstVisiblePlace()
        let (center, distance): (CLLocationCoordinate2D, CLLocationDistance) = switch APIClient.countryCode {
        case "DE": (CLLocationCoordinate2D(latitude: 51.1, longitude: 10.4), 1_350_000)
        case "AT": (CLLocationCoordinate2D(latitude: 47.6, longitude: 14.1), 620_000)
        default: (CLLocationCoordinate2D(latitude: 46.95, longitude: 8.15), 380_000)
        }
        moveCamera(to: center, distance: distance, heading: 0, pitch: 30, duration: 0.42)
    }

    private func applyDiscoveryFilter() {
        guard APIClient.countryCode == "CH" else { return }
        withAnimation(.easeInOut(duration: 0.24)) {
            showsMarketsOnly = false
            selectedMarketID = nil
            showsDiscoveryOnly = true
            ukrainianOnly = false
            selectedType = nil
            selectedPlace = nil
            activeRoute = nil
            selectedDiscoveryPlace = displayedDiscoveryPlaces.first
        }
        moveCamera(
            to: CLLocationCoordinate2D(latitude: 46.82, longitude: 8.23),
            distance: 430_000,
            heading: 8,
            pitch: 43,
            duration: 0.42
        )
    }

    private func selectFirstVisiblePlace() {
        selectedPlace = displayedPlaces.first
    }

    private func keepSelectionVisible() {
        guard let selectedPlace, displayedPlaces.contains(where: { $0.id == selectedPlace.id }) else {
            selectFirstVisiblePlace()
            return
        }
    }

    private func keepDiscoverySelectionVisible() {
        guard let selectedDiscoveryPlace else { return }
        guard displayedDiscoveryPlaces.contains(where: { $0.id == selectedDiscoveryPlace.id }) else {
            self.selectedDiscoveryPlace = displayedDiscoveryPlaces.first
            return
        }
    }

    private func focus(on place: Place) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            showsNearbyRail = true
        }
        selectedDiscoveryPlace = nil
        selectedPlace = place
        moveCamera(to: place.coordinate.clLocationCoordinate, distance: 3_600)
    }

    private func focus(on place: SwissDiscoveryPlace) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            showsNearbyRail = true
        }
        selectedPlace = nil
        selectedDiscoveryPlace = place
        activeRoute = nil
        moveCamera(to: place.coordinate, distance: 12_000, heading: 14, pitch: 52)
    }

    private func toggleDiscoverySaved(_ place: SwissDiscoveryPlace) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if discoverySavedPlaceIDs.contains(place.id) {
            discoverySavedPlaceIDs.remove(place.id)
        } else {
            // Same limit as the Discovery screen, so the map is not a way around it.
            if !subscription.isPremium && discoverySavedPlaceIDs.count >= SwissDiscoveryProgressStore.freeSavedLimit {
                showDiscoveryPaywall = true
                return
            }
            discoverySavedPlaceIDs.insert(place.id)
        }
        SwissDiscoveryProgressStore.save(discoverySavedPlaceIDs)
    }

    private func applyPendingMapFocus() {
        guard let target = MapFocusRouter.pending else { return }
        MapFocusRouter.pending = nil
        moveCamera(
            to: CLLocationCoordinate2D(latitude: target.latitude, longitude: target.longitude),
            distance: min(max(2_400, target.spanDelta * 55_000), Self.maxCameraDistance),
            duration: 0.35
        )
    }

    private func activateUserLocation() {
        switch appContainer.locationService.authorizationStatus {
        case .notDetermined:
            appContainer.locationService.requestLocationPermission()
        case .denied, .restricted:
            appContainer.locationService.openAppSettings()
        case .authorizedWhenInUse, .authorizedAlways:
            appContainer.locationService.startLocationUpdates()
            guard let location = appContainer.locationService.currentLocation else { return }
            moveCamera(to: location.coordinate, distance: 3_600)
        @unknown default:
            break
        }
    }

    private func adjustZoom(factor: Double) {
        let next = min(max(cameraDistance * factor, Self.minCameraDistance), Self.maxCameraDistance)
        moveCamera(to: cameraCenter, distance: next, heading: cameraHeading, pitch: cameraPitch, duration: 0.22)
    }

    private func moveCamera(
        to coordinate: CLLocationCoordinate2D,
        distance: CLLocationDistance,
        heading: CLLocationDirection? = nil,
        pitch: CGFloat? = nil,
        duration: Double = 0.3
    ) {
        let resolvedHeading = heading ?? Self.defaultHeading
        let resolvedPitch = pitch ?? Self.defaultPitch
        let resolvedDistance = min(max(distance, Self.minCameraDistance), Self.maxCameraDistance)
        cameraCenter = coordinate
        cameraDistance = resolvedDistance
        cameraHeading = resolvedHeading
        cameraPitch = resolvedPitch
        withAnimation(.easeInOut(duration: duration)) {
            cameraPosition = .camera(
                MapCamera(
                    centerCoordinate: coordinate,
                    distance: resolvedDistance,
                    heading: resolvedHeading,
                    pitch: resolvedPitch
                )
            )
        }
    }

    private func resetNorth() {
        withAnimation(.easeInOut(duration: 0.6)) {
            cameraPosition = .camera(MapCamera(centerCoordinate: cameraCenter, distance: cameraDistance, heading: 0, pitch: cameraPitch))
        }
    }

    /// Same paper/ink pairs as the category stickers elsewhere, so a place type keeps its colour app-wide.
    private func swatch(for type: PlaceType) -> JourneyCategorySwatch {
        switch type {
        case .government, .legal, .banking: return JourneyCategoryPalette.sky
        case .healthcare, .emergency: return JourneyCategoryPalette.coral
        case .education: return JourneyCategoryPalette.lilac
        case .social, .community: return JourneyCategoryPalette.teal
        case .employment, .shopping: return JourneyCategoryPalette.sand
        case .housing, .transport: return JourneyCategoryPalette.lime
        }
    }

    private func icon(for place: Place) -> String {
        switch place.category {
        case .embassy: return "building.columns.fill"
        case .religiousCenter: return "bell.fill"
        case .refugeeCenter: return "person.text.rectangle.fill"
        case .communityCenter: return "person.3.fill"
        case .culturalCenter: return "music.note"
        case .communityCafe, .languageCafe: return "cup.and.saucer.fill"
        case .restaurant: return "fork.knife"
        case .groceryStore: return "basket.fill"
        case .foodAssistance, .foodBank: return "takeoutbag.and.cup.and.straw.fill"
        case .secondhandShop: return "tshirt.fill"
        case .languageSchool: return "character.bubble.fill"
        case .mentalHealth, .psychologist: return "heart.text.square.fill"
        case .legalAid: return "scale.3d"
        default: return icon(for: place.type)
        }
    }

    private func icon(for type: PlaceType) -> String {
        switch type {
        case .government: return "building.columns.fill"
        case .healthcare, .emergency: return "cross.fill"
        case .education: return "graduationcap.fill"
        case .housing: return "house.fill"
        case .employment: return "briefcase.fill"
        case .community, .social: return "person.2.fill"
        case .legal: return "checkmark.seal.fill"
        case .transport: return "tram.fill"
        case .banking: return "creditcard.fill"
        case .shopping: return "cart.fill"
        }
    }

    /// Ukrainian places name their category ("Українська кухня") — "Спільнота" says nothing about a restaurant.
    private func badgeTitle(for place: Place) -> String {
        place.isForUkrainians ? place.category.localizedName : typeTitle(for: place.type)
    }

    private func typeTitle(for type: PlaceType) -> String {
        switch type {
        case .government: return "map.type.government".localized
        case .healthcare: return "map.type.healthcare".localized
        case .education: return "map.type.education".localized
        case .employment: return "map.type.employment".localized
        case .community, .social: return "map.type.community".localized
        case .housing: return "map.type.housing".localized
        case .legal: return "journey.map.type.legal".localized
        case .transport: return "map.type.transport".localized
        case .banking: return "map.type.banking".localized
        case .shopping: return "map.type.shopping".localized
        case .emergency: return "map.type.emergency".localized
        }
    }

    private func openDirections(to place: Place) {
        let coordinate = place.coordinate.clLocationCoordinate
        let encodedName = place.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? place.name
        guard let url = URL(
            string: "http://maps.apple.com/?daddr=\(coordinate.latitude),\(coordinate.longitude)&q=\(encodedName)"
        ) else { return }
        openURL(url)
    }

    private func openDirections(to place: SwissDiscoveryPlace) {
        let encodedName = place.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? place.title
        guard let url = URL(
            string: "http://maps.apple.com/?daddr=\(place.latitude),\(place.longitude)&q=\(encodedName)"
        ) else { return }
        openURL(url)
    }

    private func calculateRoute(to place: Place) async {
        activeRoute = nil
        guard let userLocation = appContainer.locationService.currentLocation else { return }

        let destination = CLLocation(
            latitude: place.coordinate.latitude,
            longitude: place.coordinate.longitude
        )
        guard userLocation.distance(from: destination) <= 100_000 else { return }

        isCalculatingRoute = true
        defer { isCalculatingRoute = false }

        let request = MKDirections.Request()
        request.source = MKMapItem(location: userLocation, address: nil)
        request.destination = MKMapItem(location: destination, address: nil)
        request.transportType = .walking
        request.requestsAlternateRoutes = false

        do {
            let response = try await MKDirections(request: request).calculate()
            guard selectedPlace?.id == place.id else { return }
            activeRoute = response.routes.first
        } catch {
            activeRoute = nil
            AppLogger.location("Directions failed: \(error)", isError: true)
        }
    }

    private func distanceText(to place: Place) -> String? {
        guard let meters = appContainer.locationService.distance(to: place.coordinate.clLocationCoordinate),
              meters <= 300_000 else {
            return nil
        }
        if meters < 1_000 { return "journey.map.distance_meters".localized(with: Int(meters.rounded())) }
        return "journey.map.distance_km".localized(with: meters / 1_000)
    }

    private func locationLine(for place: Place) -> String {
        let city = place.address.city.trimmingCharacters(in: .whitespacesAndNewlines)
        // `canton` is a Swiss-only field; German and Austrian places carry their region in subdivisionCode.
        guard place.countryCode == "CH" else {
            let country = ResidenceCountry(rawValue: place.countryCode) ?? .germany
            let region = CountryCatalog.subdivisionName(country: country, code: place.subdivisionCode)
            if city.isEmpty { return region }
            return city == region ? city : "\(city) · \(region)"
        }
        return city.isEmpty ? place.canton.localizedName : "\(city) · \(place.canton.rawValue)"
    }

    /// Green when open, orange when closed, grey when the hours are simply unknown.
    private func statusColor(for place: Place) -> Color {
        if place.openingHours.isEmpty { return JourneyVisual.secondaryText.opacity(0.5) }
        return place.isOpen() ? JourneyVisual.accentStrong : Color.orange
    }

    private func todayHours(for place: Place) -> String {
        let weekday = Calendar.current.component(.weekday, from: Date())
        guard let hours = place.openingHours.first(where: { $0.weekday == weekday }) else {
            return "journey.map.hours_tbd".localized
        }
        if hours.isClosed { return "journey.map.closed_today".localized }
        let prefix = place.isOpen() ? "map.open".localized : "journey.map.today".localized
        return "\(prefix) · \(hours.openTime.formatted)–\(hours.closeTime.formatted)"
    }

    private func bookingURL(for place: Place) -> URL? {
        if let website = place.website, !website.isEmpty {
            if let url = URL(string: website), url.scheme != nil { return url }
            return URL(string: "https://\(website)")
        }
        if let phone = place.phoneNumber {
            return URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })")
        }
        if let email = place.email { return URL(string: "mailto:\(email)") }
        return nil
    }

    private func imageName(for place: Place) -> String {
        switch place.type {
        case .government, .legal, .banking: return "journey-place-government"
        case .healthcare, .emergency: return "journey-place-healthcare"
        case .education: return "journey-place-education"
        case .employment: return "journey-place-employment"
        case .community, .social, .shopping: return "journey-place-community"
        case .housing, .transport: return "journey-place-housing"
        }
    }
}

private struct JourneyMapPin: View {
    let icon: String
    var swatch: JourneyCategorySwatch = JourneyCategoryPalette.lime
    let isSelected: Bool
    var ukrainian = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var landed = false
    @State private var pulse = false

    private var size: CGFloat { isSelected ? 50 : 38 }

    /// A paper sticker on a short stem, like the category stickers across the app. The selected one
    /// grows, turns lime and sends out a soft pulse; Ukrainian places wear a blue-and-yellow ring.
    var body: some View {
        VStack(spacing: -3) {
            ZStack {
                if isSelected && !reduceMotion {
                    Circle()
                        .stroke(JourneyVisual.lime, lineWidth: 3)
                        .frame(width: size, height: size)
                        .scaleEffect(pulse ? 1.7 : 1)
                        .opacity(pulse ? 0 : 0.8)
                }
                RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
                    .fill(isSelected ? JourneyVisual.lime : swatch.fill)
                    .frame(width: size, height: size)
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
                            .stroke(.white, lineWidth: 3)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.34 + 3, style: .continuous)
                            .stroke(
                                ukrainian
                                    ? AnyShapeStyle(LinearGradient(colors: [Self.ukraineBlue, Self.ukraineYellow], startPoint: .top, endPoint: .bottom))
                                    : AnyShapeStyle(Color.black.opacity(0.08)),
                                lineWidth: ukrainian ? 2.5 : 1
                            )
                            .padding(-3)
                    )
                    .shadow(color: .black.opacity(isSelected ? 0.3 : 0.2), radius: isSelected ? 12 : 6, y: isSelected ? 6 : 3)
                Image(systemName: icon)
                    .font(.system(size: size * 0.4, weight: .bold))
                    .foregroundColor(isSelected ? .black : swatch.ink)
            }
            // Stem pointing at the exact spot.
            Triangle()
                .fill(.white)
                .frame(width: 12, height: 8)
                .shadow(color: .black.opacity(0.15), radius: 2, y: 2)
        }
        .offset(y: -(size / 2 + 4))
        .scaleEffect(landed || reduceMotion ? 1 : 0.3, anchor: .bottom)
        .opacity(landed || reduceMotion ? 1 : 0)
        .animation(.spring(response: 0.42, dampingFraction: 0.62), value: landed)
        .animation(.spring(response: 0.34, dampingFraction: 0.62), value: isSelected)
        .onAppear { landed = true }
        .onDisappear { landed = false }
        .onChange(of: isSelected, initial: true) { _, selected in
            pulse = false
            guard selected, !reduceMotion else { return }
            // One soft ring when a pin is picked; a ring that never stops reads as a glitch.
            withAnimation(.easeOut(duration: 1.1)) { pulse = true }
        }
    }

    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }

    static let ukraineBlue = Color(red: 0, green: 0.36, blue: 0.73)
    static let ukraineYellow = Color(red: 1, green: 0.84, blue: 0)
}

/// Filter chip with a small blue-and-yellow flag, so the Ukrainian layer is easy to spot in the row.
private struct UkrainianFilterChip: View {
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                VStack(spacing: 0) {
                    JourneyMapPin.ukraineBlue
                    JourneyMapPin.ukraineYellow
                }
                .frame(width: 16, height: 11)
                .clipShape(RoundedRectangle(cornerRadius: 2.5, style: .continuous))
                Text("map.filter.ukrainian".localized)
                    .lineLimit(1)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(isSelected ? .black : JourneyVisual.primaryText)
            .padding(.horizontal, 15)
            .frame(minHeight: Theme.Layout.minimumTouchTarget)
            .background(isSelected ? JourneyVisual.lime : JourneyVisual.softSurface)
            .background(.ultraThinMaterial.opacity(isSelected ? 0 : 0.72))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(isSelected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Festive season: Christmas markets and office hours

extension JourneyMapView {
    /// 1 December – 7 January, unless the festive look is off in Settings.
    private var isFestive: Bool { festiveDecor && FestiveSeason.isSeasonNow }

    private var showsOfficeHours: Bool {
        isFestive && selectedType == .government && !showsMarketsOnly
    }

    private var festiveCountry: ResidenceCountry {
        appContainer.userProfile?.country
            ?? ResidenceCountry(rawValue: APIClient.countryCode)
            ?? .switzerland
    }

    private var festiveCanton: Canton? {
        festiveCountry == .switzerland ? appContainer.userProfile?.canton : nil
    }

    /// Nearest first when the person is in the country; otherwise their canton's markets first.
    private var sortedMarkets: [EventListing] {
        let markets = festiveMarkets.all
        let coordinates = marketLocator.coordinates
        if let here = appContainer.locationService.currentLocation {
            var distances: [String: CLLocationDistance] = [:]
            for market in markets {
                guard let point = coordinates[market.id] else { continue }
                distances[market.id] = here.distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
            }
            if let nearest = distances.values.min(), nearest < 300_000 {
                return markets.sorted { lhs, rhs in
                    (distances[lhs.id] ?? .greatestFiniteMagnitude) < (distances[rhs.id] ?? .greatestFiniteMagnitude)
                }
            }
        }
        let canton = festiveCanton?.rawValue
        let local: [EventListing] = markets.filter { $0.canton == canton }
        let rest: [EventListing] = markets.filter { $0.canton != canton }
        return local + rest
    }

    private var locatedMarkets: [FestiveLocatedMarket] {
        let coordinates = marketLocator.coordinates
        return sortedMarkets.compactMap { event in
            coordinates[event.id].map { FestiveLocatedMarket(event: event, coordinate: $0) }
        }
    }

    private func applyMarketsFilter() {
        withAnimation(.easeInOut(duration: 0.24)) {
            showsMarketsOnly = true
            showsDiscoveryOnly = false
            ukrainianOnly = false
            selectedType = nil
            selectedPlace = nil
            selectedDiscoveryPlace = nil
            activeRoute = nil
        }
        showMarketCluster()
        Task {
            await festiveMarkets.load(countryCode: APIClient.countryCode)
            await marketLocator.locate(festiveMarkets.all)
            if selectedMarketID == nil { showMarketCluster() }
        }
    }

    /// Selects the first market and frames it with the other markets in the same town.
    private func showMarketCluster() {
        guard let first = sortedMarkets.first else { return }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            showsNearbyRail = true
        }
        selectedMarketID = first.id
        guard let origin = marketLocator.coordinates[first.id] else { return }
        let start = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
        let nearby: [CLLocationCoordinate2D] = locatedMarkets.map(\.coordinate).filter { point in
            start.distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude)) < 5_000
        }
        let latitudes = nearby.map(\.latitude), longitudes = nearby.map(\.longitude)
        guard let minLat = latitudes.min(), let maxLat = latitudes.max(),
              let minLon = longitudes.min(), let maxLon = longitudes.max() else { return }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = CLLocation(latitude: minLat, longitude: minLon).distance(from: CLLocation(latitude: maxLat, longitude: maxLon))
        // Wide enough, and a little south, so the whole cluster sits between the filter chips and the card.
        let framed = CLLocationCoordinate2D(latitude: center.latitude - (maxLat - minLat) * 0.3, longitude: center.longitude)
        moveCamera(to: framed, distance: max(4_500, span * 5.2), heading: 0, pitch: 30, duration: 0.42)
    }

    private func focus(onMarket event: EventListing) {
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            showsNearbyRail = true
        }
        selectedMarketID = event.id
        if let coordinate = marketLocator.coordinates[event.id] {
            moveCamera(to: coordinate, distance: 4_200)
        }
    }

    @MapContentBuilder
    private func marketAnnotation(_ market: FestiveLocatedMarket) -> some MapContent {
        Annotation(market.event.title, coordinate: market.coordinate) {
            Button {
                focus(onMarket: market.event)
            } label: {
                JourneyMapPin(
                    icon: "star.fill",
                    swatch: JourneyCategoryPalette.lime,
                    isSelected: selectedMarketID == market.id
                )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(market.event.title)
            .accessibilityIdentifier("journey.map.market.pin.\(market.id)")
        }
    }

    private var marketCarousel: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(sortedMarkets) { event in
                            marketCard(event)
                                .frame(width: geometry.size.width)
                                .id(event.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.viewAligned)
                .onChange(of: selectedMarketID) { _, id in
                    guard let id else { return }
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
        .frame(height: Self.mapCardHeight + 16)
    }

    private func marketCard(_ event: EventListing) -> some View {
        let saved = appContainer.savedItems.isEventSaved(event.id)
        let today = FestiveMarketText.todayHours(event)

        return HStack(alignment: .top, spacing: 14) {
            mapCardPhoto(badge: FestiveMarketText.until(event) ?? "festive.map.markets_filter".localized, badgeIcon: "star.fill") {
                JourneyRemoteImage(url: event.imageURL, fallbackAsset: EventCoverImage.fallbackName(for: event))
            }

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    mapCardTitle(event.title)
                    mapCardCircleButton(
                        icon: saved ? "bookmark.fill" : "bookmark",
                        active: saved,
                        label: "journey.map.save_place".localized
                    ) {
                        appContainer.savedItems.toggleEvent(event.id)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    mapMetaRow(FestiveMarketText.placeLine(event)) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    if let today {
                        mapMetaRow(today) {
                            Circle()
                                .fill(JourneyVisual.accentText)
                                .frame(width: 7, height: 7)
                        }
                    }
                }
                .padding(.top, 6)

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    mapCardPrimaryButton(title: "map.directions".localized, icon: "arrow.triangle.turn.up.right.diamond.fill") {
                        openDirections(toMarket: event)
                    }
                    mapCardCircleButton(icon: "arrow.up.right", size: 40, label: "festive.map.open_market".localized) {
                        presentedMarket = event
                    }
                }
            }
            .frame(height: Self.mapCardHeight)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
        .contentShape(Rectangle())
        .onTapGesture { focus(onMarket: event) }
        .accessibilityAction(named: "festive.map.open_market".localized) { presentedMarket = event }
        .accessibilityIdentifier("journey.map.market.card.\(event.id)")
    }

    private func openDirections(toMarket event: EventListing) {
        let name = event.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let destination: String
        if let point = marketLocator.coordinates[event.id] {
            destination = "\(point.latitude),\(point.longitude)"
        } else {
            let address = [event.address ?? event.venueName ?? "", event.city].filter { !$0.isEmpty }.joined(separator: ", ")
            destination = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        }
        guard let url = URL(string: "http://maps.apple.com/?daddr=\(destination)&q=\(name)") else { return }
        openURL(url)
    }
}
