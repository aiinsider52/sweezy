import XCTest
@testable import sweezy

@MainActor
final class ChatSocketServiceTests: XCTestCase {
    /// The pause between attempts used to vanish once a connection failed, so the app
    /// asked again hundreds of times a second for as long as the server was away.
    func testUnreachableServerIsRetriedWithPauses() async throws {
        var attempts = 0
        let service = ChatSocketService(makeRequest: {
            attempts += 1
            return URLRequest(url: URL(string: "ws://127.0.0.1:9")!)
        })
        let start = ContinuousClock.now
        service.connect()
        // The second attempt comes after 1.7 seconds, later on a busy machine.
        while attempts < 2, ContinuousClock.now - start < .seconds(30) { try await Task.sleep(for: .milliseconds(100)) }
        let untilSecond = ContinuousClock.now - start
        service.disconnect()
        XCTAssertEqual(attempts, 2, "It should keep trying, one attempt at a time")
        XCTAssertGreaterThan(untilSecond, .seconds(1), "There has to be a pause between two attempts")

        let afterDisconnect = attempts
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(attempts, afterDisconnect, "Nothing may reconnect after signing out")
    }
}
