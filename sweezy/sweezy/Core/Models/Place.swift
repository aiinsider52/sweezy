//
//  Place.swift
//  sweezy
//
//  Created by Vladyslav Katash on 14.10.2025.
//

import Foundation
import CoreLocation
import SwiftUI

/// Place model for map locations and services
struct Place: Codable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let type: PlaceType
    let category: PlaceCategory
    let description: String?
    let descriptions: [String: String]?
    let address: Address
    let coordinate: Coordinate
    let canton: Canton
    let countryCode: String
    let subdivisionCode: String
    let phoneNumber: String?
    let email: String?
    let website: String?
    let openingHours: [OpeningHours]
    let languages: [String] // Language codes: uk, ru, en, de, fr, it
    let services: [String]
    let isAccessible: Bool
    let rating: Double?
    let reviewCount: Int
    let lastUpdated: Date
    let verifiedAt: Date? // When information was last verified
    let source: String? // URL or authority reference
    /// Who the place is mainly for; "ukrainian" marks embassy, parishes and community hubs.
    let audience: String?
    /// Days off the place announced itself; the usual weekly hours do not apply then.
    var closedPeriods: [ClosedPeriod]? = nil
    /// Paid promotion of a business page. Always shown with the "Ad" label.
    var isSponsored: Bool = false
    /// The owner's own picture, for business pages.
    var photoURL: String? = nil

    struct ClosedPeriod: Codable, Hashable {
        /// First and last closed day, "2026-12-24".
        let from: String
        let to: String
    }

    var isForUkrainians: Bool { audience == "ukrainian" }

    init(
        id: UUID = UUID(),
        name: String,
        type: PlaceType,
        category: PlaceCategory,
        description: String? = nil,
        descriptions: [String: String]? = nil,
        address: Address,
        coordinate: Coordinate,
        canton: Canton,
        countryCode: String = "CH",
        subdivisionCode: String? = nil,
        phoneNumber: String? = nil,
        email: String? = nil,
        website: String? = nil,
        openingHours: [OpeningHours] = [],
        languages: [String] = ["de"],
        services: [String] = [],
        isAccessible: Bool = false,
        rating: Double? = nil,
        reviewCount: Int = 0,
        verifiedAt: Date? = nil,
        source: String? = nil,
        audience: String? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.category = category
        self.description = description
        self.descriptions = descriptions
        self.address = address
        self.coordinate = coordinate
        self.canton = canton
        self.countryCode = countryCode.uppercased()
        self.subdivisionCode = subdivisionCode ?? canton.rawValue
        self.phoneNumber = phoneNumber
        self.email = email
        self.website = website
        self.openingHours = openingHours
        self.languages = languages
        self.services = services
        self.isAccessible = isAccessible
        self.rating = rating
        self.reviewCount = reviewCount
        self.lastUpdated = Date()
        self.verifiedAt = verifiedAt
        self.source = source
        self.audience = audience
    }
    
    private enum CodingKeys: String, CodingKey {
        case id, name, type, category, description, descriptions, address, coordinate, canton,
             countryCode, subdivisionCode,
             phoneNumber, email, website, openingHours, languages, services,
             isAccessible, rating, reviewCount, lastUpdated, verifiedAt, source, audience,
             closedPeriods, isSponsored, photoURL
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let idString = try? c.decode(String.self, forKey: .id),
           let parsed = UUID(uuidString: idString) {
            self.id = parsed
        } else if let parsed = try? c.decode(UUID.self, forKey: .id) {
            self.id = parsed
        } else {
            self.id = UUID()
        }
        self.name = (try? c.decode(String.self, forKey: .name)) ?? ""
        self.type = (try? c.decode(PlaceType.self, forKey: .type)) ?? .government
        self.category = (try? c.decode(PlaceCategory.self, forKey: .category)) ?? .migrationOffice
        self.description = try? c.decode(String.self, forKey: .description)
        self.descriptions = try? c.decode([String: String].self, forKey: .descriptions)
        self.address = (try? c.decode(Address.self, forKey: .address)) ?? Address(street: "", houseNumber: "", postalCode: "", city: "", canton: .zurich)
        self.coordinate = (try? c.decode(Coordinate.self, forKey: .coordinate)) ?? Coordinate(latitude: 0, longitude: 0)
        self.canton = (try? c.decode(Canton.self, forKey: .canton)) ?? .zurich
        self.countryCode = ((try? c.decode(String.self, forKey: .countryCode)) ?? "CH").uppercased()
        self.subdivisionCode = (try? c.decode(String.self, forKey: .subdivisionCode)) ?? self.canton.rawValue
        self.phoneNumber = try? c.decode(String.self, forKey: .phoneNumber)
        self.email = try? c.decode(String.self, forKey: .email)
        self.website = try? c.decode(String.self, forKey: .website)
        self.openingHours = (try? c.decode([OpeningHours].self, forKey: .openingHours)) ?? []
        self.languages = (try? c.decode([String].self, forKey: .languages)) ?? []
        self.services = (try? c.decode([String].self, forKey: .services)) ?? []
        self.isAccessible = (try? c.decode(Bool.self, forKey: .isAccessible)) ?? false
        self.rating = try? c.decode(Double.self, forKey: .rating)
        self.reviewCount = (try? c.decode(Int.self, forKey: .reviewCount)) ?? 0
        self.lastUpdated = (try? c.decode(Date.self, forKey: .lastUpdated)) ?? Date()
        self.verifiedAt = try? c.decode(Date.self, forKey: .verifiedAt)
        self.source = try? c.decode(String.self, forKey: .source)
        self.audience = try? c.decode(String.self, forKey: .audience)
        self.closedPeriods = try? c.decode([ClosedPeriod].self, forKey: .closedPeriods)
        self.isSponsored = (try? c.decode(Bool.self, forKey: .isSponsored)) ?? false
        self.photoURL = try? c.decode(String.self, forKey: .photoURL)
    }
    
    /// Calculate distance from user location
    func distance(from userLocation: CLLocation) -> CLLocationDistance {
        let placeLocation = CLLocation(
            latitude: coordinate.latitude,
            longitude: coordinate.longitude
        )
        return userLocation.distance(from: placeLocation)
    }
    
    /// Open right now; a public holiday or unknown hours count as "not known to be open".
    func isOpen(at date: Date = Date()) -> Bool {
        openState(at: date, holiday: holidayName(on:)).isOpen
    }
    
    /// Get formatted address string
    var formattedAddress: String {
        address.fullAddress
    }

    func localizedDescription(for locale: Locale) -> String? {
        let cleanedDescriptions = (descriptions ?? [:]).reduce(into: [String: String]()) { result, pair in
            let key = pair.key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = pair.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty, !value.isEmpty {
                result[key] = value
            }
        }
        let fallbackDescription = description?.trimmingCharacters(in: .whitespacesAndNewlines)

        if cleanedDescriptions.isEmpty {
            return fallbackDescription?.isEmpty == false ? fallbackDescription : nil
        }

        let localeIdentifier = locale.identifier.replacingOccurrences(of: "_", with: "-").lowercased()
        let languageCode = locale.language.languageCode?.identifier.lowercased()
            ?? localeIdentifier.split(separator: "-").first.map(String.init)

        let candidateKeys = [
            localeIdentifier,
            languageCode,
            "uk",
            "en",
            "de"
        ].compactMap { $0 }

        for key in candidateKeys {
            if let text = cleanedDescriptions[key], !text.isEmpty {
                return text
            }
        }

        if let fallbackDescription, !fallbackDescription.isEmpty {
            return fallbackDescription
        }

        return cleanedDescriptions.values.first
    }
    
    /// Check if place supports specific language
    func supportsLanguage(_ languageCode: String) -> Bool {
        languages.contains(languageCode)
    }
}

/// Place types for categorization
enum PlaceType: String, CaseIterable, Codable, Hashable {
    case government = "government"
    case healthcare = "healthcare"
    case education = "education"
    case legal = "legal"
    case social = "social"
    case employment = "employment"
    case housing = "housing"
    case transport = "transport"
    case banking = "banking"
    case shopping = "shopping"
    case emergency = "emergency"
    case community = "community"
    
    var localizedName: String {
        switch self {
        case .government: return "map.type.government".localized
        case .healthcare: return "map.type.healthcare".localized
        case .education: return "map.type.education".localized
        case .legal: return "map.type.legal".localized
        case .social: return "map.type.social".localized
        case .employment: return "map.type.employment".localized
        case .housing: return "map.type.housing".localized
        case .transport: return "map.type.transport".localized
        case .banking: return "map.type.banking".localized
        case .shopping: return "map.type.shopping".localized
        case .emergency: return "map.type.emergency".localized
        case .community: return "map.type.community".localized
        }
    }
    
    var iconName: String {
        switch self {
        case .government: return "building.columns"
        case .healthcare: return "cross.case"
        case .education: return "graduationcap"
        case .legal: return "hammer"
        case .social: return "person.2"
        case .employment: return "briefcase"
        case .housing: return "house"
        case .transport: return "bus"
        case .banking: return "creditcard"
        case .shopping: return "cart"
        case .emergency: return "exclamationmark.triangle"
        case .community: return "person.3.fill"
        }
    }
    
    var color: String {
        switch self {
        case .government: return "blue"
        case .healthcare: return "red"
        case .education: return "green"
        case .legal: return "purple"
        case .social: return "orange"
        case .employment: return "brown"
        case .housing: return "cyan"
        case .transport: return "mint"
        case .banking: return "yellow"
        case .shopping: return "pink"
        case .emergency: return "red"
        case .community: return "indigo"
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .government: return .blue
        case .healthcare: return .red
        case .education: return .green
        case .legal: return .purple
        case .social: return .orange
        case .employment: return .brown
        case .housing: return Theme.Colors.primaryLight
        case .transport: return .mint
        case .banking: return .yellow
        case .shopping: return .pink
        case .emergency: return .red
        case .community: return Color(red: 0.61, green: 0.78, blue: 1.0) // #9CC7FF
        }
    }
}

/// Specific place categories
enum PlaceCategory: String, CaseIterable, Codable, Hashable {
    // Government
    case migrationOffice = "migration_office"
    case gemeinde = "gemeinde"
    case embassy = "embassy"
    case policeStation = "police_station"
    
    // Healthcare
    case hospital = "hospital"
    case clinic = "clinic"
    case pharmacy = "pharmacy"
    case dentist = "dentist"
    case psychologist = "psychologist"
    case counselingCenter = "counseling_center"     // e.g. HEKS Gesundheitsberatung
    case mentalHealth = "mental_health"             // generic mental health services
    case emergencyRoom = "emergency_room"           // ER mapping for JSON
    
    // Legal
    case legalAid = "legal_aid"
    case lawyer = "lawyer"
    case notary = "notary"
    
    // Social
    case socialServices = "social_services"
    case refugeeCenter = "refugee_center"
    case integrationCenter = "integration_center"
    // Social (extended)
    case foodAssistance = "food_assistance"         // discounted groceries, social markets
    case foodBank = "food_bank"                     // free food distribution
    case secondhandShop = "secondhand_shop"         // clothing/furniture reuse
    
    // Employment
    case jobCenter = "job_center"
    case employmentAgency = "employment_agency"
    // Employment (extended)
    case careerCounseling = "career_counseling"
    
    // Education
    case school = "school"
    case university = "university"
    case languageSchool = "language_school"
    case library = "library"
    // Education/Community (extended)
    case languageCafe = "language_cafe"
    
    // Banking & Insurance
    case bank = "bank"
    case insuranceCompany = "insurance_company"
    case postOffice = "post_office"
    
    // Transport
    case trainStation = "train_station"
    case busStop = "bus_stop"
    case airport = "airport"
    
    // Community
    case communityCenter = "community_center"
    case religiousCenter = "religious_center"
    case culturalCenter = "cultural_center"
    case communityCafe = "community_cafe"
    
    // Shopping and retail (extended)
    case supermarket = "supermarket"
    case youthCenter = "youth_center"
    case restaurant = "restaurant"                  // Ukrainian kitchen, a taste of home
    case groceryStore = "grocery_store"             // shops that stock Ukrainian products
    case foodShop = "food_shop"                     // Eastern European groceries, not a Ukrainian shop
    case cafe = "cafe"

    // Free time
    case museum = "museum"
    case nature = "nature"                          // parks, animal parks, botanical gardens
    
    var localizedName: String {
        switch self {
        case .migrationOffice: return "place.category.migration_office".localized
        case .gemeinde: return "place.category.gemeinde".localized
        case .embassy: return "place.category.embassy".localized
        case .policeStation: return "place.category.police_station".localized
        case .hospital: return "place.category.hospital".localized
        case .clinic: return "place.category.clinic".localized
        case .pharmacy: return "place.category.pharmacy".localized
        case .dentist: return "place.category.dentist".localized
        case .psychologist: return "place.category.psychologist".localized
        case .counselingCenter: return "place.category.counseling_center".localized
        case .mentalHealth: return "place.category.mental_health".localized
        case .emergencyRoom: return "place.category.emergency_room".localized
        case .legalAid: return "place.category.legal_aid".localized
        case .lawyer: return "place.category.lawyer".localized
        case .notary: return "place.category.notary".localized
        case .socialServices: return "place.category.social_services".localized
        case .refugeeCenter: return "place.category.refugee_center".localized
        case .integrationCenter: return "place.category.integration_center".localized
        case .foodAssistance: return "place.category.food_assistance".localized
        case .foodBank: return "place.category.food_bank".localized
        case .secondhandShop: return "place.category.secondhand_shop".localized
        case .jobCenter: return "place.category.job_center".localized
        case .employmentAgency: return "place.category.employment_agency".localized
        case .careerCounseling: return "place.category.career_counseling".localized
        case .school: return "place.category.school".localized
        case .university: return "place.category.university".localized
        case .languageSchool: return "place.category.language_school".localized
        case .library: return "place.category.library".localized
        case .languageCafe: return "place.category.language_cafe".localized
        case .bank: return "place.category.bank".localized
        case .insuranceCompany: return "place.category.insurance_company".localized
        case .postOffice: return "place.category.post_office".localized
        case .trainStation: return "place.category.train_station".localized
        case .busStop: return "place.category.bus_stop".localized
        case .airport: return "place.category.airport".localized
        case .communityCenter: return "place.category.community_center".localized
        case .religiousCenter: return "place.category.religious_center".localized
        case .culturalCenter: return "place.category.cultural_center".localized
        case .communityCafe: return "place.category.community_cafe".localized
        case .supermarket: return "place.category.supermarket".localized
        case .youthCenter: return "place.category.youth_center".localized
        case .restaurant: return "place.category.restaurant".localized
        case .groceryStore: return "place.category.grocery_store".localized
        case .foodShop: return "place.category.food_shop".localized
        case .cafe: return "place.category.cafe".localized
        case .museum: return "place.category.museum".localized
        case .nature: return "place.category.nature".localized
        }
    }
}

/// Coordinate for map locations
struct Coordinate: Codable, Hashable {
    let latitude: Double
    let longitude: Double
    
    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }
    
    /// Convert to CLLocationCoordinate2D
    var clLocationCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Opening hours for places
struct OpeningHours: Codable, Hashable, Equatable {
    let weekday: Int // 1 = Sunday, 2 = Monday, etc.
    let openTime: Time
    let closeTime: Time
    let isClosed: Bool
    
    init(weekday: Int, openTime: Time, closeTime: Time, isClosed: Bool = false) {
        self.weekday = weekday
        self.openTime = openTime
        self.closeTime = closeTime
        self.isClosed = isClosed
    }
    
    var weekdayName: String {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.current.locale
        return formatter.weekdaySymbols[weekday - 1]
    }
}

/// Time representation
struct Time: Codable, Hashable {
    let hour: Int
    let minute: Int
    
    init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }
    
    var formatted: String {
        String(format: "%02d:%02d", hour, minute)
    }
}
