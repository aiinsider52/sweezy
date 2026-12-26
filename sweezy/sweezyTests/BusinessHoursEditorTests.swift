import Foundation
import Testing
@testable import sweezy

/// The time pickers have no limits, so the form has to stand hours that make no sense yet.
struct BusinessHoursEditorTests {
    private func windows(_ draft: BusinessHoursDraft) -> [String] {
        draft.payload.filter { $0.weekday == 0 }.map { "\($0.startTime)-\($0.endTime)" }
    }

    private func draft(_ start: Int, _ end: Int, rest: Range<Int>? = nil) -> BusinessHoursDraft {
        var draft = BusinessHoursDraft()
        draft.change(0) { $0.start = start; $0.end = end; $0.rest = rest }
        return draft
    }

    @Test func startAtOrAfterTheEndIsShownAsTyped() {
        let late = draft(1140, 1080), night = draft(1080, 120), empty = draft(600, 600)
        #expect(windows(late) == ["19:00-18:00"])
        #expect(windows(night) == ["18:00-02:00"])
        #expect(windows(empty) == ["10:00-10:00"])
        for draft in [late, night, empty] {
            #expect(draft.problem == .hours && draft.weekMinutes == 0, "it cannot be saved")
            #expect(draft.payload.count == 5, "no day gets lost while the time is being changed")
        }
    }

    @Test func breakOutsideTheDayIsShownAsTyped() {
        let before = draft(840, 1080, rest: 720..<780), after = draft(540, 720, rest: 780..<840), across = draft(540, 750, rest: 720..<780)
        #expect(windows(before) == ["14:00-12:00", "13:00-18:00"])
        #expect(windows(after) == ["09:00-13:00", "14:00-12:00"])
        #expect(windows(across) == ["09:00-12:00", "13:00-12:30"])
        #expect([before, after, across].allSatisfy { $0.problem == .hours && $0.weekMinutes == 0 })
    }

    @Test func rightHoursAreSentAsBefore() {
        #expect(windows(draft(540, 1080)) == ["09:00-18:00"])
        #expect(windows(draft(540, 1080, rest: 720..<780)) == ["09:00-12:00", "13:00-18:00"])
    }
}
