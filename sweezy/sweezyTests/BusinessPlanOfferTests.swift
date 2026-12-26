import Foundation
import Testing
@testable import sweezy

/// Which offer a card may show. A wrong price is worse than no price, so every doubt hides the launch price.
@MainActor
struct BusinessPlanOfferTests {
    private typealias ID = BusinessStoreManager.ProductID
    private let january = ISO8601DateFormatter().date(from: "2027-01-10T09:00:00Z")!

    // MARK: Sample data

    private func plan(
        _ tier: String = "free", source: String? = nil, period: String? = nil, offer: String? = nil,
        trialUsed: Bool = false, launch: [String: Any]? = nil
    ) throws -> BusinessPlanInfo {
        var json: [String: Any] = [
            "plan": tier, "effective_plan": tier, "is_boosted": false, "usage": [:], "product_ids": [], "trial_used": trialUsed,
            "limits": ["services": 3, "offers": 0, "quick_replies": 5, "stats_days": 7, "documents": false, "ai_receptionist": tier == "business", "team_members": 0]
        ]
        if tier != "free" { json["plan_expires_at"] = "2027-03-24T10:00:00Z" }
        json["plan_source"] = source
        json["billing_period"] = period
        json["plan_offer"] = offer
        json["launch_offer"] = launch
        return try ChatAPI.decoder.decode(BusinessPlanInfo.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func launch(
        _ id: String = ID.pro, amount: String = "3.80", currency: String = "CHF", percent: Int = 80,
        url: String = "https://apps.apple.com/redeem?ctx=offercodes&id=1&code=START80PRO", endsAt: String = "2027-02-28T23:00:00Z"
    ) -> [String: Any] {
        ["items": [[
            "product_id": id, "code": "START80PRO", "percent": percent, "ends_at": endsAt, "redeem_url": url,
            "prices": ["CHE": ["amount": amount, "currency": currency]]
        ]]]
    }

    private func item(_ id: String, _ price: Decimal, trialDays: Int? = 14) -> BusinessStoreItem {
        let format = Decimal.FormatStyle.Currency(code: "CHF", locale: Locale(identifier: "de_CH"))
        return BusinessStoreItem(id: id, price: price, displayPrice: price.formatted(format), format: format, trialDays: trialDays)
    }

    private func shelf(eligible: Bool = true, storefront: String? = "CHE", renewal: BusinessRenewal? = nil) -> BusinessShelf {
        let items = [item(ID.pro, 19), item(ID.proYearly, 190), item(ID.business, 29), item(ID.businessYearly, 290)]
        return BusinessShelf(items: Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) }), storefront: storefront, isTrialEligible: eligible, renewal: renewal)
    }

    private func renewal(_ id: String, next: String? = nil, renews: Bool = true, price: String? = nil) -> BusinessRenewal {
        BusinessRenewal(productID: id, nextProductID: next ?? id, renewsAt: january, willAutoRenew: renews, nextPrice: price)
    }

    private func decide(_ tier: BusinessPlanTier, _ period: BusinessPlanPeriod, _ plan: BusinessPlanInfo?, _ shelf: BusinessShelf, hasAnswer: Bool = true) -> BusinessPlanOffer {
        .decide(tier: tier, period: period, .init(plan: plan, shelf: shelf, hasAnswer: hasAnswer, now: january))
    }

    /// The monthly Pro card.
    private func decide(_ plan: BusinessPlanInfo?, _ shelf: BusinessShelf, hasAnswer: Bool = true) -> BusinessPlanOffer {
        decide(.pro, .month, plan, shelf, hasAnswer: hasAnswer)
    }

    // MARK: The rule, row by row

    @Test func nothingOnSale() throws {
        #expect(decide(try plan(), BusinessShelf()) == .unavailable)
        #expect(decide(try plan(), BusinessShelf(), hasAnswer: false) == .loading)
        #expect(decide(nil, shelf()) == .trial(days: 14), "an unknown plan does not hide the prices")
    }

    @Test func runningPlanIsCurrent() throws {
        let pro = try plan("pro", source: "apple", period: "month")
        #expect(decide(.pro, .month, pro, shelf(renewal: renewal(ID.pro))) == .current)
        #expect(decide(.pro, .month, pro, BusinessShelf()) == .current, "a paid plan stays the current one without an App Store")
        #expect(decide(.pro, .month, try plan("pro", source: "apple"), shelf(renewal: renewal(ID.pro))) == .current, "an old server names no period")
    }

    @Test func runningApplePlanChangesAtTheNormalPrice() throws {
        let pro = try plan("pro", source: "apple", period: "month", launch: launch(ID.business, amount: "5.80"))
        let store = shelf(renewal: renewal(ID.pro))
        #expect(decide(.business, .month, pro, store) == .change(.upgrade))
        #expect(decide(.business, .year, pro, store) == .change(.upgrade))
        #expect(decide(.pro, .year, pro, store) == .change(.toYear))
        let business = try plan("business", source: "apple", period: "year")
        let yearly = shelf(renewal: renewal(ID.businessYearly))
        #expect(decide(.pro, .month, business, yearly) == .change(.downgrade))
        #expect(decide(.business, .month, business, yearly) == .change(.toMonth))
    }

    @Test func orderedChangeIsNotSoldTwice() throws {
        let pro = try plan("pro", source: "apple", period: "month")
        #expect(decide(.pro, .year, pro, shelf(renewal: renewal(ID.pro, next: ID.proYearly))) == .scheduled(from: january))
        #expect(decide(.pro, .year, pro, shelf(renewal: renewal(ID.pro, next: ID.proYearly, renews: false))) == .change(.toYear))
    }

    @Test func planOfAnotherAppleAccountIsNotSoldAgain() throws {
        let pro = try plan("pro", source: "apple", period: "month")
        #expect(decide(.business, .month, pro, shelf()) == .boughtElsewhere)
        #expect(decide(.pro, .month, pro, shelf()) == .current)
    }

    @Test func givenPlanHasNoButtonForLess() throws {
        let given = try plan("pro", source: "admin", launch: launch(ID.business, amount: "5.80"))
        #expect(decide(.pro, .month, given, shelf()) == .granted(until: given.planExpiresAt))
        #expect(decide(.pro, .year, try plan("business", source: "admin"), shelf()) == .granted(until: given.planExpiresAt))
        guard case .launch = decide(.business, .month, given, shelf()) else { Issue.record("a higher plan can be bought"); return }
    }

    @Test func launchPriceNeedsEverythingToFit() throws {
        guard case .launch(let price) = decide(try plan(launch: launch()), shelf()) else { Issue.record("launch expected"); return }
        #expect(price.code == "START80PRO" && price.percent == 80 && price.trialDays == 14)
        #expect(price.displayPrice.contains("3.80") && price.displayPrice.contains("CHF"))
        #expect(price.redeemURL.host == "apps.apple.com")
        // The yearly card has no item of its own, so it keeps the free days only.
        #expect(decide(.pro, .year, try plan(launch: launch()), shelf()) == .trial(days: 14))
    }

    @Test(arguments: [
        ("wrong currency", "3.80", "EUR", 80, "https://apps.apple.com/redeem"),
        ("not cheap enough", "3.81", "CHF", 80, "https://apps.apple.com/redeem"),
        ("percent of the year on a month", "3.80", "CHF", 90, "https://apps.apple.com/redeem"),
        ("no number", "abc", "CHF", 80, "https://apps.apple.com/redeem"),
        ("nothing to pay", "0", "CHF", 80, "https://apps.apple.com/redeem"),
        ("foreign link", "3.80", "CHF", 80, "https://apps.apple.com.example.com/redeem"),
        ("name hidden in the link", "3.80", "CHF", 80, "https://apps.apple.com@example.com/redeem"),
        ("not encrypted", "3.80", "CHF", 80, "http://apps.apple.com/redeem"),
        ("impossible percent", "3.80", "CHF", 100, "https://apps.apple.com/redeem")
    ])
    func launchPriceHidesOnAnyDoubt(_ reason: String, amount: String, currency: String, percent: Int, url: String) throws {
        let plan = try plan(launch: launch(amount: amount, currency: currency, percent: percent, url: url))
        #expect(decide(plan, shelf()) == .trial(days: 14), "\(reason)")
    }

    @Test func launchPriceNeedsAKnownStorefrontAndTime() throws {
        let offer = try plan(launch: launch())
        #expect(decide(offer, shelf(storefront: "POL")) == .trial(days: 14))
        #expect(decide(offer, shelf(storefront: nil)) == .trial(days: 14))
        #expect(decide(try plan(launch: launch(endsAt: "2027-01-10T09:00:00Z")), shelf()) == .trial(days: 14), "over at that very second")
    }

    @Test func noFreeDaysMeansNormalPrice() throws {
        let offer = launch()
        #expect(decide(try plan(launch: offer), shelf(eligible: false)) == .normal)
        #expect(decide(try plan(trialUsed: true, launch: offer), shelf()) == .normal)
        var withoutTrial = shelf()
        withoutTrial.items[ID.pro] = item(ID.pro, 19, trialDays: nil)
        #expect(decide(try plan(launch: offer), withoutTrial) == .normal)
    }

    @Test func yearHintOnlyWhenTrue() {
        #expect(BusinessPlanOffer.yearCostsTenMonths(month: item(ID.pro, 19), year: item(ID.proYearly, 190)))
        #expect(BusinessPlanOffer.yearCostsTenMonths(month: item(ID.pro, Decimal(string: "19.99")!), year: item(ID.proYearly, Decimal(string: "199.99")!)))
        #expect(!BusinessPlanOffer.yearCostsTenMonths(month: item(ID.pro, 19), year: item(ID.proYearly, 193)))
        #expect(!BusinessPlanOffer.yearCostsTenMonths(month: nil, year: item(ID.proYearly, 190)))
    }

    // MARK: Dates

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func day(_ date: Date, now: Date) -> String {
        BusinessPlanDates.day(date, now: now, timeZone: BusinessPlanDates.zurich, locale: Locale(identifier: "de_CH"))
    }

    @Test func scheduleCountsDaysAndMonths() {
        let now = date("2027-01-10T09:00:00Z")
        let month = BusinessPlanDates(now: now, trialDays: 14, period: .month, timeZone: BusinessPlanDates.zurich)
        #expect(day(month.paidFrom, now: now) == "24. Januar" && day(month.regularFrom, now: now) == "24. Februar")
        let year = BusinessPlanDates(now: now, trialDays: 14, period: .year, timeZone: BusinessPlanDates.zurich)
        #expect(day(year.regularFrom, now: now) == "24. Januar 2028")
    }

    @Test func scheduleKeepsToTheEndOfAShortMonth() {
        let now = date("2027-01-17T09:00:00Z")
        let dates = BusinessPlanDates(now: now, trialDays: 14, period: .month, timeZone: BusinessPlanDates.zurich)
        #expect(day(dates.paidFrom, now: now) == "31. Januar" && day(dates.regularFrom, now: now) == "28. Februar")
    }

    @Test func scheduleSurvivesTheClockChange() {
        // Clocks go forward on 28 March 2027. Half past midnight must stay the same day.
        let now = date("2027-03-19T23:30:00Z")
        let dates = BusinessPlanDates(now: now, trialDays: 14, period: .month, timeZone: BusinessPlanDates.zurich)
        #expect(day(dates.paidFrom, now: now) == "3. April" && day(dates.regularFrom, now: now) == "3. Mai")
    }

    @Test func lastDayIsTheOneBeforeMidnight() {
        let locale = Locale(identifier: "de_CH")
        #expect(BusinessPlanDates.lastDay(before: date("2027-02-28T23:00:00Z"), locale: locale) == "28. Februar 2027")
        #expect(BusinessPlanDates.lastDay(before: date("2027-01-31T23:00:00Z"), locale: locale) == "31. Januar 2027")
    }

    // MARK: Status line

    @Test func statusSaysWhatHappensNext() throws {
        let end = BusinessPlanDates.day(try #require(try plan("pro").planExpiresAt))
        func line(_ source: String, _ offer: String?, _ renewal: BusinessRenewal?, _ nextItem: BusinessStoreItem? = nil) throws -> String? {
            BusinessPlanStatus.line(try plan("pro", source: source, period: "month", offer: offer), renewal: renewal, nextItem: nextItem)
        }
        #expect(try line("apple", "trial", renewal(ID.pro, price: "CHF 3.80")) == "business.plan.trial_until_then".localized(with: end, "CHF 3.80"))
        // The launch price names the price that follows it, and from when.
        let normal = item(ID.pro, 19)
        let from = BusinessPlanDates.day(BusinessPlanDates(now: try #require(try plan("pro").planExpiresAt), trialDays: 0, period: .month).regularFrom)
        #expect(try line("apple", "trial", renewal(ID.pro, price: "CHF 3.80"), normal) == "business.plan.trial_until_then_regular".localized(with: end, "CHF 3.80", from, normal.displayPrice))
        #expect(try line("apple", "trial", renewal(ID.pro, price: normal.displayPrice), normal) == "business.plan.trial_until_then".localized(with: end, normal.displayPrice))
        #expect(try line("apple", "trial", renewal(ID.pro, renews: false, price: "CHF 3.80")) == "business.plan.trial_until".localized(with: end))
        #expect(try line("apple", "trial", nil) == "business.plan.trial_until".localized(with: end))
        #expect(try line("apple", "launch", renewal(ID.pro, price: "CHF 19.00")) == "business.plan.launch_until_then".localized(with: end, "CHF 19.00"))
        #expect(try line("apple", nil, renewal(ID.pro)) == "business.plan.renews".localized(with: end))
        #expect(try line("apple", nil, renewal(ID.pro, renews: false)) == "business.plan.active_until".localized(with: end))
        #expect(try line("admin", nil, nil) == "business.plan.active_until".localized(with: end))
        #expect(BusinessPlanStatus.line(try plan(), renewal: nil, nextItem: nil) == nil)
    }

    // MARK: Server answers

    @Test func answerOfTheLiveServerStillOpens() throws {
        let old = """
        {"plan":"pro","effective_plan":"pro","plan_expires_at":"2027-03-24T10:00:00Z","plan_source":"apple","boost_until":null,"is_boosted":false,
         "limits":{"services":20,"offers":5,"quick_replies":50,"stats_days":90,"documents":true,"ai_receptionist":false,"team_members":0},
         "usage":{"services":1},"product_ids":[]}
        """
        let plan = try ChatAPI.decoder.decode(BusinessPlanInfo.self, from: Data(old.utf8))
        #expect(plan.tier == .pro && plan.period == nil && plan.launchOffer == nil && plan.freeBoost == nil && plan.trialUsed == nil)
        #expect(plan.receptionistReplies == nil)
    }

    @Test func answerOfTheNewServerIsRead() throws {
        let new = """
        {"plan":"business","effective_plan":"business","plan_expires_at":"2027-01-24T10:00:00.123456Z","plan_source":"apple","boost_until":null,"is_boosted":false,
         "limits":{"services":50,"offers":20,"quick_replies":50,"stats_days":365,"documents":true,"ai_receptionist":true,"team_members":10},
         "usage":{},"product_ids":["sweezy_business_pro_yearly"],"plan_offer":"trial","billing_period":"year","trial_used":true,
         "free_boost":{"days":3,"state":"available","contact_required":true},"ai_replies":{"used":12,"limit":300},
         "launch_offer":{"items":[{"product_id":"sweezy_business_pro_yearly","code":"START90PROYEAR","percent":90,"ends_at":"2027-01-30T23:00:00Z",
           "redeem_url":"https://apps.apple.com/redeem?ctx=offercodes&id=1&code=START90PROYEAR","prices":{"CHE":{"amount":"19.00","currency":"CHF"}}}]}}
        """
        let plan = try ChatAPI.decoder.decode(BusinessPlanInfo.self, from: Data(new.utf8))
        #expect(plan.period == .year && plan.planOffer == "trial" && plan.trialUsed == true)
        #expect(plan.freeBoost == .init(state: "available", days: 3, contactRequired: true))
        #expect(plan.receptionistReplies == .init(used: 12, limit: 300))
        #expect(plan.launchOffer?.items.first?.prices["CHE"]?.value == 19)
    }

    // MARK: Texts

    /// Every text of plans and boosts exists in all three languages and takes the same values.
    @Test func textsMatchInThreeLanguages() throws {
        var tables: [String: [String: String]] = [:]
        for language in ["uk", "en", "de"] {
            let path = try #require(Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language))
            tables[language] = try #require(NSDictionary(contentsOfFile: path) as? [String: String])
        }
        let prefixes = ["business.plans.", "business.plan.", "business.launch.", "business.boost.", "business.store.", "api.error.code.business", "api.error.code.app_transaction", "api.error.code.free_boost"]
        let isOurs = { (key: String) in prefixes.contains { key.hasPrefix($0) } }
        let uk = try #require(tables["uk"])
        let keys = Set(uk.keys.filter(isOurs))
        #expect(keys.count > 90)
        for language in ["en", "de"] {
            let table = try #require(tables[language])
            #expect(Set(table.keys.filter(isOurs)) == keys, "\(language)")
            for key in keys { #expect(Self.placeholders(table[key]) == Self.placeholders(uk[key]), "\(key) in \(language)") }
        }
        for (language, table) in tables {
            for key in keys {
                #expect(table[key]?.contains("—") == false && table[key]?.contains("–") == false, "\(key) in \(language)")
                if language == "de" { #expect(table[key]?.contains("ß") == false, "\(key)") }
            }
        }
    }

    /// `%@`, `%d` and `%%`, in the order the values are passed.
    private static func placeholders(_ text: String?) -> [String] {
        (text ?? "").matches(of: /%(?:%|(?:(\d+)\$)?([@d]))/).map { $0.1.map { "\($0)" } ?? "" + String($0.2 ?? "%") }.sorted()
    }
}
