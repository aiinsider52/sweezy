import Foundation

enum BusinessPlanPeriod: String, CaseIterable, Hashable {
    case month, year

    var other: BusinessPlanPeriod { self == .month ? .year : .month }
}

/// What the screens know about a product of the App Store. `Product` itself cannot be made by hand,
/// so everything that decides or draws something works with this value instead.
struct BusinessStoreItem: Identifiable, Equatable {
    let id: String
    let price: Decimal
    /// As Apple writes it, for example "CHF 19.00".
    let displayPrice: String
    let format: Decimal.FormatStyle.Currency
    /// Length of the free introductory offer. Nil when the product has none.
    let trialDays: Int?

    func display(_ amount: Decimal) -> String { amount.formatted(format) }

    /// Nil for the boost, which is not a plan.
    var period: BusinessPlanPeriod? {
        BusinessPlanPeriod.allCases.first { period in
            [BusinessPlanTier.pro, .business].contains { BusinessStoreManager.ProductID.plan($0, period) == id }
        }
    }
}

/// The running subscription of this Apple Account in the business group.
struct BusinessRenewal: Equatable {
    let productID: String
    /// What Apple bills next. Another product than `productID` after a change of plan.
    let nextProductID: String?
    let renewsAt: Date?
    let willAutoRenew: Bool
    /// The real next amount, a launch price included.
    let nextPrice: String?
}

/// Everything the App Store said about the business products, in one value.
struct BusinessShelf: Equatable {
    var items: [String: BusinessStoreItem] = [:]
    /// Three letters, for example "CHE".
    var storefront: String?
    var isTrialEligible = false
    var renewal: BusinessRenewal?
}

/// The launch offer of the server (`launch_offer`). It says what is advertised; Apple says what is charged.
struct BusinessLaunchOffer: Codable, Equatable {
    struct Price: Codable, Equatable {
        /// A decimal as text ("3.80"), so no digit is lost on the way.
        let amount: String
        let currency: String
        var value: Decimal? { Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")) }
    }

    struct Item: Codable, Equatable {
        let productID: String
        let code: String
        let percent: Int
        /// The first moment without the offer: midnight in Zurich after the last day.
        let endsAt: Date
        let redeemURL: String
        let prices: [String: Price]
        enum CodingKeys: String, CodingKey {
            case code, percent, prices
            case productID = "product_id", endsAt = "ends_at", redeemURL = "redeem_url"
        }
    }

    let items: [Item]
}

/// A launch price that was checked against the App Store and may be shown.
struct BusinessLaunchPrice: Equatable {
    let code: String
    let percent: Int
    let endsAt: Date
    let redeemURL: URL
    let displayPrice: String
    let trialDays: Int
}

/// What one card of the plans screen offers.
enum BusinessPlanOffer: Equatable {
    enum Change: Equatable { case upgrade, downgrade, toYear, toMonth }

    /// The App Store has not answered yet.
    case loading
    case unavailable
    case current
    /// Another Apple plan runs. The normal price counts, no trial and no launch price.
    case change(Change)
    /// The change to this plan is already ordered and starts with the next payment.
    case scheduled(from: Date?)
    /// The plan runs, but it was bought with another Apple Account. Buying here would charge twice.
    case boughtElsewhere
    /// Given by the Sweezy team.
    case granted(until: Date?)
    case launch(BusinessLaunchPrice)
    case trial(days: Int)
    case normal

    struct Input {
        var plan: BusinessPlanInfo?
        var shelf = BusinessShelf()
        var hasAnswer = true
        var now = Date()
    }

    /// The one place that decides. The order of the checks is the rule.
    static func decide(tier: BusinessPlanTier, period: BusinessPlanPeriod, _ input: Input) -> BusinessPlanOffer {
        guard let id = BusinessStoreManager.ProductID.plan(tier, period) else { return .unavailable }
        let plan = input.plan
        let active = plan?.tier ?? .free
        let isApple = active != .free && plan?.planSource == "apple"
        let activePeriod = plan?.period ?? .month

        if isApple, active == tier, activePeriod == period { return .current }
        if active != .free, !isApple, active >= tier { return .granted(until: plan?.planExpiresAt) }
        guard input.hasAnswer else { return .loading }
        guard let item = input.shelf.items[id] else { return .unavailable }
        if isApple {
            guard let renewal = input.shelf.renewal else { return .boughtElsewhere }
            if renewal.willAutoRenew, renewal.nextProductID == id, renewal.productID != id { return .scheduled(from: renewal.renewsAt) }
            if active != tier { return .change(tier > active ? .upgrade : .downgrade) }
            return .change(period == .year ? .toYear : .toMonth)
        }
        guard input.shelf.isTrialEligible, plan?.trialUsed != true, let days = item.trialDays else { return .normal }
        if let launch = launchPrice(for: item, trialDays: days, input) { return .launch(launch) }
        return .trial(days: days)
    }

    /// Nil as soon as anything does not fit: a price changed only in App Store Connect must hide the launch price,
    /// never show a wrong one.
    static func launchPrice(for item: BusinessStoreItem, trialDays: Int, _ input: Input) -> BusinessLaunchPrice? {
        guard
            let offer = input.plan?.launchOffer?.items.first(where: { $0.productID == item.id }),
            offer.endsAt > input.now,
            (1..<100).contains(offer.percent),
            !offer.code.isEmpty,
            let storefront = input.shelf.storefront,
            let price = offer.prices[storefront],
            price.currency == item.format.currencyCode,
            let amount = price.value,
            amount > 0,
            amount * 100 <= item.price * Decimal(100 - offer.percent),
            let url = URL(string: offer.redeemURL),
            url.scheme == "https", url.host == "apps.apple.com", url.user == nil, url.port == nil
        else { return nil }
        return BusinessLaunchPrice(
            code: offer.code, percent: offer.percent, endsAt: offer.endsAt, redeemURL: url,
            displayPrice: item.display(amount), trialDays: trialDays
        )
    }

    /// True only when twelve months cost what ten do, give or take one percent.
    static func yearCostsTenMonths(month: BusinessStoreItem?, year: BusinessStoreItem?) -> Bool {
        guard let month, let year, month.price > 0 else { return false }
        let ten = month.price * 10
        return abs(year.price - ten) * 100 <= ten
    }
}

/// The one line that says what happens next with the running plan.
enum BusinessPlanStatus {
    /// `nextItem` is what Apple bills next. With it a launch price never stands without the price that follows it.
    static func line(_ plan: BusinessPlanInfo?, renewal: BusinessRenewal?, nextItem: BusinessStoreItem?) -> String? {
        guard let plan, plan.tier != .free, let end = plan.planExpiresAt else { return nil }
        let day = BusinessPlanDates.day(end)
        guard plan.planSource == "apple" else { return "business.plan.active_until".localized(with: day) }
        // Only the subscription of this Apple Account can say what comes next.
        let isKnown = renewal != nil
        let renews = renewal?.willAutoRenew ?? true
        let next = renews ? renewal?.nextPrice : nil
        switch plan.planOffer {
        case "trial":
            if let next {
                guard let regular = nextItem?.displayPrice, regular != next, let period = nextItem?.period else {
                    return "business.plan.trial_until_then".localized(with: day, next)
                }
                let from = BusinessPlanDates(now: end, trialDays: 0, period: period).regularFrom
                return "business.plan.trial_until_then_regular".localized(with: day, next, BusinessPlanDates.day(from), regular)
            }
            return "business.plan.trial_until".localized(with: day)
        case "launch":
            if let next { return "business.plan.launch_until_then".localized(with: day, next) }
            return "business.plan.active_until".localized(with: day)
        default:
            return (isKnown && !renews ? "business.plan.active_until" : "business.plan.renews").localized(with: day)
        }
    }
}

/// When the free days end and when the normal price begins.
struct BusinessPlanDates: Equatable {
    static let zurich = TimeZone(identifier: "Europe/Zurich") ?? .current

    let paidFrom: Date
    let regularFrom: Date

    init(now: Date = Date(), trialDays: Int, period: BusinessPlanPeriod, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        paidFrom = calendar.date(byAdding: .day, value: trialDays, to: now) ?? now
        regularFrom = calendar.date(byAdding: period == .month ? .month : .year, value: 1, to: paidFrom) ?? paidFrom
    }

    /// "24 January", with the year only when it is not this one.
    static func day(_ date: Date, now: Date = Date(), timeZone: TimeZone = .current, locale: Locale = AppLanguage.current.locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        return full(date, showsYear: !sameYear, timeZone: timeZone, locale: locale)
    }

    /// The last day of an offer that ends at midnight, always with the year.
    static func lastDay(before end: Date, locale: Locale = AppLanguage.current.locale) -> String {
        full(end.addingTimeInterval(-1), showsYear: true, timeZone: zurich, locale: locale)
    }

    private static func full(_ date: Date, showsYear: Bool, timeZone: TimeZone, locale: Locale) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: Calendar(identifier: .gregorian), timeZone: timeZone)
        return date.formatted(showsYear ? style.day().month(.wide).year() : style.day().month(.wide))
    }
}
