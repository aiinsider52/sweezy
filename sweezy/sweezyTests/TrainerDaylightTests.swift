import Foundation
import Testing
import UIKit
@testable import sweezy

@Suite struct TrainerDaylightTests {
    private func light(_ month: Int, _ hour: Int, _ minute: Int = 0) throws -> TrainerDaylight {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Zurich"))
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: 21, hour: hour, minute: minute)))
        return .at(date, calendar: calendar)
    }

    @Test func theRoomFollowsTheSun() throws {
        #expect(try light(12, 4) == .night)
        #expect(try light(12, 12) == .day)
        #expect(try light(12, 16, 40) == .evening)
        #expect(try light(12, 20) == .night)
        #expect(try light(6, 20) == .day)
        #expect(try light(6, 21, 30) == .evening)
        #expect(try light(6, 23, 30) == .night)
    }

    @Test func everyLightHasItsPictureAndTheMaskFits() throws {
        for light in TrainerDaylight.allCases {
            let room = try #require(UIImage(named: light.room("trainer-room-interview")), "\(light)")
            let mask = try #require(UIImage(named: "trainer-room-interview-mask"))
            #expect(abs(room.size.width / room.size.height - mask.size.width / mask.size.height) < 0.01)
        }
        for scene in TrainerScene.allCases { #expect(UIImage(named: "trainer-gift-\(scene.rawValue)") != nil, "\(scene)") }
    }

    @Test func thePictureAlwaysFillsTheStage() {
        for room in [CGSize(width: 402, height: 322), CGSize(width: 1024, height: 400), CGSize(width: 375, height: 200)] {
            let filled = TrainerRoom.filled(CGSize(width: 1490, height: 1088), room)
            #expect(filled.width >= room.width - 0.01 && filled.height >= room.height - 0.01)
        }
    }
}
