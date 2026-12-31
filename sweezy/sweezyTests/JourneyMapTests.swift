import CoreLocation
import Foundation
import Testing
@testable import sweezy

private let zurich = CLLocationCoordinate2D(latitude: 47.3769, longitude: 8.5417)

private func place(
    _ name: String = "Test", _ category: PlaceCategory = .library, type: PlaceType = .community, city: String = "Zürich",
    at point: CLLocationCoordinate2D = zurich, country: String = "CH", region: String = "ZH",
    hours: [OpeningHours] = [], audience: String? = nil
) -> Place {
    Place(name: name, type: type, category: category,
          address: Address(street: "Teststrasse", houseNumber: "1", postalCode: "8001", city: city, canton: .zurich),
          coordinate: Coordinate(latitude: point.latitude, longitude: point.longitude), canton: .zurich,
          countryCode: country, subdivisionCode: region, openingHours: hours, audience: audience)
}

private func hours(_ weekday: Int, _ from: (Int, Int), _ to: (Int, Int)) -> OpeningHours {
    OpeningHours(weekday: weekday, openTime: Time(hour: from.0, minute: from.1), closeTime: Time(hour: to.0, minute: to.1))
}

private func moment(_ text: String) -> Date {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = Place.localCalendar.timeZone
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    return formatter.date(from: text)!
}

// MARK: Where the map opens

struct MapStartTests {
    private func start(_ position: Bool, _ person: String?, nearest: Double? = 900, region: Bool = true) -> MapStart {
        MapStart.resolve(hasPosition: position, personCountry: person, mapCountry: "CH", nearest: nearest, hasRegion: region)
    }

    @Test func opensAroundThePerson() {
        #expect(start(true, "CH") == .nearPerson)
        // High in the mountains, far from every place, is still at home.
        #expect(start(true, "CH", nearest: 90_000) == .nearPerson)
    }

    @Test func withoutPermissionShowsTheRegionOrTheCountry() {
        #expect(start(false, nil) == .region)
        #expect(start(false, nil, region: false) == .country)
    }

    @Test func abroadIsToldInsteadOfAnEmptyMap() {
        #expect(start(true, "DE") == .abroad(personCountry: "DE"))
        #expect(start(true, "UA", nearest: 1_200_000) == .abroad(personCountry: "UA"))
    }

    @Test func withoutNetworkTheDistanceDecides() {
        #expect(start(true, nil, nearest: 5_000) == .nearPerson)
        #expect(start(true, nil, nearest: 400_000) == .abroad(personCountry: nil))
        #expect(start(true, nil, nearest: nil) == .abroad(personCountry: nil))
    }

    @Test func everyCountryAndRegionHasACentre() {
        for country in ResidenceCountry.allCases {
            #expect(MapRegions.country(country.rawValue).radius > 100_000)
            let corners = MapRegions.corners(of: country.rawValue)
            let middle = MapRegions.country(country.rawValue).center
            #expect(corners.count == 2)
            #expect(corners[0].latitude < middle.latitude && middle.latitude < corners[1].latitude)
            #expect(corners[0].longitude < middle.longitude && middle.longitude < corners[1].longitude)
            for region in CountryCatalog.subdivisions(for: country) {
                #expect(MapRegions.mainCity(country: country.rawValue, region: region.code) != nil, "\(region.code) has no main city")
            }
        }
    }
}

// MARK: Open now

struct PlaceOpenStateTests {
    // Wednesday, 9 December 2026 is an ordinary working day.
    private let lunch = [hours(4, (9, 0), (12, 0)), hours(4, (13, 30), (18, 0)), hours(5, (9, 0), (12, 0))]

    @Test func lunchBreak() {
        let office = place(hours: lunch)
        #expect(office.openState(at: moment("2026-12-09 08:59")) == .opensToday(at: Time(hour: 9, minute: 0)))
        #expect(office.openState(at: moment("2026-12-09 09:00")) == .open(until: Time(hour: 12, minute: 0)))
        #expect(office.openState(at: moment("2026-12-09 12:00")) == .opensToday(at: Time(hour: 13, minute: 30)))
        #expect(office.openState(at: moment("2026-12-09 17:59")) == .open(until: Time(hour: 18, minute: 0)))
        #expect(office.openState(at: moment("2026-12-09 18:00")) == .opensTomorrow(at: Time(hour: 9, minute: 0)))
        #expect(office.openState(at: moment("2026-12-10 15:00")) == .opensLater(weekday: 4, at: Time(hour: 9, minute: 0)))
    }

    @Test func barAfterMidnight() {
        let bar = place("Bar", .cafe, hours: [hours(6, (17, 0), (3, 0))])
        #expect(bar.openState(at: moment("2026-12-11 23:30")) == .open(until: Time(hour: 3, minute: 0)))
        #expect(bar.openState(at: moment("2026-12-12 02:59")) == .open(until: Time(hour: 3, minute: 0)))
        #expect(!bar.openState(at: moment("2026-12-12 03:00")).isOpen)
    }

    @Test func roundTheClockAndUnknown() {
        let park = place(hours: (1...7).map { hours($0, (0, 0), (23, 59)) })
        #expect(park.openState(at: moment("2026-12-25 03:00"), holiday: { _ in "Weihnachten" }) == .allDay)
        #expect(place().openState(at: moment("2026-12-09 10:00")) == .unknown)
    }

    @Test func holidayAsksToCheck() {
        #expect(place(hours: lunch).openState(at: moment("2026-12-09 10:00"), holiday: { _ in "X" }) == .holiday("X"))
    }

    @Test func nobodyIsSentToAClosedDoorAtChristmas() {
        // 24 December 2026 is a Thursday; in Zurich the 25th and the 26th are days off.
        let shop = place(hours: (2...7).map { hours($0, (9, 0), (18, 0)) })
        let evening = shop.openState(at: moment("2026-12-24 19:00"), holiday: shop.holidayName(on:))
        #expect(evening == .opensLater(weekday: 2, at: Time(hour: 9, minute: 0)))
        #expect(shop.openState(at: moment("2026-12-24 10:00"), holiday: shop.holidayName(on:)).isOpen)
        #expect(!shop.openState(at: moment("2026-12-26 10:00"), holiday: shop.holidayName(on:)).isOpen)
    }

    @Test func theNightBeforeAHolidayIsStillOpen() {
        let bar = place("Bar", .cafe, hours: [hours(5, (17, 0), (3, 0))])
        #expect(bar.openState(at: moment("2026-12-25 01:00"), holiday: bar.holidayName(on:)) == .open(until: Time(hour: 3, minute: 0)))
        #expect(!bar.openState(at: moment("2026-12-25 04:00"), holiday: bar.holidayName(on:)).isOpen)
    }

    @Test func announcedDaysOff() {
        var shop = place(hours: (1...7).map { hours($0, (10, 0), (18, 0)) })
        shop.closedPeriods = [Place.ClosedPeriod(from: "2026-12-24", to: "2027-01-06")]
        #expect(shop.openState(at: moment("2026-12-30 12:00")).isClosed)
        #expect(shop.openState(at: moment("2027-01-07 12:00")).isOpen)
        // More than a week away a weekday alone would mislead.
        #expect(shop.openState(at: moment("2026-12-23 19:00")) == .closed)
        #expect(shop.openState(at: moment("2027-01-04 19:00")) == .closed)
        // A short break: closed from Thursday to Saturday, back on Sunday.
        shop.closedPeriods = [Place.ClosedPeriod(from: "2026-12-24", to: "2026-12-26")]
        #expect(shop.openState(at: moment("2026-12-23 19:00")) == .opensLater(weekday: 1, at: Time(hour: 10, minute: 0)))
    }

    @Test func weekStartsWithTodayAndJoinsEqualDays() {
        let shop = place(hours: (2...6).map { hours($0, (9, 0), (18, 0)) } + [hours(7, (10, 0), (16, 0))])
        let rows = PlaceWeek.rows(of: shop, today: 4, language: .en)
        #expect(rows.count == 5)
        #expect(rows.first?.isToday == true)
        #expect(rows[1].days == "Thursday – Friday")
        #expect(rows[2].hours == "10:00–16:00")
        #expect(PlaceWeek.rows(of: place(), today: 4).isEmpty)
    }
}

// MARK: Filter

@MainActor
struct MapFilterTests {
    private func model() -> MapScreenModel {
        let model = MapScreenModel()
        let near = CLLocationCoordinate2D(latitude: 47.380, longitude: 8.545)
        let geneva = CLLocationCoordinate2D(latitude: 46.2044, longitude: 6.1432)
        model.setPlaces([
            place("Їдальня", .restaurant, at: near, audience: "ukrainian"),
            place("Крамниця", .groceryStore, type: .shopping, city: "Genève", at: geneva, region: "GE", audience: "ukrainian"),
            place("Bibliothek", .library, at: near),
            place("Berlin", .library, city: "Berlin", country: "DE", region: "DE-BE")
        ], country: "CH")
        model.setLayers(onlyUkrainian: false, highlights: false, markets: false)
        model.setAnchor(zurich)
        return model
    }

    @Test func everyNeedCountsWhatIsNear() {
        let model = model()
        #expect(model.found == 3, "other countries stay out")
        #expect(model.stats[.eat]?.nearby == 1)
        #expect(model.stats[.shop]?.nearby == 0)
        #expect((model.stats[.shop]?.nearest ?? 0) > 200_000)
    }

    @Test func aNeedWithNothingNearShowsTheClosestOne() {
        let model = model()
        model.setNeed(.shop)
        #expect(model.pins.count == 1)
        #expect(model.nearestIsFar)
        #expect(model.closest(4, to: zurich).first?.title == "Крамниця")
    }

    @Test func searchIgnoresAccentsAndKnowsUkrainianTowns() {
        let model = model()
        model.setQuery("geneve")
        #expect(model.results.map(\.title) == ["Крамниця"])
        model.setQuery("zurich biblio")
        #expect(model.results.map(\.title) == ["Bibliothek"])
        model.setQuery("нічого такого")
        #expect(model.results.isEmpty)
    }

    @Test func onlyUkrainianLayer() {
        let model = model()
        model.setLayers(onlyUkrainian: true, highlights: true, markets: true)
        #expect(model.found == 2)
        #expect(model.isFiltered)
    }

    @Test func highlightsAreALayerOfSwitzerland() {
        let model = model()
        model.setFocus(.highlights)
        #expect(model.found == SwissDiscoveryCatalog.places.count)
        model.setPlaces([place("Berlin", .library, city: "Berlin", country: "DE", region: "DE-BE")], country: "DE")
        #expect(model.highlightCount == 0)
    }

    @Test func theNextVisitTakesWhatWasMadeBefore() async {
        let places = [place("Bibliothek", .library, at: zurich)]
        let first = MapScreenModel()
        await first.load(places, country: "CH")
        #expect(first.cities.map(\.count) == [1])
        let next = MapScreenModel()
        #expect(next.showKept(places, country: "CH"))
        #expect(next.cities.map(\.count) == [1])
        #expect(!next.showKept(places, country: "DE"), "another country is made anew")
        #expect(!next.showKept(places + [place("Kiosk", .cafe, at: zurich)], country: "CH"), "and so is another list")
    }

    @Test func distanceComesOnlyWithAPosition() {
        let model = model()
        #expect(model.distance(to: zurich) == nil)
        model.setPerson(CLLocationCoordinate2D(latitude: 47.3769, longitude: 8.5550))
        #expect(abs((model.distance(to: zurich) ?? 0) - 1_001) < 15)
    }
}

// MARK: New places

struct CuratedPlacesTests {
    private func load(_ name: String) throws -> [Place] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let url = try #require(Bundle.main.url(forResource: name, withExtension: "json") ?? Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: nil)?.first { $0.lastPathComponent == "\(name).json" })
        return try decoder.decode([Place].self, from: Data(contentsOf: url))
    }

    @Test(arguments: ["CH", "DE", "AT"]) func everyNewPlaceIsCheckedAndTranslated(country: String) throws {
        let places = try load("places_curated_\(country.lowercased())")
        #expect(places.count >= 30)
        #expect(Set(places.map(\.id)).count == places.count)
        let boxes = ["CH": (45.8...47.9, 5.9...10.6), "DE": (47.2...55.1, 5.8...15.1), "AT": (46.3...49.1, 9.5...17.2)]
        let box = try #require(boxes[country])
        for item in places {
            #expect(item.countryCode == country)
            #expect(box.0.contains(item.coordinate.latitude) && box.1.contains(item.coordinate.longitude), "\(item.name) lies outside \(country)")
            #expect(item.source?.hasPrefix("http") == true, "\(item.name) has no source")
            #expect(item.verifiedAt != nil, "\(item.name) has no check date")
            #expect(!item.address.street.isEmpty && !item.address.houseNumber.isEmpty && !item.address.city.isEmpty)
            #expect(item.address.postalCode.count == (country == "DE" ? 5 : 4), "\(item.name): \(item.address.postalCode)")
            for language in ["uk", "de", "en"] {
                #expect(item.descriptions?[language]?.isEmpty == false, "\(item.name) has no \(language) text")
            }
            for hours in item.openingHours {
                #expect((1...7).contains(hours.weekday) && hours.openTime != hours.closeTime)
            }
        }
    }

    @Test func nothingIsListedTwice() throws {
        for (country, files) in ["ch": ["places", "places_extra", "places_osm_ch", "places_ukrainian_ch"], "de": ["places-DE", "places_ukrainian_de"], "at": ["places-AT", "places_ukrainian_at"]] {
            let known = try files.flatMap(load)
            for item in try load("places_curated_\(country)") {
                let twin = known.first { MapScreenModel.metres($0.coordinate.clLocationCoordinate, item.coordinate.clLocationCoordinate) < 80 && $0.name.lowercased() == item.name.lowercased() }
                #expect(twin == nil, "\(item.name) is already in the app")
                #expect(!known.contains { $0.id == item.id })
            }
        }
    }

    @Test func theAppLoadsEveryListOnce() throws {
        for country in ["CH", "DE", "AT"] {
            let places = BundledPlaces.load(country: country)
            let ids = Set(places.map(\.id))
            #expect(ids.count == places.count)
            #expect(places.allSatisfy { $0.countryCode == country })
            let curated = try load("places_curated_\(country.lowercased())")
            #expect(curated.allSatisfy { ids.contains($0.id) }, "a filter drops new places in \(country)")
            #expect(!places.contains { $0.category == .trainStation })
        }
        #expect(BundledPlaces.load(country: "AT").contains { $0.category == .supermarket })
        #expect(BundledPlaces.load(country: "DE").filter { $0.category == .supermarket && $0.website?.contains("mixmarkt") == true }.count > 150)
        // The cantonal migration office is in two of the general lists.
        let offices = BundledPlaces.load(country: "CH").filter { $0.category == .migrationOffice && $0.canton == .zurich }
        #expect(offices.count == 1, "\(offices.map(\.name))")
    }

    /// "Ukrainian products" is a promise; only shops that say so themselves may carry it.
    @Test func chainsAreNotCalledUkrainian() throws {
        for country in ["ch", "de", "at"] {
            for item in try load("places_curated_\(country)") where item.name.hasPrefix("Mix Markt") {
                #expect(item.category == .supermarket)
                #expect(!item.isForUkrainians)
            }
        }
    }
}

// MARK: Words

@Suite(.serialized) struct MapWordsTests {
    @Test func ukrainianPlurals() {
        for (count, form) in [(1, "one"), (2, "few"), (5, "many"), (11, "many"), (12, "many"), (21, "one"), (24, "few"), (111, "many")] {
            #expect(MapWords.places(count, language: .uk) == "map.places.\(form)".localized(with: count))
        }
        #expect(MapWords.places(21, language: .de) == "map.places.many".localized(with: 21))
    }

    @Test func everyLanguageHasTheMapTexts() throws {
        let keys = try table("uk").keys.filter { $0.hasPrefix("map.") || $0.hasPrefix("place.detail.") || $0.hasPrefix("place.category.") }
        #expect(keys.count > 100)
        for language in ["de", "en"] {
            let other = try table(language)
            for key in keys {
                let text = other[key] ?? ""
                #expect(!text.isEmpty, "\(key) is missing in \(language)")
                let holes = { (value: String) in value.components(separatedBy: "%").count }
                #expect(holes(text) == holes(try! table("uk")[key]!), "\(key) takes other values in \(language)")
            }
        }
    }

    @Test func everyNeedAndCategoryHasAName() {
        for need in MapNeed.allCases { #expect(!need.title.hasPrefix("map.need")) }
        for category in [PlaceCategory.cafe, .museum, .nature, .foodShop] { #expect(!category.localizedName.hasPrefix("place.category")) }
    }

    private func table(_ language: String) throws -> [String: String] {
        let path = try #require(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language))
        return try #require(NSDictionary(contentsOfFile: path) as? [String: String])
    }
}
