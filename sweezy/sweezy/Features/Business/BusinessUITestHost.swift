import SwiftUI

/// DEBUG-only entry points used by UI tests and screenshot runs (`UITESTS=1`).
struct BusinessUITestHost: View {
    enum Screen {
        case onboarding
        case registration
        case plans
        case page(String)
        case dashboard
        case service
        /// Any other form of the business by its name, with sample data around it.
        case form(String)
    }

    let screen: Screen
    @StateObject private var model = BusinessProViewModel()
    @StateObject private var growth = BusinessGrowthModel()
    @StateObject private var mode = BusinessModeStore()
    @State private var showsForm = false

    private static var sampleProfile: BusinessProfile? {
        let page: [String: Any] = [
            "user_id": "owner", "display_name": "Салон Олена", "description": "", "category": "beauty", "canton": "ZH",
            "country_code": "CH", "city": "Zürich", "service_area": [], "languages": ["uk"], "delivery_modes": ["onsite"],
            "status": "approved", "is_verified": false, "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-01T10:00:00Z"
        ]
        return (try? JSONSerialization.data(withJSONObject: page)).flatMap { try? ChatAPI.decoder.decode(BusinessProfile.self, from: $0) }
    }

    init(screen: Screen) {
        self.screen = screen
        #if DEBUG
        // Local seed backends hand UI tests a session for a test business owner.
        let environment = ProcessInfo.processInfo.environment
        if case .dashboard = screen, let token = environment["UITEST_ACCESS_TOKEN"], let userID = environment["UITEST_USER_ID"] {
            try? KeychainStore.save(token, for: "access_token")
            try? KeychainStore.save(userID, for: "user_id")
        }
        if case .service = screen { URLProtocol.registerClass(BusinessServiceStubServer.self) }
        if case .form = screen { URLProtocol.registerClass(BusinessEchoServer.self) }
        #endif
    }

    var body: some View {
        switch screen {
        case .onboarding: BusinessOnboardingFlow(model: model)
        case .registration: BusinessRegistration().environmentObject(mode)
        case .plans:
            #if DEBUG
            if let state = ProcessInfo.processInfo.environment["UITEST_PLANS"] {
                BusinessPlansUITestHost(state: state, profile: Self.sampleProfile)
            } else {
                BusinessPlansView(growth: growth)
            }
            #else
            BusinessPlansView(growth: growth)
            #endif
        case .page(let id): BusinessPageView(businessID: id)
        case .dashboard: MarketplaceProDashboardView(dashboard: nil, listings: []) { _ in }
        case .service:
            Color.clear
                .onAppear {
                    model.profile = Self.sampleProfile
                    #if DEBUG
                    if ProcessInfo.processInfo.environment["UITEST_PLAN_FULL"] == "1" {
                        model.services = [BusinessServiceStubServer.service].compactMap { $0 }
                        growth.plan = BusinessServiceStubServer.fullPlan
                    }
                    #endif
                    showsForm = true
                }
                .sheet(isPresented: $showsForm) { BusinessServiceEditor(model: model, growth: growth, listings: []) }
        case .form(let name):
            #if DEBUG
            NavigationStack {
                Color.clear
                    .navigationDestination(isPresented: Binding(get: { showsForm && name == "receptionist" }, set: { showsForm = $0 })) {
                        AIReceptionistSettingsView(model: model)
                    }
            }
            .onAppear {
                guard !showsForm else { return }
                model.profile = Self.sampleProfile
                BusinessSample.fill(model, growth)
                mode.model.profile = Self.sampleProfile
                BusinessSample.fill(mode.model, mode.growth)
                showsForm = true
            }
            .sheet(isPresented: Binding(get: { showsForm && name != "receptionist" }, set: { showsForm = $0 })) { sample(name) }
            #endif
        }
    }

    #if DEBUG
    @ViewBuilder private func sample(_ name: String) -> some View {
        switch name {
        case "service": BusinessServiceEditor(model: model, growth: growth, listings: [], editing: model.services.last)
        case "booking": BusinessBookingEditor(model: model, bookings: model.bookings, day: BusinessSample.day)
        case "cabinet": NavigationStack { BusinessListPage(page: .services) }.environmentObject(mode)
        case "client": BusinessClientEditor(model: model)
        case "reply": BusinessQuickReplyEditor(model: model, growth: growth)
        case "team": BusinessTeamEditor(model: model, growth: growth)
        case "hours": BusinessAvailabilityEditor(model: model)
        case "document": BusinessDocumentEditor(model: model)
        case "offer": BusinessOfferEditor(growth: growth, editing: nil, profile: model.profile)
        case "review": if let review = growth.reviews.first { BusinessReviewReplyEditor(growth: growth, review: review) }
        default: Text(verbatim: "?")
        }
    }
    #endif
}

#if DEBUG
/// A small salon with everything a form can lean on.
@MainActor private enum BusinessSample {
    /// A Tuesday far enough away to stay in the future.
    static var day: Date {
        Calendar.current.nextDate(after: Date().addingTimeInterval(7 * 86_400), matching: DateComponents(hour: 0, weekday: 3), matchingPolicy: .nextTime) ?? Date()
    }

    static func fill(_ model: BusinessProViewModel, _ growth: BusinessGrowthModel) {
        let stamp = ["business_user_id": "owner", "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-01T10:00:00Z"]
        func made<Item: Decodable>(_ rows: [[String: Any]]) -> [Item] {
            rows.enumerated().compactMap { index, row in
                let row = row.merging(stamp) { own, _ in own }.merging(["id": "\(index)"]) { own, _ in own }
                return (try? JSONSerialization.data(withJSONObject: row)).flatMap { try? ChatAPI.decoder.decode(Item.self, from: $0) }
            }
        }
        func service(_ title: String, _ minutes: Int, _ price: Int, upTo upper: Int? = nil) -> [String: Any] {
            ["title": title, "description": "", "category": "beauty", "duration_minutes": minutes, "price_cents": price, "price_to_cents": upper ?? NSNull(),
             "currency": "CHF", "delivery_mode": "onsite", "buffer_minutes": 0, "is_active": true]
        }
        model.services = made([service("Стрижка", 45, 6500), service("Манікюр", 90, 8000), service("Фарбування", 150, 14000, upTo: 22000)])
        model.clients = made(["Марія Коваль", "Анна Шевчук", "Ігор Бондар"].map { ["display_name": $0, "tags": [], "notes": "", "booking_count": 2, "completed_count": 1, "total_spend_cents": 0] })
        let formatter = ISO8601DateFormatter(), opening = day.addingTimeInterval(9 * 3600)
        model.bookings = made([[
            "customer_name": "Анна Шевчук", "starts_at": formatter.string(from: opening), "ends_at": formatter.string(from: opening.addingTimeInterval(5400)),
            "status": "confirmed", "notes": "", "currency": "CHF", "reminder_minutes": 1440
        ]])
        model.availability = (0..<5).flatMap { weekday in
            [("09:00", "12:30"), ("13:30", "18:00")].map { BusinessAvailabilityRule(id: "\(weekday)\($0.0)", weekday: weekday, startTime: $0.0, endTime: $0.1, isActive: true) }
        }
        model.aiSettings.aiAllowedLanguages = ["uk", "de"]
        model.aiSettings.aiGreeting = "Вітаю в салоні! Підкажу ціни та вільний час."
        growth.reviews = made([[
            "author_name": "Марія Коваль", "rating": 5, "status": "published",
            "text": "Дуже затишно й акуратно, стрижка тримає форму вже місяць."
        ]])
    }
}

/// Answers every form with what it has sent, as the server does when nothing is wrong. Reading fails.
private final class BusinessEchoServer: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.path.contains("/business/") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 65_536)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(buffer, count: count) }
            stream.close()
        }
        let sent = try? JSONSerialization.jsonObject(with: body)
        let made: [String: Any] = [
            "id": "new", "business_user_id": "owner", "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-01T10:00:00Z",
            "category": "beauty", "currency": "CHF", "buffer_minutes": 0, "booking_count": 0, "completed_count": 0, "total_spend_cents": 0, "status": "invited", "number": "SW-1", "total_cents": 0, "sort_order": 0, "is_active": true,
            "reply": "Стрижка коштує 65 CHF і триває 45 хвилин. Записати тебе на п’ятницю?", "generated_by_ai": true,
            "should_handoff": String(decoding: body, as: UTF8.self).contains("гроші"),
            "detected_language": "uk", "lead_summary": "", "suggested_status": "replied", "missing_information": [],
            "author_name": "Марія Коваль", "rating": 5, "text": "Дуже затишно й акуратно, стрижка тримає форму вже місяць.", "owner_reply": "Дякую!"
        ]
        var answer: Any = made
        if let row = sent as? [String: Any] {
            // The answer to a review does not change what the customer wrote.
            answer = made.merging(url.path.contains("/reviews/") ? [:] : row) { _, own in own }
        }
        if let rows = sent as? [[String: Any]] { answer = rows.enumerated().map { index, row in row.merging(["id": "\(index)"]) { own, _ in own } } }
        let isReading = request.httpMethod == nil || request.httpMethod == "GET"
        guard let data = try? JSONSerialization.data(withJSONObject: answer),
              let response = HTTPURLResponse(url: url, statusCode: isReading ? 500 : 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// Stands in for the server when the form for a new service is tested: the first try is refused, the next one goes through.
private final class BusinessServiceStubServer: URLProtocol {
    private static let answer = """
    {"id": "service", "business_user_id": "owner", "listing_id": null, "title": "Стрижка", "description": "", "category": "beauty",
     "duration_minutes": 60, "price_cents": null, "price_to_cents": null, "currency": "CHF", "delivery_mode": "onsite", "buffer_minutes": 0,
     "is_active": true, "created_at": "2026-12-01T10:00:00Z", "updated_at": "2026-12-01T10:00:00Z"}
    """
    private static let refusal = #"{"detail": {"code": "business_service_limit", "limit": 3, "plan": "free"}}"#
    private static let plan = """
    {"plan": "free", "effective_plan": "free", "is_boosted": false, "usage": {}, "product_ids": [],
     "limits": {"services": 1, "offers": 1, "quick_replies": 3, "stats_days": 7, "documents": false, "ai_receptionist": false, "team_members": 0}}
    """
    nonisolated(unsafe) private static var tries = 0

    static var service: BusinessServiceItem? { try? ChatAPI.decoder.decode(BusinessServiceItem.self, from: Data(answer.utf8)) }
    static var fullPlan: BusinessPlanInfo? { try? ChatAPI.decoder.decode(BusinessPlanInfo.self, from: Data(plan.utf8)) }

    override class func canInit(with request: URLRequest) -> Bool {
        request.httpMethod == "POST" && request.url?.path.hasSuffix("/business/services") == true
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.tries += 1
        let isRefused = Self.tries == 1
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: isRefused ? 409 : 201, httpVersion: nil, headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((isRefused ? Self.refusal : Self.answer).utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
