import CoreLocation
import MapKit

/// Where the map opens when the person's own position is unknown.
enum MapRegions {
    struct Area: Equatable {
        let latitude: Double
        let longitude: Double
        /// Half of the height the map should show, in metres.
        let radius: CLLocationDistance

        var center: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    }

    static func country(_ code: String) -> Area {
        switch code {
        case "DE": return Area(latitude: 51.1, longitude: 10.4, radius: 450_000)
        case "AT": return Area(latitude: 47.6, longitude: 13.6, radius: 290_000)
        default: return Area(latitude: 46.82, longitude: 8.23, radius: 170_000)
        }
    }

    /// South-west and north-east corner. A wide country fills a tall screen far better than a square around its middle.
    static func corners(of code: String) -> [CLLocationCoordinate2D] {
        switch code {
        case "DE": return [.init(latitude: 47.27, longitude: 5.87), .init(latitude: 55.06, longitude: 15.04)]
        case "AT": return [.init(latitude: 46.37, longitude: 9.53), .init(latitude: 49.02, longitude: 17.16)]
        default: return [.init(latitude: 45.82, longitude: 5.96), .init(latitude: 47.81, longitude: 10.49)]
        }
    }

    /// The main city of a canton or a Land: that is where most of the places are.
    static func mainCity(country: String, region: String?) -> Area? {
        guard let region, let point = mainCities[region] else { return nil }
        let belongs = region.contains("-") ? region.hasPrefix(country) : country == "CH"
        return belongs ? Area(latitude: point.0, longitude: point.1, radius: 9_000) : nil
    }

    private static let mainCities: [String: (Double, Double)] = [
        "ZH": (47.3769, 8.5417), "BE": (46.9480, 7.4474), "LU": (47.0502, 8.3093), "UR": (46.8804, 8.6444),
        "SZ": (47.0207, 8.6541), "OW": (46.8961, 8.2453), "NW": (46.9581, 8.3661), "GL": (47.0404, 9.0680),
        "ZG": (47.1662, 8.5155), "FR": (46.8065, 7.1620), "SO": (47.2088, 7.5323), "BS": (47.5596, 7.5886),
        "BL": (47.4846, 7.7345), "SH": (47.6959, 8.6338), "AR": (47.3861, 9.2792), "AI": (47.3310, 9.4096),
        "SG": (47.4245, 9.3767), "GR": (46.8508, 9.5320), "AG": (47.3925, 8.0442), "TG": (47.5582, 8.8985),
        "TI": (46.1946, 9.0244), "VD": (46.5197, 6.6323), "VS": (46.2331, 7.3606), "NE": (46.9900, 6.9293),
        "GE": (46.2044, 6.1432), "JU": (47.3649, 7.3445),
        "DE-BW": (48.7758, 9.1829), "DE-BY": (48.1372, 11.5755), "DE-BE": (52.5200, 13.4050), "DE-BB": (52.3906, 13.0645),
        "DE-HB": (53.0793, 8.8017), "DE-HH": (53.5511, 9.9937), "DE-HE": (50.1109, 8.6821), "DE-MV": (53.6355, 11.4012),
        "DE-NI": (52.3759, 9.7320), "DE-NW": (50.9375, 6.9603), "DE-RP": (49.9929, 8.2473), "DE-SL": (49.2402, 6.9969),
        "DE-SN": (51.0504, 13.7373), "DE-ST": (52.1205, 11.6276), "DE-SH": (54.3233, 10.1228), "DE-TH": (50.9848, 11.0299),
        "AT-1": (47.8457, 16.5233), "AT-2": (46.6365, 14.3122), "AT-3": (48.2047, 15.6256), "AT-4": (48.3069, 14.2858),
        "AT-5": (47.8095, 13.0550), "AT-6": (47.0707, 15.4395), "AT-7": (47.2692, 11.4041), "AT-8": (47.5031, 9.7471),
        "AT-9": (48.2082, 16.3738)
    ]

    /// Places keep the official spelling of the town; the interface uses the name people know.
    static func cityName(_ official: String, language: AppLanguage = .current) -> String {
        switch language {
        case .de: return official
        case .uk: return ukrainianNames[official] ?? official
        case .en: return englishNames[official] ?? official
        }
    }

    /// "Canton of Zurich", "Bavaria".
    static func regionName(country: ResidenceCountry, code: String) -> String {
        if country == .switzerland {
            guard let canton = Canton(rawValue: code) else { return country.name }
            return "map.area.canton".localized(with: cityName(canton.localizedName))
        }
        return cityName(CountryCatalog.subdivisionName(country: country, code: code))
    }

    private static let englishNames = [
        "Zürich": "Zurich", "Genève": "Geneva", "Luzern": "Lucerne", "Wien": "Vienna", "München": "Munich",
        "Köln": "Cologne", "Nürnberg": "Nuremberg", "Hannover": "Hanover", "Frankfurt am Main": "Frankfurt"
    ]

    private static let ukrainianNames = [
        "Zürich": "Цюрих", "Winterthur": "Вінтертур", "Bern": "Берн", "Basel": "Базель", "Genève": "Женева",
        "Lausanne": "Лозанна", "Luzern": "Люцерн", "St. Gallen": "Санкт-Галлен", "Lugano": "Лугано", "Thun": "Тун",
        "Biel/Bienne": "Біль", "Fribourg": "Фрібур", "Schaffhausen": "Шаффгаузен", "Chur": "Кур", "Neuchâtel": "Невшатель",
        "Sion": "Сьйон", "Zug": "Цуг", "Aarau": "Аарау", "Solothurn": "Золотурн", "Montreux": "Монтре", "Olten": "Ольтен",
        "Wien": "Відень", "Graz": "Грац", "Linz": "Лінц", "Salzburg": "Зальцбург", "Innsbruck": "Інсбрук",
        "Klagenfurt": "Клагенфурт", "Bregenz": "Брегенц", "Berlin": "Берлін", "München": "Мюнхен", "Hamburg": "Гамбург",
        "Köln": "Кельн", "Frankfurt am Main": "Франкфурт", "Stuttgart": "Штутгарт", "Düsseldorf": "Дюссельдорф",
        "Dortmund": "Дортмунд", "Leipzig": "Лейпциг", "Dresden": "Дрезден", "Hannover": "Ганновер",
        "Nürnberg": "Нюрнберг", "Bremen": "Бремен", "Potsdam": "Потсдам", "Schwerin": "Шверін",
        // Cantons and Länder
        "Basel-Stadt": "Базель-Місто", "Basel-Landschaft": "Базель-Ланд", "Aargau": "Аргау", "Thurgau": "Тургау",
        "Graubünden": "Граубюнден", "Ticino": "Тічино", "Valais": "Вале", "Vaud": "Во", "Glarus": "Гларус", "Jura": "Юра",
        "Schwyz": "Швіц", "Uri": "Урі", "Obwalden": "Обвальден", "Nidwalden": "Нідвальден",
        "Bayern": "Баварія", "Baden-Württemberg": "Баден-Вюртемберг", "Hessen": "Гессен", "Sachsen": "Саксонія",
        "Niedersachsen": "Нижня Саксонія", "Nordrhein-Westfalen": "Північний Рейн-Вестфалія", "Rheinland-Pfalz": "Рейнланд-Пфальц",
        "Saarland": "Саар", "Sachsen-Anhalt": "Саксонія-Ангальт", "Schleswig-Holstein": "Шлезвіг-Гольштейн", "Thüringen": "Тюрингія",
        "Brandenburg": "Бранденбург", "Mecklenburg-Vorpommern": "Мекленбург-Передня Померанія",
        "Burgenland": "Бургенланд", "Kärnten": "Каринтія", "Niederösterreich": "Нижня Австрія", "Oberösterreich": "Верхня Австрія",
        "Steiermark": "Штирія", "Tirol": "Тіроль", "Vorarlberg": "Форарльберг"
    ]
}

/// What the map shows first. Pure, so every case can be tested without a phone.
enum MapStart: Equatable {
    /// The position is known and there is something to show around it.
    case nearPerson
    /// The person stands in another country than the one on the map.
    case abroad(personCountry: String?)
    /// No position: the canton or the Land from the profile.
    case region
    /// No position and no region: the whole country.
    case country

    static func resolve(hasPosition: Bool, personCountry: String?, mapCountry: String,
                        nearest: CLLocationDistance?, hasRegion: Bool) -> MapStart {
        guard hasPosition else { return hasRegion ? .region : .country }
        if let personCountry { return personCountry == mapCountry ? .nearPerson : .abroad(personCountry: personCountry) }
        // Without a network the country is unknown; far from every place means "somewhere else".
        if let nearest, nearest < 60_000 { return .nearPerson }
        return .abroad(personCountry: nil)
    }
}
