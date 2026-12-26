import Foundation
import Testing
@testable import sweezy

struct EventReportTests {
    private func refusal(_ status: Int, _ detail: String) -> Error {
        APIErrorText.error(domain: "API", status: status, data: Data(#"{"detail": "\#(detail)"}"#.utf8))
    }

    @Test func reportGoesToTheEvent() throws {
        let request = try APIClient.eventReportRequest(id: "e-1", reason: .misleading)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path.hasSuffix("/api/v1/events/e-1/report") == true)
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(request.httpBody)
        #expect(try JSONDecoder().decode([String: String].self, from: body) == ["reason": "misleading"])
    }

    /// The moderators sort by these words, and the server takes 2 to 40 characters.
    @Test func reasonsAreThoseOfAListing() {
        #expect(EventReportReason.allCases.map(\.rawValue) == ["fraud", "misleading", "outdated", "spam"])
        #expect(Set(EventReportReason.allCases.map(\.title)).count == 4)
    }

    @Test func failureSaysWhatWentWrong() {
        let own = APIClient.eventReportFailure(refusal(400, "You cannot report your own event"))
        let signedOut = APIClient.eventReportFailure(refusal(401, "Invalid authentication"))
        let offline = APIClient.eventReportFailure(URLError(.notConnectedToInternet))
        #expect(own == "journey.event.report.own".localized)
        #expect(signedOut == "api.error.unauthorized".localized)
        #expect(offline == "journey.event.report.failed".localized)
    }
}
