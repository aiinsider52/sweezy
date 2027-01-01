//
//  LocalizationServiceTests.swift
//  sweezyTests
//
//  Created by AI assistant on 15.01.2025.
//

import XCTest
@testable import sweezy

@MainActor
final class LocalizationServiceTests: XCTestCase {
    
    var localizationService: LocalizationService!
    private var saved: [String: Any?] = [:]
    
    override func setUp() {
        super.setUp()
        saved = Dictionary(uniqueKeysWithValues: ["selected_locale", "AppleLanguages"].map { ($0, UserDefaults.standard.object(forKey: $0)) })
        localizationService = LocalizationService()
    }
    
    override func tearDown() {
        localizationService = nil
        // The language belongs to the app the tests run in.
        saved.forEach { UserDefaults.standard.set($1, forKey: $0) }
        super.tearDown()
    }
    
    func testAvailableLanguages() {
        // Given
        let expectedLanguageCodes = ["uk", "en", "de"]
        
        // When
        let availableLanguages = localizationService.availableLanguages
        
        // Then
        XCTAssertEqual(availableLanguages.count, 3)
        for lang in availableLanguages {
            XCTAssertTrue(expectedLanguageCodes.contains(lang.code))
        }
    }
    
    func testSetLocale() {
        // Given
        let newLocale = Locale(identifier: "en")
        
        // When
        localizationService.setLocale(newLocale)
        
        // Then
        XCTAssertEqual(localizationService.currentLocale.identifier, "en")
        
        // Verify UserDefaults was updated
        let savedLocale = UserDefaults.standard.string(forKey: "selected_locale")
        XCTAssertEqual(savedLocale, "en")
    }
    
    func testLocalizedStringReturnsKey() {
        // Given a non-existent key
        let key = "non.existent.key"
        
        // When
        let result = localizationService.localizedString(for: key)
        
        // Then it should return the key itself or a default value
        XCTAssertTrue(result == key || result.isEmpty == false)
    }
    
    func testLocalizedStringWithArguments() {
        // Given a format string (assuming it exists in Localizable.strings)
        let key = "guides.reading_time"
        
        // When
        let result = localizationService.localizedString(for: key, arguments: 5)
        
        // Then it should contain the formatted number
        XCTAssertFalse(result.isEmpty)
    }
    
    func testSwitchLanguageSwitchesBundle() {
        // Given starting with Ukrainian
        localizationService.setLocale(Locale(identifier: "uk"))
        
        // When switching to German
        localizationService.setLocale(Locale(identifier: "de_CH"))
        
        // Then the locale is normalized to a supported app language
        XCTAssertEqual(localizationService.currentLocale.identifier, "de")
        
        // And localized strings should come from de.lproj
        let localizedOK = localizationService.localizedString(for: "common.ok")
        // Note: exact value depends on Localizable.strings content
        XCTAssertFalse(localizedOK.isEmpty)
    }

    /// Plan tasks are saved as text, in whichever language was on at the time.
    func testSavedTextIsShownInTheLanguageOfNow() {
        let key = "Реєстрація у громаді"
        localizationService.setLocale(Locale(identifier: "de"))
        let german = key.localized
        XCTAssertNotEqual(german, key)
        XCTAssertEqual(german.localizationKey.localized, german)
        XCTAssertEqual(key.localizationKey.localized, german)

        localizationService.setLocale(Locale(identifier: "uk"))
        XCTAssertEqual(german.localizationKey.localized, key)
        XCTAssertEqual(key.localizationKey, key)
        XCTAssertEqual("Мій власний крок".localizationKey, "Мій власний крок")
    }
}
