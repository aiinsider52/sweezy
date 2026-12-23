import XCTest
@testable import sweezy

final class EventScheduleTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return calendar
    }()

    private func date(_ day: Int, _ month: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private let bellevue = """
    Новий ярмарок біля Оперного театру. Головна родзинка — адвентський вінок.

    Коли: 19 листопада – 23 грудня 2026
    Години: Пн–Сб 11:00–22:00, Нд 11:00–20:00
    Вхід: вільний
    Розклад може змінюватись — перевір на офіційній сторінці перед поїздкою.
    """

    func testSplitsLeadHoursAndNote() {
        // Monday 21 December 2026.
        let parts = EventDescriptionParts(description: bellevue, now: date(21, 12, 15), calendar: calendar)
        XCTAssertEqual(parts.lead, "Новий ярмарок біля Оперного театру. Головна родзинка — адвентський вінок.")
        XCTAssertEqual(parts.hours.map(\.label), ["Пн–Сб", "Нд"])
        XCTAssertEqual(parts.hours.map(\.value), ["11:00–22:00", "11:00–20:00"])
        XCTAssertEqual(parts.hours.map(\.isToday), [true, false])
        XCTAssertEqual(parts.note, "Розклад може змінюватись — перевір на офіційній сторінці перед поїздкою.")
    }

    func testOpenStatusFollowsTodaysRow() {
        let parts = EventDescriptionParts(description: bellevue, now: date(21, 12, 15), calendar: calendar)
        XCTAssertEqual(parts.todayStatus(now: date(21, 12, 9), calendar: calendar), .opensAt(EventClockTime(hour: 11, minute: 0)))
        XCTAssertEqual(parts.todayStatus(now: date(21, 12, 15), calendar: calendar), .openUntil(EventClockTime(hour: 22, minute: 0)))
        XCTAssertEqual(parts.todayStatus(now: date(21, 12, 23), calendar: calendar), .closedNow)
        // Sunday 20 December uses the "Нд" row.
        XCTAssertEqual(parts.todayStatus(now: date(20, 12, 15), calendar: calendar), .openUntil(EventClockTime(hour: 20, minute: 0)))
    }

    func testDateRowsOverrideTheWeekday() {
        let rows = "Пн–Сб 11:00–22:00, Нд 11:00–20:00; 24.12 до 16:00; 25.12 зачинено"
        let parts = EventDescriptionParts(lead: "", hours: EventHoursRow.rows(from: rows, now: date(24, 12, 12), calendar: calendar))
        XCTAssertEqual(parts.hours.map(\.label), ["Пн–Сб", "Нд", "24.12", "25.12"])
        XCTAssertEqual(parts.hours.first(where: \.isToday)?.label, "24.12")
        XCTAssertEqual(parts.todayStatus(now: date(24, 12, 12), calendar: calendar), .openUntil(EventClockTime(hour: 16, minute: 0)))
        XCTAssertEqual(parts.todayStatus(now: date(24, 12, 17), calendar: calendar), .closedNow)
        XCTAssertEqual(parts.todayStatus(now: date(25, 12, 12), calendar: calendar), .closedToday)
    }

    func testWrappingRangesAndListedTimes() {
        let wrap = EventHoursRow.rows(from: "Нд–Ср 11:00–21:00, Чт–Сб 11:00–22:00", now: date(20, 12, 12), calendar: calendar)
        XCTAssertEqual(wrap[0].weekdays, [1, 2, 3, 4])
        XCTAssertEqual(wrap[1].weekdays, [5, 6, 7])
        XCTAssertTrue(wrap[0].isToday)

        let shows = EventHoursRow.rows(from: "Виступи: Пн–Чт 17:30, 18:30; Пт 17:30, 18:30, 19:30", now: date(21, 12, 12), calendar: calendar)
        XCTAssertEqual(shows.map(\.value), ["17:30, 18:30", "17:30, 18:30, 19:30"])
        XCTAssertEqual(shows.map(\.label), ["Виступи: Пн–Чт", "Пт"])
        // Show times are not opening hours, so there is no open/closed line.
        XCTAssertNil(EventDescriptionParts(lead: "", hours: shows).todayStatus(now: date(21, 12, 12), calendar: calendar))
    }

    func testPlainDescriptionIsKeptAsIs() {
        let parts = EventDescriptionParts(description: "Зустріч громади.\nПриходьте з дітьми.")
        XCTAssertEqual(parts.lead, "Зустріч громади.\nПриходьте з дітьми.")
        XCTAssertTrue(parts.hours.isEmpty)
        XCTAssertNil(parts.note)
    }
}
