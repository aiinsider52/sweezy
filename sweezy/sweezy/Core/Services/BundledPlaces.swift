import Foundation

/// The places shipped with the app. Reads several hundred kilobytes of JSON, so call it off the main thread.
enum BundledPlaces {
    /// Everyday commerce and transit the person already finds in Apple Maps; the map is for help, papers and community.
    /// The hand-checked lists are an exception: a supermarket is there because it sells food from home.
    private static let offTopic: Set<PlaceCategory> = [
        .supermarket, .trainStation, .busStop, .airport, .bank, .insuranceCompany
    ]

    static func load(country: String, bundle: Bundle = .main) -> [Place] {
        let country = country.uppercased()
        // Checked one entry at a time against the place's own site: Ukrainian organisations
        // (`scripts/build_places_ukrainian.py`) and shops, food, museums, parks and second-hand
        // (`scripts/build_places_curated.py`). First, so that they win over an older copy with the same id.
        let checked = ["places_ukrainian", "places_curated"].flatMap { read("\($0)_\(country.lowercased())", bundle) }
        // `places_unverified.json` is intentionally not loaded: entries without a source whose phones were
        // placeholders or whose websites did not exist. Re-add an entry only after checking it.
        // `places_osm_ch.json` holds real points from OpenStreetMap; regenerate rather than hand-edit.
        let general = (country == "CH" ? ["places", "places_extra", "places_osm_ch"] : ["places-\(country)"])
            .flatMap { read($0, bundle) }
            .filter { !offTopic.contains($0.category) }
        var seen = Set<UUID>()
        var result = checked.filter { seen.insert($0.id).inserted }
        for place in general where seen.insert(place.id).inserted && !result.contains(where: { isSame($0, place) }) {
            result.append(place)
        }
        return result
    }

    /// The general lists overlap: one office entered by hand and once more from OpenStreetMap.
    private static func isSame(_ one: Place, _ other: Place) -> Bool {
        one.category == other.category
            && abs(one.coordinate.latitude - other.coordinate.latitude) < 0.0004
            && abs(one.coordinate.longitude - other.coordinate.longitude) < 0.0005
    }

    private static func read(_ name: String, _ bundle: Bundle) -> [Place] {
        let folders: [String?] = [nil, "AppContent/seeds", "Resources/AppContent/seeds", "seeds"]
        guard let url = folders.lazy.compactMap({ bundle.url(forResource: name, withExtension: "json", subdirectory: $0) }).first else {
            AppLogger.content("Places file \(name).json is missing", isError: true)
            return []
        }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([Place].self, from: Data(contentsOf: url))
        } catch {
            AppLogger.content("Places file \(name).json: \(error)", isError: true)
            return []
        }
    }
}
