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
        service.connect()
        try await Task.sleep(for: .seconds(4))
        service.disconnect()
        XCTAssertGreaterThanOrEqual(attempts, 2, "It should keep trying")
        XCTAssertLessThanOrEqual(attempts, 3, "Attempts come after 1.7 and 2.9 seconds")

        let afterDisconnect = attempts
        try await Task.sleep(for: .seconds(2))
        XCTAssertEqual(attempts, afterDisconnect, "Nothing may reconnect after signing out")
    }
}
