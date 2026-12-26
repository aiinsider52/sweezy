#if DEBUG
import SwiftUI

/// Every state of the plans screen and the boost card with a made-up App Store and server (`UITEST_PLANS`).
/// Dates are counted from today, so the samples never run out.
struct BusinessPlansUITestHost: View {
    let state: String
    let profile: BusinessProfile?
    @StateObject private var growth: BusinessGrowthModel
    @StateObject private var store: BusinessStoreManager

    init(state: String, profile: BusinessProfile?) {
        self.state = state
        self.profile = profile
        _growth = StateObject(wrappedValue: {
            let growth = BusinessGrowthModel()
            growth.plan = Self.plan(state)
            return growth
        }())
        _store = StateObject(wrappedValue: BusinessStoreManager(
            sampleShelf: Self.shelf(state), purchases: { _ in [] }, userID: { nil }, appTransaction: { "sample" },
            sendClaim: { _ in
                guard let plan = Self.plan("boost_done") else { throw URLError(.badServerResponse) }
                return plan
            }
        ))
    }

    private var width: CGFloat? { ProcessInfo.processInfo.environment["UITEST_WIDTH"].flatMap(Double.init).map { CGFloat($0) } }

    var body: some View {
        content
            .frame(maxWidth: width ?? .infinity)
            // Apple's page is never opened from a test.
            .environment(\.openURL, OpenURLAction { _ in .handled })
    }

    @ViewBuilder private var content: some View {
        if state.hasPrefix("boost"), let profile {
            ScrollView {
                BusinessPromotionPanel(growth: growth, store: store, profile: profile, openPublicPage: {}, openPlans: {}, editProfile: {}).padding(20)
            }
            .background { JourneyPageBackground(isCalm: true).ignoresSafeArea() }
        } else {
            // As in the app: the plans open as a sheet.
            Color.clear.sheet(isPresented: .constant(true)) {
                BusinessPlansView(growth: growth, store: store)
                    .frame(maxWidth: width ?? .infinity)
                    .environment(\.openURL, OpenURLAction { _ in .handled })
            }
        }
    }

    // MARK: Samples

    private static func shelf(_ state: String) -> BusinessShelf {
        guard state != "empty" else { return BusinessShelf(storefront: "CHE") }
        typealias ID = BusinessStoreManager.ProductID
        let format = Decimal.FormatStyle.Currency(code: "CHF", locale: Locale(identifier: "de_CH"))
        let prices: [String: Decimal] = [ID.pro: 19, ID.proYearly: 190, ID.business: 29, ID.businessYearly: 290, ID.boost: 9]
        var shelf = BusinessShelf(storefront: "CHE", isTrialEligible: !["normal", "used_apple", "current_trial", "current_business"].contains(state))
        for (id, price) in prices {
            shelf.items[id] = BusinessStoreItem(id: id, price: price, displayPrice: price.formatted(format), format: format, trialDays: id == ID.boost ? nil : 14)
        }
        let end = day(state == "current_trial" ? 11 : 24)
        if state == "current_trial" {
            shelf.renewal = BusinessRenewal(productID: ID.pro, nextProductID: ID.pro, renewsAt: end, willAutoRenew: true, nextPrice: Decimal(string: "3.8")?.formatted(format))
        } else if state == "current_business" {
            shelf.renewal = BusinessRenewal(productID: ID.business, nextProductID: ID.business, renewsAt: end, willAutoRenew: true, nextPrice: Decimal(29).formatted(format))
        }
        return shelf
    }

    private static func day(_ count: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = BusinessPlanDates.zurich
        return calendar.date(byAdding: .day, value: count, to: calendar.startOfDay(for: Date())) ?? Date()
    }

    private static func plan(_ state: String) -> BusinessPlanInfo? {
        let tier = state == "current_business" ? "business" : state == "current_trial" ? "pro" : "free"
        let stamp = { (days: Int) in ISO8601DateFormatter().string(from: day(days)) }
        var json: [String: Any] = [
            "plan": tier, "effective_plan": tier, "is_boosted": state == "boost_done", "usage": [:], "product_ids": [],
            "limits": [
                "services": 3, "offers": 0, "quick_replies": 5, "stats_days": 7, "documents": tier != "free",
                "ai_receptionist": tier == "business", "team_members": 0
            ],
            "trial_used": state == "normal", "ai_replies": ["used": 42, "limit": 300],
            "free_boost": [
                "days": 3, "contact_required": state == "boost_contact",
                "state": ["boost_used", "boost_done"].contains(state) ? "used" : state == "boost_pending" ? "needs_approval" : "available"
            ]
        ]
        if tier != "free" {
            json["plan_source"] = "apple"
            json["billing_period"] = "month"
            json["plan_expires_at"] = stamp(state == "current_trial" ? 11 : 24)
            if state == "current_trial" { json["plan_offer"] = "trial" }
        }
        if state == "boost_done" { json["boost_until"] = stamp(3) }
        if state == "launch" {
            let offers = [
                ("sweezy_business_pro_monthly", "START80PRO", 80, 60, "3.80"), ("sweezy_business_max_monthly", "START80BIZ", 80, 60, "5.80"),
                ("sweezy_business_pro_yearly", "START90PROYEAR", 90, 30, "19.00"), ("sweezy_business_max_yearly", "START90BIZYEAR", 90, 30, "29.00")
            ]
            json["launch_offer"] = ["items": offers.map { id, code, percent, days, amount in
                [
                    "product_id": id, "code": code, "percent": percent, "ends_at": stamp(days),
                    "redeem_url": "https://apps.apple.com/redeem?ctx=offercodes&id=0&code=\(code)",
                    "prices": ["CHE": ["amount": amount, "currency": "CHF"]]
                ]
            }]
        }
        return (try? JSONSerialization.data(withJSONObject: json)).flatMap { try? ChatAPI.decoder.decode(BusinessPlanInfo.self, from: $0) }
    }
}
#endif
