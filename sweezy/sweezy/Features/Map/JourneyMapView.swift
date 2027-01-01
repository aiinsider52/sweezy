import CoreLocation
import MapKit
import SwiftUI

/// The map tab. Opens around the person, or around their canton when the position is unknown.
/// `JourneyMapCanvas` draws the map, `MapScreenModel` sorts and filters, this view decides what is shown.
struct JourneyMapView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var model = MapScreenModel()
    @StateObject private var festiveMarkets = FestiveMarketsModel.shared
    @StateObject private var marketLocator = FestiveMarketLocator()
    @ObservedObject private var subscription = SubscriptionManager.shared

    @State private var move: MapCameraMove?
    @State private var chosenID: String?
    /// The card of the row the person swiped to; its pin is highlighted.
    @State private var railID: String?
    @State private var panel: MapPanel = .rail
    @State private var isWheelOpen = false
    @State private var isRailHidden = false
    @State private var sheet: MapSheet?
    @State private var highlightPage: SwissDiscoveryPlace?
    @State private var businessPage: BusinessPageTarget?
    @State private var showsPaywall = false
    @State private var showsAdReason = false
    @State private var areaName = ""
    /// Another country than the profile's, chosen on the map only.
    @State private var browsed: ResidenceCountry?
    @State private var route: MKRoute?
    @State private var isRouting = false
    @State private var savedHighlights = Set<String>()
    @State private var bottomHeight: CGFloat = 0
    @State private var didStart = false
    /// The map jumps to the person once their position arrives, unless they moved it first.
    @State private var waitsForPerson = false
    @State private var framesWhenLoaded = false

    @AppStorage("map.start.seen") private var didSeeStart = false
    @AppStorage("map.layer.highlights") private var showsHighlights = true
    @AppStorage("map.layer.markets") private var showsMarkets = true
    @AppStorage("map.layer.winter") private var showsWinter = true
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @State private var onlyUkrainian = false

    private enum MapSheet: Identifiable {
        case search, cities, layers, suggest
        case place(Place)
        case market(EventListing)

        var id: String {
            switch self {
            case .search: return "search"
            case .cities: return "cities"
            case .layers: return "layers"
            case .suggest: return "suggest"
            case .place(let place): return place.id.uuidString
            case .market(let event): return event.id
            }
        }
    }

    // MARK: Body

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                canvas(safeArea: geometry.safeAreaInsets)
                if isWinter && !reduceMotion {
                    FestiveFlakes(moves: true)
                        .opacity(0.85)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                VStack(spacing: 0) {
                    topBar
                    if panel != .welcome && !isWheelOpen {
                        MapOfflineNote { sheet = .search }
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                    }
                    Spacer(minLength: 0).allowsHitTesting(false)
                }
                if isWheelOpen {
                    MapNeedWheel(needs: needs, stats: model.stats, need: model.need, onTurn: turn(to:), onClose: closeWheel)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 14)
                        .transition(.asymmetric(insertion: .identity, removal: .move(edge: .trailing).combined(with: .opacity)))
                }
                bottom
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bottomHeight = $0 }
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .background(JourneyVisual.pageBackground)
        .onAppear(perform: start)
        .onDisappear {
            model.stopFollowing()
            appContainer.locationService.stopLocationUpdates()
        }
        .onChange(of: appContainer.locationService.authorizationStatus) { _, status in permissionChanged(status) }
        .onChange(of: appContainer.locationService.currentLocation) { _, location in personMoved(location) }
        .onChange(of: appContainer.userProfile?.country) { _, _ in show(country: nil) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshHours() } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(180), tolerance: .seconds(30))
                if !Task.isCancelled, UIApplication.shared.applicationState == .active { model.refreshHours() }
            }
        }
        .onChange(of: model.cities) { _, _ in placesArrived() }
        .onChange(of: layers) { _, value in
            model.setLayers(onlyUkrainian: value.ukrainian, highlights: value.highlights, markets: value.markets)
        }
        .onChange(of: marketLocator.coordinates.count) { _, _ in updateMarkets() }
        .task(id: mapCountry) { await loadMarkets() }
        .task(id: chosenID) { await findRoute() }
        .sheet(item: $sheet) { sheetContent($0) }
        .fullScreenCover(isPresented: $showsPaywall) { SubscriptionView(source: .discovery) }
        .fullScreenCover(item: $businessPage) { target in
            BusinessPageView(businessID: target.id)
                .environmentObject(appContainer)
                .environmentObject(lockManager)
                .environmentObject(sessionManager)
        }
        .fullScreenCover(item: $highlightPage) { place in
            NavigationStack {
                SwissDiscoveryDetailView(place: place, isSaved: savedHighlights.contains(place.id)) { toggleHighlight(place) }
            }
        }
        .alert("map.ad.why".localized, isPresented: $showsAdReason) {
            Button("common.done".localized, role: .cancel) {}
        } message: {
            Text("business.sponsored.explainer".localized)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.screen")
    }

    private func canvas(safeArea: EdgeInsets) -> some View {
        JourneyMapCanvas(
            pins: model.pins,
            chosenID: chosenID ?? railID,
            showsNames: model.isFiltered && (1...4).contains(currentStat.nearby),
            showsPerson: appContainer.locationService.isLocationEnabled,
            isWinter: isWinter,
            route: route?.polyline,
            move: move,
            covered: UIEdgeInsets(
                top: safeArea.top + 62,
                left: 0,
                bottom: safeArea.bottom + (isWheelOpen ? 76 : bottomHeight),
                right: isWheelOpen ? 126 : 0
            ),
            onChoose: choose(id:),
            onTapEmpty: tapEmpty,
            onSettle: settled(on:)
        )
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            LinearGradient(colors: [JourneyVisual.pageBackground.opacity(0.82), JourneyVisual.pageBackground.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: safeArea.top + 34)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { sheet = .cities } label: {
                HStack(spacing: 7) {
                    Text(areaName).lineLimit(1).contentTransition(.opacity)
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                }
                .font(.system(size: 16, weight: .heavy))
                .foregroundStyle(JourneyVisual.primaryText)
                .padding(.horizontal, 17)
                .frame(height: 46)
                .modifier(MapFloating())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
            .accessibilityHint("map.city.title".localized)
            .accessibilityIdentifier("map.area")

            Spacer(minLength: 8)

            Button { sheet = .layers } label: {
                Image(systemName: isWinter ? "snowflake" : "square.3.layers.3d")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .frame(width: 46, height: 46)
                    .modifier(MapFloating())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
            .accessibilityLabel("map.layers".localized)
            .accessibilityIdentifier("map.layers")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .opacity(panel == .welcome ? 0 : 1)
        .allowsHitTesting(panel != .welcome)
        .accessibilityHidden(panel == .welcome)
    }

    // MARK: Bottom

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !isWheelOpen { bottomPanel }
            if chosenID == nil && panel != .welcome { dock.padding(.horizontal, 16) }
        }
        .padding(.bottom, 10)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: chosenID)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: panel)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: isRailHidden)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.86), value: isWheelOpen)
    }

    @ViewBuilder private var bottomPanel: some View {
        let slide: AnyTransition = .move(edge: .bottom).combined(with: .opacity)
        if let item = model.item(chosenID) {
            MapOpenCard(item: item, distance: model.distance(to: item.coordinate).map(MapWords.distance), travel: travelText,
                        isRouting: isRouting, isSaved: isSaved(item), actions: actions(for: item))
                .padding(.horizontal, 16)
                .transition(slide)
                .id(item.id)
        } else {
            switch panel {
            case .welcome:
                MapWelcomePanel(onShowNearby: whereAmI, onChooseCity: {
                    didSeeStart = true
                    panel = .region
                    sheet = .cities
                })
                .padding(.horizontal, 16)
                .transition(slide)
            case .rail:
                if !isRailHidden { rail.transition(slide) }
            case .region:
                MapRegionPanel(title: homeRegion == nil ? "map.region.choose".localized : "map.region.title.\(mapCountry.rawValue.lowercased())".localized,
                               text: (homeRegion == nil ? "map.region.text.whole" : "map.region.text").localized,
                               cities: regionCities, onCity: show(city:), onMore: { sheet = .cities })
                    .padding(.horizontal, 16)
                    .transition(slide)
            case .abroad(let code):
                let there = code.flatMap(ResidenceCountry.init(rawValue:))
                MapAbroadPanel(personCountry: there, mapCountry: mapCountry, nearest: nearestText,
                               onShowThere: { show(country: there, nearPerson: true) }, onStay: stayHere)
                    .padding(.horizontal, 16)
                    .transition(slide)
            case .locationOff:
                MapLocationOffPanel(onSettings: { appContainer.locationService.openAppSettings() }, onLater: { panel = .rail })
                    .padding(.horizontal, 16)
                    .transition(slide)
            }
        }
    }

    @ViewBuilder private var rail: some View {
        let items = model.rail
        let showsOffices = isFestive && model.need == .office && mapCountry == homeCountry
        if items.isEmpty && !showsOffices {
            MapPanelCard {
                HStack(spacing: 13) {
                    SweezyCompanion(pose: .guide, size: 62)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("journey.map.nothing_found".localized).font(.system(size: 17, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                        Text("journey.map.change_search_or_category".localized).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 16)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    if showsOffices {
                        MapOfficeHolidayCard(country: homeCountry, canton: homeCountry == .switzerland ? appContainer.userProfile?.canton : nil)
                            .containerRelativeFrame(.horizontal) { width, _ in min(width - 76, 350) }
                    }
                    ForEach(items) { item in
                        MapRailCard(item: item, distance: model.distance(to: item.coordinate).map(MapWords.distance), isSaved: isSaved(item), actions: actions(for: item))
                            .containerRelativeFrame(.horizontal) { width, _ in min(width - 76, 350) }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $railID)
            .scrollClipDisabled()
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .frame(height: MapRailCard.height)
            // A new row starts at its first card.
            .id(items.first?.id ?? "offices")
            .onChange(of: railID) { _, id in
                guard chosenID == nil, let item = model.item(id) else { return }
                move = MapCameraMove(goal: .reveal(item.coordinate))
            }
            .accessibilityIdentifier("map.rail")
        }
    }

    private var dock: some View {
        HStack(spacing: 8) {
            if !isWheelOpen {
                HStack(spacing: 0) {
                    Button { sheet = .search } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .bold)).foregroundStyle(JourneyVisual.primaryText)
                            Text(dockText)
                                .font(.system(size: 16, weight: model.isFiltered ? .bold : .medium))
                                .foregroundStyle(model.isFiltered ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 17)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("map.search.prompt".localized)
                    .accessibilityIdentifier("map.search")

                    if model.isFiltered {
                        Button(action: clearFilter) {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .heavy))
                                .foregroundStyle(JourneyVisual.secondaryText)
                                .frame(width: 34, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("map.filter.clear".localized)
                        .accessibilityIdentifier("map.filter.clear")
                    }

                    Button(action: openWheel) {
                        Image(systemName: model.need == .all ? "line.3.horizontal.decrease" : model.need.symbol)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 42, height: 42)
                            .background(JourneyVisual.lime, in: Circle())
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .light))
                    .padding(.trailing, 5)
                    .accessibilityLabel("map.filter".localized)
                    .accessibilityValue(model.need.title)
                    .accessibilityIdentifier("map.filter")
                }
                .frame(height: 52)
                .modifier(MapFloating())
                .transition(.opacity)
            }

            Button(action: whereAmI) {
                HStack(spacing: 7) {
                    Image(systemName: canLocate ? "location.fill" : "location.slash.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(canLocate ? JourneyVisual.lime : .white)
                    Text("map.where_am_i".localized)
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 17)
                .frame(height: 52)
                .background(Color(MapPinArt.ink), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .medium))
            .accessibilityHint("journey.map.location_hint".localized)
            .accessibilityIdentifier("map.where_am_i")

            if isWheelOpen { Spacer(minLength: 0) }
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetContent(_ kind: MapSheet) -> some View {
        switch kind {
        case .search:
            MapSearchSheet(model: model) { item in
                sheet = nil
                choose(id: item.id)
            } onAdd: { sheet = .suggest }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .onDisappear { if !model.query.isEmpty && chosenID == nil { frameResults() } }
        case .cities:
            MapCitySheet(model: model, country: mapCountry, onCountry: { show(country: $0) }) { city in
                sheet = nil
                show(city: city)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        case .layers:
            MapLayersPanel(rows: layerRows, onClose: { sheet = nil }, onAdd: { sheet = .suggest })
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        case .suggest:
            SuggestPlaceView()
                .environment(\.locale, appContainer.currentLocale)
                .environmentObject(appContainer)
                .environmentObject(lockManager)
                .environmentObject(sessionManager)
        case .place(let place):
            PlaceDetailView(place: place, distance: model.distance(to: place.coordinate.clLocationCoordinate).map(MapWords.distance), travel: chosenID == place.id.uuidString ? travelText : nil)
                .environmentObject(appContainer)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        case .market(let event):
            EventDetailView(eventId: event.id, initialEvent: event)
                .presentationDetents([.large])
        }
    }

    private var layerRows: [MapLayersPanel.Row] {
        var rows: [MapLayersPanel.Row] = []
        if isFestive {
            rows.append(.init(id: "map.layer.winter", icon: "snowflake", swatch: JourneyCategoryPalette.sky, title: "map.layer.winter".localized, text: "map.layer.winter.text".localized, isOn: $showsWinter))
            if model.marketCount > 0 {
                rows.append(.init(id: "journey.map.markets.filter", icon: "star.fill", swatch: JourneyCategoryPalette.lime, title: "festive.map.markets_filter".localized,
                                  text: MapWords.places(model.marketCount), isOn: $showsMarkets, focus: { focusOn(.markets) }))
            }
        }
        rows.append(.init(id: "journey.map.ukrainian.filter", icon: "heart", swatch: JourneyCategoryPalette.teal, title: "map.filter.ukrainian.title".localized, text: "map.layer.ukrainian.text".localized, isOn: $onlyUkrainian))
        if mapCountry == .switzerland {
            rows.append(.init(id: "journey.map.discovery.filter", icon: "mountain.2", swatch: JourneyCategoryPalette.lime, title: "swiss.discovery.map_title".localized,
                              text: "swiss.discovery.map_subtitle".localized, isOn: $showsHighlights, focus: { focusOn(.highlights) }))
        }
        return rows
    }

    // MARK: Derived state

    private struct Layers: Equatable {
        var ukrainian: Bool
        var highlights: Bool
        var markets: Bool
    }

    private var layers: Layers { Layers(ukrainian: onlyUkrainian, highlights: showsHighlights, markets: showsMarkets && isFestive) }
    /// 1 December – 7 January, unless the festive look is off in Settings.
    private var isFestive: Bool { festiveDecor && FestiveSeason.isSeasonNow }
    private var isWinter: Bool { isFestive && showsWinter }
    private var homeCountry: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }
    private var mapCountry: ResidenceCountry { browsed ?? homeCountry }
    private var homeRegion: String? { browsed == nil ? appContainer.userProfile?.administrativeAreaCode : nil }
    private var canLocate: Bool {
        switch appContainer.locationService.authorizationStatus {
        case .denied, .restricted: return false
        default: return true
        }
    }
    private var currentStat: MapNeedStat { model.stats[model.need] ?? MapNeedStat() }
    /// Needs nothing answers are left out, so the wheel never stops on an empty map.
    private var needs: [MapNeed] { MapNeed.allCases.filter { $0 == .all || $0 == model.need || (model.stats[$0]?.total ?? 0) > 0 } }

    private var regionCities: [MapCity] {
        let local = model.cities(inRegion: homeRegion)
        return local.isEmpty ? model.cities : local
    }

    private var dockText: String {
        switch model.focus {
        case .highlights: return "swiss.discovery.map_title".localized
        case .markets: return "festive.map.markets_filter".localized
        case nil: break
        }
        if !model.query.isEmpty { return "«\(model.query)»" }
        if model.need != .all { return model.need.title }
        return onlyUkrainian ? "map.filter.ukrainian.short".localized : "map.search".localized
    }

    private var nearestText: String? {
        guard let here = appContainer.locationService.currentLocation?.coordinate, let nearest = model.nearestPlace(to: here) else { return nil }
        return MapWords.distance(nearest.metres)
    }

    private var travelText: String? {
        guard let route else { return nil }
        let minutes = max(1, Int((route.expectedTravelTime / 60).rounded()))
        return (route.transportType == .walking ? "map.minutes_walk" : "map.minutes_drive").localized(with: minutes)
    }

    // MARK: Start

    private func start() {
        savedHighlights = SwissDiscoveryProgressStore.savedPlaceIDs()
        followPlaces()
        let location = appContainer.locationService
        location.refreshAuthorization()
        if didStart {
            model.setLayers(onlyUkrainian: onlyUkrainian, highlights: showsHighlights, markets: showsMarkets && isFestive)
            model.refreshHours()
            location.startLocationUpdates()
            applyRequests()
            return
        }
        didStart = true
        if appContainer.contentService.places.isEmpty {
            Task { await appContainer.contentService.refreshContent() }
        }
        let places = appContainer.contentService.places
        var hasPlaces = false
        model.collect {
            model.setLayers(onlyUkrainian: onlyUkrainian, highlights: showsHighlights, markets: showsMarkets && isFestive)
            hasPlaces = model.showKept(places, country: mapCountry.rawValue)
            updateMarkets()
            showRegion(animated: false)
        }
        if !hasPlaces, !places.isEmpty {
            Task {
                await model.load(places, country: mapCountry.rawValue)
                // Still the opening of the map: the towns of the region are framed without a second flight.
                if panel == .region || panel == .welcome { showRegion(animated: false) }
            }
        }

        switch location.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            waitsForPerson = true
            location.startLocationUpdates()
            personMoved(location.currentLocation)
        case .notDetermined:
            panel = didSeeStart || FeatureOnboardingManager.skipsIntros ? .region : .welcome
        default:
            panel = .region
        }
        applyRequests()
    }

    /// Requests from other screens: a city card, a guide that sends to "offices nearby".
    private func applyRequests() {
        if let target = MapFocusRouter.pending {
            MapFocusRouter.pending = nil
            waitsForPerson = false
            panel = .rail
            show(around: .init(latitude: target.latitude, longitude: target.longitude), radius: max(1_200, target.spanDelta * 27_000))
        }
        if let type = MapDeepLinkRouter.pendingFilter {
            MapDeepLinkRouter.pendingFilter = nil
            onlyUkrainian = false
            panel = .rail
            model.setNeed(MapNeed(type: type))
            framesWhenLoaded = model.found == 0
            if !framesWhenLoaded { frameResults() }
        }
    }

    private func followPlaces() {
        guard browsed == nil else { return }
        model.follow(appContainer.contentService.placesPublisher) { APIClient.countryCode }
    }

    /// The catalogue came in after the map was already on screen.
    private func placesArrived() {
        if framesWhenLoaded, model.found > 0 {
            framesWhenLoaded = false
            frameResults()
        } else if panel == .region || panel == .welcome {
            showRegion(animated: true)
        } else if waitsForPerson {
            personMoved(appContainer.locationService.currentLocation)
        } else if panel == .rail && chosenID == nil {
            nameArea(at: model.anchor, height: nil)
        }
    }

    private func refreshHours() {
        guard didStart else { return }
        model.refreshHours()
        appContainer.locationService.refreshAuthorization()
    }

    // MARK: Position

    private func permissionChanged(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
            didSeeStart = true
            waitsForPerson = true
            if panel != .rail { panel = .rail }
            appContainer.locationService.startLocationUpdates()
        case .denied, .restricted:
            didSeeStart = true
            model.setPerson(nil)
            if waitsForPerson || panel == .welcome {
                waitsForPerson = false
                panel = .region
                showRegion(animated: true)
            }
        default:
            break
        }
    }

    private func personMoved(_ location: CLLocation?) {
        guard let location else { return }
        model.setPerson(location.coordinate)
        guard waitsForPerson, !model.cities.isEmpty else { return }
        waitsForPerson = false
        Task { await settle(around: location) }
    }

    /// Shows the surroundings at once, then checks whether they are in the country on the map.
    private func settle(around location: CLLocation) async {
        let here = location.coordinate
        let nearest = model.nearestPlace(to: here)
        if let nearest, nearest.metres < 60_000 {
            panel = .rail
            showNeighbourhood(of: here)
        }
        let shown = mapCountry
        let code = await MapCountryFinder.country(at: location)
        // They may have opened a place or picked another country while the answer was on its way.
        guard chosenID == nil, mapCountry == shown else { return }
        if browsed != nil, code == homeCountry.rawValue {
            show(country: nil, nearPerson: true)
            return
        }
        switch MapStart.resolve(hasPosition: true, personCountry: code, mapCountry: mapCountry.rawValue, nearest: nearest?.metres, hasRegion: homeRegion != nil) {
        case .abroad(let there):
            panel = .abroad(personCountry: there)
            if let nearest, nearest.metres < 60_000 {
                move = MapCameraMove(goal: .fit([here, nearest.item.coordinate], minimumRadius: 1_500))
                areaName = mapCountry.name
            } else {
                showRegion(animated: true)
            }
        default:
            // Far from every place, but in the right country: still show where the person is.
            if (nearest?.metres ?? 0) >= 60_000 {
                panel = .rail
                showNeighbourhood(of: here)
            }
        }
    }

    private func whereAmI() {
        if isWheelOpen { closeWheel() }
        chosenID = nil
        didSeeStart = true
        let location = appContainer.locationService
        switch location.authorizationStatus {
        case .notDetermined:
            waitsForPerson = true
            location.requestLocationPermission()
        case .denied, .restricted:
            isRailHidden = false
            panel = .locationOff
        default:
            waitsForPerson = true
            location.startLocationUpdates()
            personMoved(location.currentLocation)
        }
    }

    private func stayHere() {
        panel = .rail
        showRegion(animated: true)
    }

    // MARK: Moving the map

    private func show(around point: CLLocationCoordinate2D, radius: CLLocationDistance, animated: Bool = true) {
        move = MapCameraMove(goal: .around(point, radius: radius), animated: animated)
        model.setAnchor(point)
        nameArea(at: point, height: radius * 2)
    }

    /// Close enough to see streets, far enough to see at least three places.
    private func showNeighbourhood(of point: CLLocationCoordinate2D) {
        model.setAnchor(point)
        let distances = model.closest(3, to: point).map { MapScreenModel.metres(point, $0.coordinate) }
        let radius = min(max((distances.last ?? 0) * 1.15, 1_100), 45_000)
        show(around: point, radius: radius)
    }

    /// The canton or the Land from the profile, or the whole country when there is none.
    private func showRegion(animated: Bool) {
        let code = mapCountry.rawValue
        guard let homeRegion, let main = MapRegions.mainCity(country: code, region: homeRegion) else {
            showWholeCountry(animated: animated)
            return
        }
        let centers = model.cities(inRegion: homeRegion).prefix(6).map(\.center)
        move = MapCameraMove(goal: .fit([main.center] + centers, minimumRadius: main.radius), animated: animated)
        model.setAnchor(main.center)
        areaName = MapRegions.regionName(country: mapCountry, code: homeRegion)
    }

    private func showWholeCountry(animated: Bool) {
        let code = mapCountry.rawValue
        move = MapCameraMove(goal: .fit(MapRegions.corners(of: code), minimumRadius: 1_000), animated: animated)
        model.setAnchor(MapRegions.country(code).center)
        areaName = mapCountry.name
    }

    private func show(city: MapCity) {
        waitsForPerson = false
        didSeeStart = true
        chosenID = nil
        isRailHidden = false
        panel = .rail
        let around = model.closest(8, to: city.center).filter { MapScreenModel.metres(city.center, $0.coordinate) < 6_000 }.map(\.coordinate)
        move = MapCameraMove(goal: .fit([city.center] + around, minimumRadius: 1_400))
        model.setAnchor(city.center)
        areaName = city.name
    }

    /// `nil` returns to the country of the profile.
    private func show(country: ResidenceCountry?, nearPerson: Bool = false) {
        let target = country == homeCountry ? nil : country
        chosenID = nil
        model.setFocus(nil)
        browsed = target
        if nearPerson { waitsForPerson = true } else { panel = panel == .welcome ? .welcome : .rail }
        guard let target else {
            followPlaces()
            Task {
                await model.load(appContainer.contentService.places, country: homeCountry.rawValue)
                if browsed == nil { afterCountryChange(nearPerson: nearPerson) }
            }
            return
        }
        model.stopFollowing()
        Task {
            var isFirst = true
            for await places in appContainer.contentService.places(inCountry: target.rawValue) {
                guard browsed == target else { return }
                await model.load(places, country: target.rawValue)
                guard browsed == target else { return }
                if isFirst { afterCountryChange(nearPerson: nearPerson) }
                isFirst = false
            }
        }
    }

    private func afterCountryChange(nearPerson: Bool) {
        if nearPerson {
            panel = .rail
            personMoved(appContainer.locationService.currentLocation)
        } else {
            showRegion(animated: true)
        }
    }

    /// The person let go of the map. The row then lists what is closest to them, or to the middle of the map.
    private func settled(on rect: MKMapRect) {
        waitsForPerson = false
        let middle = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
        let height = rect.height / MKMapPointsPerMeterAtLatitude(middle.latitude)
        nameArea(at: middle, height: height)
        if panel == .region || panel == .locationOff { panel = .rail }
        guard model.focus == nil, chosenID == nil else { return }
        let person = model.person.flatMap { rect.contains(MKMapPoint($0)) ? $0 : nil }
        let anchor = person ?? middle
        if MapScreenModel.metres(anchor, model.anchor) > max(120, height * 0.06) {
            railID = nil
            model.setAnchor(anchor)
        }
    }

    private func nameArea(at point: CLLocationCoordinate2D, height: CLLocationDistance?) {
        let height = height ?? 5_000
        if height > 150_000 {
            areaName = mapCountry.name
        } else if height < 30_000, let city = model.nearestCity(to: point) {
            areaName = city.name
        } else if let nearest = model.nearestPlace(to: point), nearest.metres < 40_000, let code = nearest.item.place?.subdivisionCode, !code.isEmpty {
            areaName = MapRegions.regionName(country: mapCountry, code: code)
        } else {
            areaName = mapCountry.name
        }
    }

    // MARK: Filter

    private func openWheel() {
        model.setFocus(nil)
        chosenID = nil
        railID = nil
        isRailHidden = false
        panel = .rail
        isWheelOpen = true
    }

    private func closeWheel() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86)) { isWheelOpen = false }
        // The cards come back first, or the closest places would end up under them.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if !isWheelOpen, chosenID == nil { frameResults() }
        }
    }

    private func turn(to need: MapNeed) {
        railID = nil
        model.setNeed(need)
        frameResults()
    }

    private func clearFilter() {
        railID = nil
        onlyUkrainian = false
        model.setQuery("")
        model.setNeed(.all)
        frameResults()
    }

    private func focusOn(_ focus: MapScreenModel.Focus) {
        sheet = nil
        chosenID = nil
        railID = nil
        isRailHidden = false
        panel = .rail
        if focus == .markets { showsMarkets = true } else { showsHighlights = true }
        model.setFocus(focus)
        switch focus {
        case .highlights:
            showWholeCountry(animated: true)
        case .markets:
            frameResults(count: 6)
        }
    }

    /// Moves so that the closest answers are on screen, with the person when they are near.
    private func frameResults(count: Int = 4) {
        // The person when they are on screen, otherwise the town they are looking at.
        let origin = model.anchor
        guard model.isFiltered else {
            showNeighbourhood(of: origin)
            return
        }
        let closest = model.closest(count, to: origin)
        guard let first = closest.first else { return }
        let nearest = MapScreenModel.metres(origin, first.coordinate)
        let reach = max(nearest * 2.5, 6_000)
        var points = closest.map(\.coordinate).filter { MapScreenModel.metres(origin, $0) <= reach }
        if let person = model.person, MapScreenModel.metres(origin, person) < 6_000 { points.append(person) }
        move = MapCameraMove(goal: .fit(points, minimumRadius: 1_100))
        nameArea(at: nearest < 15_000 ? origin : first.coordinate, height: nearest > 30_000 ? nearest * 2 : nil)
    }

    // MARK: Choosing

    private func choose(id: String) {
        guard let item = model.item(id) else { return }
        if isWheelOpen { isWheelOpen = false }
        railID = nil
        chosenID = id
        let point = item.coordinate
        if MapScreenModel.metres(point, model.anchor) > 20_000 { nameArea(at: point, height: nil) }
        // The card has to be on screen first, or the pin would end up under it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard chosenID == id else { return }
            move = MapCameraMove(goal: .reveal(point))
        }
    }

    private func tapEmpty() {
        if isWheelOpen {
            closeWheel()
        } else if chosenID != nil {
            chosenID = nil
        } else if panel == .rail {
            railID = nil
            isRailHidden.toggle()
        }
    }

    private func actions(for item: MapItem) -> MapCardActions {
        var actions = MapCardActions()
        actions.open = { open(item) }
        actions.route = { openDirections(to: item) }
        actions.save = { toggleSaved(item) }
        actions.close = { chosenID = nil }
        actions.why = { showsAdReason = true }
        if let phone = item.place?.phoneNumber, let url = URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })") {
            actions.call = { openURL(url) }
        }
        return actions
    }

    private func open(_ item: MapItem) {
        switch item.content {
        case .place(let place):
            if let business = place.businessID { businessPage = BusinessPageTarget(id: business) } else { sheet = .place(place) }
        case .highlight(let place): highlightPage = place
        case .market(let event): sheet = .market(event)
        }
    }

    private func isSaved(_ item: MapItem) -> Bool {
        switch item.content {
        case .place(let place): return appContainer.savedItems.isPlaceSaved(place.id)
        case .highlight(let place): return savedHighlights.contains(place.id)
        case .market(let event): return appContainer.savedItems.isEventSaved(event.id)
        }
    }

    private func toggleSaved(_ item: MapItem) {
        switch item.content {
        case .place(let place): appContainer.savedItems.togglePlace(place.id)
        case .highlight(let place): toggleHighlight(place)
        case .market(let event): appContainer.savedItems.toggleEvent(event)
        }
    }

    private func toggleHighlight(_ place: SwissDiscoveryPlace) {
        if savedHighlights.contains(place.id) {
            savedHighlights.remove(place.id)
        } else {
            // Same limit as the Discovery screen, so the map is not a way around it.
            guard subscription.hasFreeExtras || savedHighlights.count < SwissDiscoveryProgressStore.freeSavedLimit else {
                showsPaywall = true
                return
            }
            savedHighlights.insert(place.id)
        }
        SwissDiscoveryProgressStore.save(savedHighlights)
    }

    private func openDirections(to item: MapItem) {
        guard let url = MapDirections.url(to: item.coordinate, name: item.title) else { return }
        openURL(url)
    }

    /// The way to the chosen place, drawn on the map with the time it takes.
    private func findRoute() async {
        route = nil
        isRouting = false
        guard let item = model.item(chosenID), let here = appContainer.locationService.currentLocation else { return }
        let metres = MapScreenModel.metres(here.coordinate, item.coordinate)
        guard metres > 60, metres <= 100_000 else { return }
        isRouting = true
        defer { isRouting = false }
        let request = MKDirections.Request()
        request.source = MKMapItem(location: here, address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: item.coordinate.latitude, longitude: item.coordinate.longitude), address: nil)
        request.transportType = metres < 4_000 ? .walking : .automobile
        guard let found = try? await MKDirections(request: request).calculate().routes.first, !Task.isCancelled else { return }
        route = found
    }

    // MARK: Christmas markets

    private func loadMarkets() async {
        guard isFestive, browsed == nil else {
            updateMarkets()
            return
        }
        await festiveMarkets.load(countryCode: APIClient.countryCode)
        updateMarkets()
        await marketLocator.locate(festiveMarkets.all)
        updateMarkets()
    }

    private func updateMarkets() {
        guard isFestive, browsed == nil else {
            model.setMarkets([])
            return
        }
        model.setMarkets(festiveMarkets.all.compactMap { event in marketLocator.coordinates[event.id].map { (event, $0) } })
    }
}

/// White capsule or circle floating over the map.
struct MapFloating: ViewModifier {
    func body(content: Content) -> some View {
        content.mapSurface(Capsule(), shadow: 0.13, radius: 10, y: 4)
    }
}

enum MapDirections {
    static func url(to point: CLLocationCoordinate2D, name: String) -> URL? {
        var parts = URLComponents(string: "https://maps.apple.com/")
        parts?.queryItems = [
            URLQueryItem(name: "daddr", value: "\(point.latitude),\(point.longitude)"),
            URLQueryItem(name: "q", value: name)
        ]
        return parts?.url
    }
}

/// Which country the person stands in. Asked once per spot; without a network the answer is "unknown".
enum MapCountryFinder {
    @MainActor private static var last: (location: CLLocation, code: String)?

    @MainActor
    static func country(at location: CLLocation) async -> String? {
        if let last, last.location.distance(from: location) < 500 { return last.code }
        let geocoder = CLGeocoder()
        let limit = Task {
            try await Task.sleep(for: .seconds(4))
            geocoder.cancelGeocode()
        }
        defer { limit.cancel() }
        let code = try? await geocoder.reverseGeocodeLocation(location).first?.isoCountryCode
        if let code { last = (location, code) }
        return code
    }
}
