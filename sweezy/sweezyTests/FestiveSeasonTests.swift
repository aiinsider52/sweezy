import Foundation
import Testing
import UIKit
@testable import sweezy

struct FestiveSeasonTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich") ?? .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test func seasonRunsFromFirstDecemberToSeventhJanuary() {
        #expect(!FestiveSeason.isActive(on: date(2026, 11, 30, hour: 23), calendar: calendar))
        #expect(FestiveSeason.isActive(on: date(2026, 12, 1, hour: 0), calendar: calendar))
        #expect(FestiveSeason.isActive(on: date(2026, 12, 24), calendar: calendar))
        #expect(FestiveSeason.isActive(on: date(2027, 1, 7, hour: 23), calendar: calendar))
        #expect(!FestiveSeason.isActive(on: date(2027, 1, 8, hour: 0), calendar: calendar))
        #expect(!FestiveSeason.isActive(on: date(2027, 6, 15), calendar: calendar))
    }

    @Test func countdownAndYearFollowTheCalendar() {
        #expect(FestiveSeason.daysUntilNewYear(from: date(2026, 12, 21), calendar: calendar) == 11)
        #expect(FestiveSeason.daysUntilNewYear(from: date(2026, 12, 31, hour: 23), calendar: calendar) == 1)
        #expect(FestiveSeason.daysUntilNewYear(from: date(2027, 1, 3), calendar: calendar) == 0)
        #expect(FestiveSeason.newYear(for: date(2026, 12, 5), calendar: calendar) == 2027)
        #expect(FestiveSeason.newYear(for: date(2027, 1, 5), calendar: calendar) == 2027)
        #expect(FestiveSeason.seasonStartYear(for: date(2027, 1, 5), calendar: calendar) == 2026)
    }

    @Test func leavesTurnToSnowAndPeopleKeepTheirColours() {
        let leaf = WinterRecolor.winter(SIMD3(0.45, 0.62, 0.22))
        #expect(leaf.min() > 0.7)
        #expect(leaf.max() - leaf.min() < 0.15)
        for kept in [SIMD3<Float>(0.85, 0.62, 0.48), SIMD3(0.75, 0.15, 0.15), SIMD3(0.25, 0.45, 0.85), SIMD3(0.08, 0.08, 0.09)] {
            let change = WinterRecolor.winter(kept) - kept
            #expect(max(change.max(), -change.min()) < 0.08)
        }
    }

    @Test func paintedWinterPicturesAreInTheAppWithTheShapeOfTheOriginal() throws {
        for name in WinterRecolor.painted {
            let original = try #require(UIImage(named: name), "\(name)")
            let winter = try #require(UIImage(named: name + "-winter"), "\(name)-winter")
            let shape: CGFloat = winter.size.width / winter.size.height
            let originalShape: CGFloat = original.size.width / original.size.height
            #expect(abs(shape - originalShape) < 0.02, "\(name)")
        }
    }

    @Test func ukrainianPluralsHaveThreeForms() {
        #expect(FestiveSeason.pluralCategory(1, languageCode: "uk") == .one)
        #expect(FestiveSeason.pluralCategory(21, languageCode: "uk") == .one)
        #expect(FestiveSeason.pluralCategory(3, languageCode: "uk") == .few)
        #expect(FestiveSeason.pluralCategory(24, languageCode: "uk") == .few)
        #expect(FestiveSeason.pluralCategory(11, languageCode: "uk") == .many)
        #expect(FestiveSeason.pluralCategory(14, languageCode: "uk") == .many)
        #expect(FestiveSeason.pluralCategory(25, languageCode: "uk") == .many)
        #expect(FestiveSeason.pluralCategory(1, languageCode: "de") == .one)
        #expect(FestiveSeason.pluralCategory(2, languageCode: "en") == .many)
    }

    @Test func picksRunningChristmasMarketsSoonestEndingFirst() throws {
        func event(_ id: String, _ title: String, _ description: String, ends: String) throws -> EventListing {
            let json = #"{"id":"\#(id)","title":"\#(title)","description":"\#(description)","canton":"ZH","city":"Zürich","category":"culture","contact_type":"website","organizer_name":"X","starts_at":"2026-11-20T09:00:00Z","ends_at":"\#(ends)"}"#
            return try JSONDecoder().decode(EventListing.self, from: Data(json.utf8))
        }
        let now = date(2026, 12, 21)
        let events = [
            try event("a", "Wienachtsmärt Zürich", "Stände und Glühwein", ends: "2026-12-24T20:00:00Z"),
            try event("b", "Sternenmarkt Bern", "", ends: "2026-12-23T20:00:00Z"),
            try event("c", "Jazz night", "Konzert", ends: "2026-12-30T22:00:00Z"),
            try event("d", "Adventsmarkt Basel", "", ends: "2026-12-20T20:00:00Z"),
            try event("e", "Свято", "Різдвяний ярмарок для громади", ends: "2027-01-06T18:00:00Z")
        ]
        let markets = FestiveSeason.christmasMarkets(in: events, now: now)
        #expect(markets.map(\.id) == ["b", "a", "e"])
    }

    @Test func closuresCoverEveryCountryWithWeekdaysFromTheDate() {
        for country in ResidenceCountry.allCases {
            let rows = FestiveClosures.rows(for: country)
            #expect(rows.count == (country == .switzerland ? 7 : 6))
            #expect(rows.first?.day == 24 && rows.first?.status == .shortDay)
            #expect(rows.contains { $0.month == 1 && $0.day == 1 && $0.status == .dayOff })
        }
        let christmas = FestiveClosures.rows(for: .germany)[1].date(seasonStartYear: 2026, calendar: calendar)
        #expect(calendar.component(.weekday, from: christmas) == 6) // 25.12.2026 is a Friday
        let epiphany = FestiveClosures.rows(for: .austria)[5].date(seasonStartYear: 2026, calendar: calendar)
        #expect(calendar.component(.year, from: epiphany) == 2027)
    }

    @Test func calendarExportIsAllDayAndEscaped() {
        let ics = FestiveClosures.icsCalendar(for: .switzerland, seasonStartYear: 2026, calendarName: "Feiertage, CH", now: date(2026, 12, 21))
        #expect(ics.hasPrefix("BEGIN:VCALENDAR\r\n"))
        #expect(ics.hasSuffix("END:VCALENDAR\r\n"))
        #expect(ics.components(separatedBy: "BEGIN:VEVENT").count == 8)
        #expect(ics.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        #expect(ics.contains("DTSTART;VALUE=DATE:20261224\r\nDTEND;VALUE=DATE:20261225"))
        #expect(ics.contains("DTSTART;VALUE=DATE:20270102"))
        #expect(ics.contains("X-WR-CALNAME:Feiertage\\, CH"))
    }
}
