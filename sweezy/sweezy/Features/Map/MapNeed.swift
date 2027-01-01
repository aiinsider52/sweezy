import SwiftUI

/// What a person opens the map for. Each case is one stop on the filter wheel.
enum MapNeed: String, CaseIterable, Identifiable {
    case all, shop, eat, office, doctor, learn, people, save, walk, services

    var id: String { rawValue }

    var title: String { "map.need.\(rawValue)".localized }

    var symbol: String {
        switch self {
        case .all: return "mappin.and.ellipse"
        case .shop: return "basket"
        case .eat: return "fork.knife"
        case .office: return "building.columns"
        case .doctor: return "cross"
        case .learn: return "graduationcap"
        case .people: return "person.2"
        case .save: return "tshirt"
        case .walk: return "tree"
        case .services: return "storefront"
        }
    }

    /// The same paper and ink pairs as the category stickers elsewhere in the app.
    var swatch: JourneyCategorySwatch {
        switch self {
        case .all, .services: return JourneyCategoryPalette.graphite
        case .shop, .eat: return JourneyCategoryPalette.sand
        case .office: return JourneyCategoryPalette.sky
        case .doctor: return JourneyCategoryPalette.coral
        case .learn: return JourneyCategoryPalette.lilac
        case .people, .save: return JourneyCategoryPalette.teal
        case .walk: return JourneyCategoryPalette.lime
        }
    }

    /// Links from other screens still speak in place types.
    init(type: PlaceType) {
        switch type {
        case .government, .legal, .employment, .housing, .transport, .banking: self = .office
        case .healthcare, .emergency: self = .doctor
        case .education: self = .learn
        case .social, .community: self = .people
        case .shopping: self = .shop
        }
    }
}

extension Place {
    /// Every place belongs to exactly one need, so the counts on the wheel add up.
    var mapNeed: MapNeed {
        switch category {
        case .groceryStore, .foodShop: return .shop
        case .supermarket: return businessID == nil ? .shop : .services
        case .restaurant, .cafe: return .eat
        case .communityCafe: return businessID == nil ? .people : .eat
        case .migrationOffice, .gemeinde, .embassy, .policeStation, .jobCenter, .employmentAgency,
             .careerCounseling, .socialServices, .legalAid, .lawyer, .notary, .postOffice:
            return .office
        case .hospital, .clinic, .pharmacy, .dentist, .psychologist, .counselingCenter, .mentalHealth, .emergencyRoom:
            return .doctor
        case .school, .university, .languageSchool, .library, .languageCafe:
            return .learn
        case .communityCenter, .religiousCenter, .culturalCenter, .refugeeCenter, .integrationCenter, .youthCenter:
            return .people
        case .secondhandShop, .foodBank, .foodAssistance: return .save
        case .museum, .nature: return .walk
        case .bank, .insuranceCompany, .trainStation, .busStop, .airport: return .services
        }
    }

    var mapSymbol: String {
        switch category {
        case .religiousCenter: return "bell"
        case .culturalCenter: return "paintpalette"
        case .cafe, .communityCafe, .languageCafe: return "cup.and.saucer"
        case .foodAssistance, .foodBank: return "takeoutbag.and.cup.and.straw"
        case .languageSchool: return "character.bubble"
        case .library: return "books.vertical"
        case .mentalHealth, .psychologist: return "heart"
        case .jobCenter, .employmentAgency, .careerCounseling: return "briefcase"
        case .legalAid, .lawyer, .notary: return "checkmark.seal"
        case .museum: return "building.columns"
        default: return mapNeed.symbol
        }
    }

    var mapSwatch: JourneyCategorySwatch {
        category == .culturalCenter ? JourneyCategoryPalette.lilac : mapNeed.swatch
    }

    /// OpenStreetMap points carry the language of the region as a guess, not a checked fact.
    var checkedLanguages: [String] {
        isFromOpenStreetMap ? [] : languages
    }

    var isFromOpenStreetMap: Bool { source?.contains("openstreetmap.org") == true }
}
