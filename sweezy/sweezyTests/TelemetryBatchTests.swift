import XCTest
@testable import sweezy

@MainActor
final class TelemetryBatchTests: XCTestCase {
    private func event(_ session: String?) -> TelemetryService.Event {
        .init(id: UUID().uuidString, ts: "2026-12-27T04:00:00.000Z", level: "info", source: "test", type: "test", message: nil, meta: session.map { ["session_id": $0] })
    }

    func testBatchesStayWithinTheLimitOfTheServer() {
        let events = (0..<120).map { _ in event("a") }
        let batches = TelemetryService.batches(of: events)
        XCTAssertEqual(batches.map(\.count), [50, 50, 20])
        XCTAssertEqual(batches.joined().map(\.id), events.map(\.id), "nothing is lost and the order stays")
    }

    func testEverySessionGetsItsOwnBatch() {
        let batches = TelemetryService.batches(of: [event("a"), event("a"), event("b"), event(nil)])
        XCTAssertEqual(batches.map(\.count), [2, 1, 1])
        XCTAssertTrue(TelemetryService.batches(of: []).isEmpty)
    }
}
