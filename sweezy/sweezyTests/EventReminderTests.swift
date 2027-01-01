import Foundation
import Testing
@testable import sweezy

/// The reminder of an event says "tomorrow", so it has to come on the day before.
struct EventReminderTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich") ?? .current
        return calendar
    }()

    private func december(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    private func reminder(for moment: Date, now: Date? = nil) -> Date? {
        EventReminder.date(for: moment, now: now ?? december(1, 12), calendar: calendar)
    }

    @Test func eveningEventsAreRememberedTheEveningBefore() {
        #expect(reminder(for: december(31, 22)) == december(30, 20))
        #expect(reminder(for: december(31, 21)) == december(30, 20))
        #expect(reminder(for: december(31, 20, 45)) == december(30, 20, 45), "not quiet yet: the same hour")
        #expect(reminder(for: december(31, 14, 30)) == december(30, 14, 30))
    }

    @Test func earlyEventsAreRememberedTheMorningBefore() {
        #expect(reminder(for: december(31, 7)) == december(30, 9))
        #expect(reminder(for: december(32, 0, 30)) == december(31, 9), "half past midnight on 1 January")
    }

    @Test func everyHourStaysOnTheDayBeforeAndIsNotMovedAgain() throws {
        for hour in 0..<24 {
            let date = try #require(reminder(for: december(20, hour)))
            #expect(calendar.isDate(date, inSameDayAs: december(19, 12)), "\(hour):00")
            #expect(QuietHours.awake(date, calendar: calendar) == date, "\(hour):00")
        }
    }

    @Test func whatIsOverIsNotSet() {
        #expect(reminder(for: december(31, 22), now: december(30, 19, 59)) == december(30, 20))
        #expect(reminder(for: december(31, 22), now: december(30, 20, 30)) == nil)
        #expect(reminder(for: december(31, 8), now: december(30, 8, 30)) == december(30, 9), "nine o'clock is still ahead")
        #expect(reminder(for: december(31, 14), now: december(31, 10)) == nil)
    }
}
