import Combine
import CoreLocation
import MapKit
import SwiftUI

/// Anything the map can show, with everything needed for a pin worked out once.
struct MapItem: Identifiable, Equatable {
    enum Content {
        case place(Place)
        case highlight(SwissDiscoveryPlace)
        case market(EventListing)
    }

    let id: String
    let content: Content
    let coordinate: CLLocationCoordinate2D
    let title: String
    let need: MapNeed
    /// Name, address and kind without accents, for search.
    let searchText: String
    let isUkrainian: Bool
    var openState: PlaceOpenState = .unknown

    static func == (lhs: MapItem, rhs: MapItem) -> Bool { lhs.id == rhs.id && lhs.openState == rhs.openState && lhs.title == rhs.title && lhs.place == rhs.place }

    init(place: Place, now: Date) {
        id = place.id.uuidString
        content = .place(place)
        coordinate = place.coordinate.clLocationCoordinate
        title = place.name
        need = place.mapNeed
        isUkrainian = place.isForUkrainians
        searchText = Self.plain([place.name, place.address.street, place.address.postalCode, place.address.city,
                                 MapRegions.cityName(place.address.city), place.category.localizedName].joined(separator: " "))
        openState = place.openState(at: now, holiday: place.holidayName(on:))
    }

    init(highlight: SwissDiscoveryPlace) {
        id = "highlight-\(highlight.id)"
        content = .highlight(highlight)
        coordinate = highlight.coordinate
        title = highlight.title
        need = .walk
        isUkrainian = false
        searchText = Self.plain("\(highlight.title) \(highlight.region) \(highlight.summary)")
    }

    init(market: EventListing, coordinate: CLLocationCoordinate2D) {
        id = "market-\(market.id)"
        content = .market(market)
        self.coordinate = coordinate
        // "Polarzauber — Christmas market at the station": the name is enough on a pin and a small card.
        title = market.title.components(separatedBy: " — ").first ?? market.title
        need = .walk
        isUkrainian = false
        searchText = Self.plain("\(market.title) \(market.city)")
    }

    var place: Place? {
        if case .place(let place) = content { return place }
        return nil
    }

    var pin: MapPin {
        switch content {
        case .place(let place):
            let style = MapPinStyle(symbol: place.mapSymbol, swatch: place.mapSwatch, kind: place.businessID == nil ? .verified : .business,
                                    isClosed: openState.isClosed, isUkrainian: place.isForUkrainians)
            return MapPin(id: id, coordinate: coordinate, title: title, style: style, isSponsored: place.isSponsored)
        case .highlight:
            return MapPin(id: id, coordinate: coordinate, title: title, style: MapPinStyle(symbol: "mountain.2", swatch: JourneyCategoryPalette.lime, kind: .highlight))
        case .market:
            return MapPin(id: id, coordinate: coordinate, title: title, style: MapPinStyle(symbol: "star.fill", swatch: JourneyCategoryPalette.lime, kind: .market))
        }
    }

    static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// How many places answer a need nearby, and how far the closest one is when none does.
struct MapNeedStat: Equatable {
    var nearby = 0
    var total = 0
    var nearest: CLLocationDistance?
}

struct MapCity: Identifiable, Equatable {
    let official: String
    let count: Int
    let center: CLLocationCoordinate2D
    var id: String { official }
    var name: String { MapRegions.cityName(official) }

    static func == (lhs: MapCity, rhs: MapCity) -> Bool { lhs.official == rhs.official && lhs.count == rhs.count }
}

/// Everything worked out from one list of places. For a whole country this takes long enough to be felt when the map
/// opens, so it is made away from the main thread and used again on the next visit.
struct MapCatalogue {
    let source: [Place]
    let country: String
    let language: AppLanguage
    let madeAt: Date
    let places: [MapItem]
    let highlights: [MapItem]
    let cities: [MapCity]

    init(_ source: [Place], country: String, now: Date = Date()) {
        self.source = source
        self.country = country
        language = .current
        madeAt = now
        places = source
            .filter { $0.countryCode == country && ($0.coordinate.latitude != 0 || $0.coordinate.longitude != 0) }
            .map { MapItem(place: $0, now: now) }
        highlights = country == "CH" ? SwissDiscoveryCatalog.places.map(MapItem.init(highlight:)) : []
        cities = Self.cities(of: places)
    }

    func isMade(from source: [Place], country: String) -> Bool {
        self.country == country && language == .current && self.source == source
    }

    private static func cities(of items: [MapItem]) -> [MapCity] {
        let groups = Dictionary(grouping: items.filter { !($0.place?.address.city ?? "").isEmpty }) { $0.place?.address.city ?? "" }
        return groups.map { name, items in
            let latitude = items.map(\.coordinate.latitude).sorted()[items.count / 2]
            let longitude = items.map(\.coordinate.longitude).sorted()[items.count / 2]
            return MapCity(official: name, count: items.count, center: .init(latitude: latitude, longitude: longitude))
        }
        .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }
}

/// Sorting and filtering for the map screen. Runs when something changes, never while the map moves.
@MainActor
final class MapScreenModel: ObservableObject {
    /// "Nearby" for the counts on the wheel.
    static let nearbyRadius: CLLocationDistance = 15_000
    static let railLimit = 12

    @Published private(set) var pins: [MapPin] = []
    @Published private(set) var rail: [MapItem] = []
    /// Everything that matches, closest first, for the search list.
    @Published private(set) var results: [MapItem] = []
    @Published private(set) var stats: [MapNeed: MapNeedStat] = [:]
    @Published private(set) var cities: [MapCity] = []
    @Published private(set) var found = 0
    /// Nothing answers the need nearby, so the rail starts with the closest one far away.
    @Published private(set) var nearestIsFar = false
    @Published private(set) var need: MapNeed = .all
    @Published private(set) var query = ""
    @Published private(set) var onlyUkrainian = false
    @Published private(set) var showsHighlights = true
    @Published private(set) var showsMarkets = true
    /// Only the thirty Swiss highlights, or only the Christmas markets.
    @Published private(set) var focus: Focus?

    enum Focus { case highlights, markets }

    @Published private(set) var person: CLLocationCoordinate2D?
    /// The rail lists what is closest to this point: the person first, later the middle of the map.
    private(set) var anchor = MapRegions.country("CH").center
    private var placeItems: [MapItem] = []
    private var highlightItems: [MapItem] = []
    private var marketItems: [MapItem] = []
    private var byID: [String: MapItem] = [:]
    private var matching: [MapItem] = []
    private var source: AnyCancellable?
    private var catalogue: MapCatalogue?
    private var making: Making?
    private var isCollecting = false
    private var needsRefresh = false

    private struct Making {
        let source: [Place]
        let country: String
        let task: Task<MapCatalogue, Never>

        func isFor(_ source: [Place], country: String) -> Bool { self.country == country && self.source == source }
    }

    /// The last country shown, for the next visit of the map.
    private static var kept: MapCatalogue?
    /// After this long "open until 18:00" may be wrong.
    private static let hoursStayFresh: TimeInterval = 180

    // MARK: Input

    /// Follows the catalogue of the profile's country. It arrives in parts, so short bursts count as one change.
    func follow(_ places: AnyPublisher<[Place], Never>, country: @escaping () -> String) {
        source = places
            .debounce(for: .milliseconds(80), scheduler: DispatchQueue.main)
            .sink { [weak self] places in Task { await self?.load(places, country: country()) } }
    }

    func stopFollowing() { source = nil }

    func setPlaces(_ places: [Place], country: String, now: Date = Date()) {
        making = nil
        show(MapCatalogue(places, country: country, now: now))
    }

    /// True when these places are on the map already or were on the last visit, so that nothing has to be waited for.
    func showKept(_ places: [Place], country: String) -> Bool {
        let isShown = catalogue?.isMade(from: places, country: country) == true
        guard isShown || Self.kept?.isMade(from: places, country: country) == true else { return false }
        // An answer for another list must not replace this one later.
        if making?.isFor(places, country: country) == false { making = nil }
        if !isShown, let kept = Self.kept {
            show(kept)
            refreshHours()
        }
        return true
    }

    /// Returns when the places are on the map, or when a newer list has taken over.
    func load(_ places: [Place], country: String) async {
        guard !showKept(places, country: country) else { return }
        await make(places, country: country)
    }

    private func make(_ places: [Place], country: String) async {
        let task: Task<MapCatalogue, Never>
        if let making, making.isFor(places, country: country) {
            task = making.task
        } else {
            task = Task.detached(priority: .userInitiated) { MapCatalogue(places, country: country) }
            making = Making(source: places, country: country, task: task)
        }
        let made = await task.value
        guard making?.task == task else { return }
        making = nil
        show(made)
    }

    private func show(_ next: MapCatalogue) {
        catalogue = next
        Self.kept = next
        placeItems = next.places
        highlightItems = next.highlights
        if cities != next.cities { cities = next.cities }
        refresh()
    }

    /// A map left open must not say "open until 18:00" at half past six.
    func refreshHours() {
        guard making == nil, let catalogue, Date().timeIntervalSince(catalogue.madeAt) > Self.hoursStayFresh / 2 else { return }
        Task { await make(catalogue.source, country: catalogue.country) }
    }

    /// Several values at once, sorted and filtered one time at the end.
    func collect(_ changes: () -> Void) {
        isCollecting = true
        changes()
        isCollecting = false
        if needsRefresh { refresh() }
    }

    func setMarkets(_ markets: [(EventListing, CLLocationCoordinate2D)]) {
        marketItems = markets.map { MapItem(market: $0.0, coordinate: $0.1) }
        refresh()
    }

    func setPerson(_ coordinate: CLLocationCoordinate2D?) {
        person = coordinate
    }

    func setAnchor(_ coordinate: CLLocationCoordinate2D) {
        anchor = coordinate
        refresh()
    }

    func setNeed(_ value: MapNeed) {
        guard value != need || focus != nil else { return }
        need = value
        focus = nil
        refresh()
    }

    func setQuery(_ value: String) {
        guard value != query else { return }
        query = value
        if !value.isEmpty { focus = nil }
        refresh()
    }

    func setFocus(_ value: Focus?) {
        guard value != focus else { return }
        focus = value
        if value != nil { need = .all; query = "" }
        refresh()
    }

    func setLayers(onlyUkrainian: Bool, highlights: Bool, markets: Bool) {
        guard onlyUkrainian != self.onlyUkrainian || highlights != showsHighlights || markets != showsMarkets else { return }
        self.onlyUkrainian = onlyUkrainian
        showsHighlights = highlights
        showsMarkets = markets
        refresh()
    }

    // MARK: Output

    func item(_ id: String?) -> MapItem? { id.flatMap { byID[$0] } }

    func distance(to coordinate: CLLocationCoordinate2D) -> CLLocationDistance? {
        guard let person else { return nil }
        let metres = Self.metres(person, coordinate)
        return metres <= 300_000 ? metres : nil
    }

    /// The closest places of the current choice, for framing the map.
    func closest(_ count: Int, to point: CLLocationCoordinate2D) -> [MapItem] {
        Array(sorted(matching, from: point).prefix(count))
    }

    var isFiltered: Bool { need != .all || !query.isEmpty || onlyUkrainian || focus != nil }
    var highlightCount: Int { highlightItems.count }
    var marketCount: Int { marketItems.count }

    /// Keeps the chosen place in the rail even when it is not among the closest.
    func rail(with chosenID: String?) -> [MapItem] {
        guard let chosenID, !rail.contains(where: { $0.id == chosenID }), let chosen = byID[chosenID] else { return rail }
        return [chosen] + rail
    }

    func nearestCity(to point: CLLocationCoordinate2D, within limit: CLLocationDistance = 12_000) -> MapCity? {
        let candidates = cities.map { ($0, Self.metres(point, $0.center)) }.filter { $0.1 <= limit }
        // A big town wins over a village a street closer.
        return candidates.min { $0.1 / Double(min($0.0.count, 10) + 1) < $1.1 / Double(min($1.0.count, 10) + 1) }?.0
    }

    /// The place closest to a point, whatever the filter says.
    func nearestPlace(to point: CLLocationCoordinate2D) -> (item: MapItem, metres: CLLocationDistance)? {
        placeItems.map { ($0, Self.metres(point, $0.coordinate)) }.min { $0.1 < $1.1 }.map { (item: $0.0, metres: $0.1) }
    }

    func cities(inRegion region: String?) -> [MapCity] {
        guard let region else { return [] }
        let names = Set(placeItems.compactMap { $0.place }.filter { $0.subdivisionCode == region }.map(\.address.city))
        return cities.filter { names.contains($0.official) }
    }

    // MARK: Work

    private func refresh() {
        guard !isCollecting else { return needsRefresh = true }
        needsRefresh = false
        let words = MapItem.plain(query).split(separator: " ").map(String.init)
        let everything = placeItems + highlightItems + marketItems
        let onMap: [MapItem]
        switch focus {
        case .highlights: onMap = highlightItems
        case .markets: onMap = marketItems
        case nil: onMap = placeItems + (showsHighlights ? highlightItems : []) + (showsMarkets ? marketItems : [])
        }
        let pool = onMap.filter { item in
            (!onlyUkrainian || item.isUkrainian) && (words.isEmpty || words.allSatisfy(item.searchText.contains))
        }
        byID = Dictionary(everything.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var next: [MapNeed: MapNeedStat] = [:]
        for item in pool {
            let metres = Self.metres(anchor, item.coordinate)
            for key in [MapNeed.all, item.need] {
                var stat = next[key] ?? MapNeedStat()
                stat.total += 1
                if metres <= Self.nearbyRadius { stat.nearby += 1 }
                stat.nearest = min(stat.nearest ?? metres, metres)
                next[key] = stat
            }
        }
        matching = need == .all ? pool : pool.filter { $0.need == need }
        let ordered = sorted(matching, from: anchor)
        if stats != next { stats = next }
        found = matching.count
        let first = ordered.first.map { Self.metres(anchor, $0.coordinate) }
        nearestIsFar = isFiltered && (first ?? 0) > Self.nearbyRadius
        if results != ordered { results = ordered }
        // "Zürich, 10 m away" is no idea for somebody standing in Zürich; the pin stays.
        let newRail = Array(ordered.lazy.filter { [anchor, focus] item in
            guard focus == nil, case .highlight = item.content else { return true }
            return Self.metres(anchor, item.coordinate) > 2_000
        }.prefix(Self.railLimit))
        if rail != newRail { rail = newRail }
        let newPins = matching.map(\.pin)
        if pins != newPins { pins = newPins }
    }

    private func sorted(_ items: [MapItem], from point: CLLocationCoordinate2D) -> [MapItem] {
        items.map { ($0, Self.metres(point, $0.coordinate)) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    /// Flat-earth distance: exact enough inside one country and far cheaper than CLLocation for every place.
    nonisolated static func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> CLLocationDistance {
        let radians = Double.pi / 180
        let x = (b.longitude - a.longitude) * radians * cos((a.latitude + b.latitude) / 2 * radians)
        let y = (b.latitude - a.latitude) * radians
        return (x * x + y * y).squareRoot() * 6_371_000
    }
}
