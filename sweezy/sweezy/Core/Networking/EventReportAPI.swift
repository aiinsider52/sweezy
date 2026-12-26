import Foundation

/// What can be wrong with an event: the same reasons as for a listing. Moderators see the raw value.
enum EventReportReason: String, CaseIterable, Identifiable {
    case fraud, misleading, outdated, spam

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fraud: "Шахрайство".localized
        case .misleading: "Недостовірна інформація".localized
        case .outdated: "journey.event.report.outdated".localized
        case .spam: "Спам".localized
        }
    }
}

extension APIClient {
    private struct EventReportPayload: Encodable {
        let reason: String
    }

    static func eventReportRequest(id: String, reason: EventReportReason) throws -> URLRequest {
        var request = URLRequest(url: url("events/\(id)/report"), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(EventReportPayload(reason: reason.rawValue))
        return request
    }

    /// Reporting the same event again is fine: the server keeps the first report.
    static func reportEvent(id: String, reason: EventReportReason) async throws {
        let (data, response) = try await authorizedData(for: eventReportRequest(id: id, reason: reason), context: "event_report")
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw APIErrorText.error(domain: "API", status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
        }
    }

    /// Why the report did not go through, in words for the person who sent it.
    static func eventReportFailure(_ error: Error) -> String {
        let error = error as NSError
        guard error.domain == "API" else { return "journey.event.report.failed".localized }
        let isOwn = (error.userInfo["api.detail"] as? String)?.contains("your own event") == true
        return isOwn ? "journey.event.report.own".localized : error.localizedDescription
    }
}
