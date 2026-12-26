import SwiftUI

/// Where the way through Apple's page stands. The redemption itself happens outside the app.
enum BusinessLaunchStep: Equatable {
    /// Apple's page is open.
    case away(String)
    case waiting(String)
    /// Nothing came yet. Not an error: the person may simply have closed the page.
    case notArrived(String, reason: String?)

    var productID: String {
        switch self {
        case .away(let id), .waiting(let id), .notArrived(let id, _): return id
        }
    }
}

/// One paid plan: what it brings, what it costs, one button.
struct BusinessPlanCard: View {
    let tier: BusinessPlanTier
    let period: BusinessPlanPeriod
    let offer: BusinessPlanOffer
    let item: BusinessStoreItem?
    let plan: BusinessPlanInfo?
    let renewal: BusinessRenewal?
    let nextItem: BusinessStoreItem?
    let step: BusinessLaunchStep?
    let isBuying: Bool
    let isBlocked: Bool
    var now = Date()

    let buy: () -> Void
    let openLaunch: (BusinessLaunchPrice) -> Void
    let enterCode: (BusinessLaunchPrice) -> Void
    let checkAgain: () -> Void
    let manage: () -> Void

    private var ink: BusinessCardInk { .init(isDark: tier == .business) }
    private var highlights: [String] { (1...4).map { "business.plans.\(tier.rawValue).\($0)".localized } }
    private var isOwn: Bool {
        if case .granted = offer { return plan?.tier == tier }
        return offer == .current
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            VStack(alignment: .leading, spacing: 11) { ForEach(highlights, id: \.self) { highlight($0) } }
            offerPart
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ink.isDark ? BusinessInk.card : Theme.Colors.card, in: shape)
        .overlay(shape.stroke(isOwn ? JourneyVisual.lime : ink.isDark ? .clear : JourneyVisual.softBorder, lineWidth: isOwn ? 2 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("business.plans.card.\(tier.rawValue)")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 30, style: .continuous) }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { headerParts }
            VStack(alignment: .leading, spacing: 8) { headerParts }
        }
    }

    @ViewBuilder private var headerParts: some View {
        Text(tier.title)
            .planFont(32, .black)
            .tracking(-0.8)
            .foregroundStyle(ink.isDark ? JourneyVisual.lime : ink.text)
            .accessibilityAddTraits(.isHeader)
        if isOwn {
            Text("business.plans.current_plan".localized)
                .planFont(13, .heavy)
                .foregroundStyle(BusinessInk.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(JourneyVisual.lime, in: Capsule())
                .accessibilityIdentifier("business.plans.current")
        }
    }

    private func highlight(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 11) {
            Image(systemName: "checkmark").planFont(14, .black).foregroundStyle(ink.accent).accessibilityHidden(true)
            Text(text).planFont(16, .medium).foregroundStyle(ink.text).fixedSize(horizontal: false, vertical: true)
        }
        // Beyond this size the long words no longer fit into one line.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .accessibilityElement(children: .combine)
    }

    // MARK: Price and button

    @ViewBuilder private var offerPart: some View {
        switch offer {
        case .loading:
            BusinessPlanButton(title: "business.plans.choose".localized(with: tier.title), look: .quiet, ink: ink, isBusy: true) {}
                .accessibilityIdentifier(buyID)
        case .unavailable:
            BusinessPlanButton(title: "business.plans.not_on_sale.button".localized, look: .quiet, ink: ink, isEnabled: false) {}
                .accessibilityIdentifier(buyID)
        case .current:
            running
            BusinessPlanButton(title: "business.plans.manage".localized, look: .quiet, ink: ink, action: manage)
                .accessibilityIdentifier("business.plans.manage")
        case .granted:
            if isOwn { running } else { note("business.plans.included".localized(with: plan?.tier.title ?? "")) }
        case .boughtElsewhere:
            note("business.plans.elsewhere".localized)
        case .scheduled(let date):
            if let priceLine { sentence(priceLine) }
            note("business.plans.scheduled".localized(with: date.map { BusinessPlanDates.day($0, now: now) } ?? ""))
        case .change(let change):
            if let priceLine { sentence(priceLine) }
            note(changeNote(change))
            buyButton(changeTitle(change))
        case .launch(let price):
            BusinessLaunchSchedule(price: price, period: period, normalPrice: item?.displayPrice ?? "", ink: ink, now: now)
            launchButtons(price)
        case .trial(let days):
            VStack(alignment: .leading, spacing: 8) {
                Text("paywall.trial.days_free".localized(with: "\(days)"))
                    .planFont(15, .heavy)
                    .foregroundStyle(BusinessInk.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                if let priceLine { sentence("paywall.trial.then".localized(with: priceLine)) }
            }
            buyButton("paywall.trial.cta".localized(with: "\(days)"))
        case .normal:
            if let priceLine { sentence(priceLine) }
            buyButton("business.plans.choose".localized(with: tier.title))
        }
    }

    private var buyID: String { "business.plans.buy.\(tier.rawValue)" }

    /// "CHF 19.00/month"
    private var priceLine: String? {
        item.map { "business.plans.per_\(period.rawValue)".localized(with: $0.displayPrice) }
    }

    private func sentence(_ text: String) -> some View {
        BusinessPriceSentence(text: text, price: item?.displayPrice ?? "", ink: ink)
            .accessibilityIdentifier("business.plans.price.\(tier.rawValue)")
    }

    private func note(_ text: String) -> some View {
        Text(text).planFont(15).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func buyButton(_ title: String) -> some View {
        BusinessPlanButton(title: title, icon: "arrow.right", ink: ink, isBusy: isBuying, isEnabled: !isBlocked, action: buy)
            .accessibilityIdentifier(buyID)
    }

    /// The status of the running plan, and on Business how many automatic answers are left.
    @ViewBuilder private var running: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let line = BusinessPlanStatus.line(plan, renewal: renewal, nextItem: nextItem) {
                Text(line).planFont(17, .bold).foregroundStyle(ink.text).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("business.plans.status")
            }
            if let replies = plan?.receptionistReplies {
                note("business.plan.ai_replies".localized(with: "\(replies.used)", "\(replies.limit)"))
            }
        }
    }

    private func changeNote(_ change: BusinessPlanOffer.Change) -> String {
        let price = item?.displayPrice ?? ""
        switch change {
        case .upgrade: return "business.plans.upgrade.note".localized(with: priceLine ?? price)
        case .downgrade: return "business.plans.downgrade.note".localized
        case .toYear: return "business.plans.to_year.note".localized(with: price)
        case .toMonth: return "business.plans.to_month.note".localized
        }
    }

    private func changeTitle(_ change: BusinessPlanOffer.Change) -> String {
        switch change {
        case .upgrade, .downgrade: return "business.plans.choose".localized(with: tier.title)
        case .toYear: return "business.plans.to_year".localized
        case .toMonth: return "business.plans.to_month".localized
        }
    }

    // MARK: Launch price

    @ViewBuilder private func launchButtons(_ price: BusinessLaunchPrice) -> some View {
        let mine = step?.productID == item?.id ? step : nil
        VStack(spacing: 6) {
            switch mine {
            case .waiting, .away:
                BusinessPlanButton(title: "business.launch.waiting".localized, look: .quiet, ink: ink, isBusy: true) {}
                    .accessibilityIdentifier("business.launch.waiting")
            case .notArrived(_, let reason):
                note(reason ?? "business.launch.not_arrived".localized)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("business.launch.not_arrived")
                BusinessPlanButton(title: "business.launch.check_again".localized, icon: "arrow.clockwise", ink: ink, action: checkAgain)
                    .accessibilityIdentifier("business.launch.check_again")
                BusinessPlanButton(title: "business.launch.open_again".localized, look: .plain, ink: ink) { openLaunch(price) }
                    .accessibilityIdentifier(buyID)
                codeButton(price)
            case nil:
                BusinessPlanButton(title: "paywall.trial.cta".localized(with: "\(price.trialDays)"), icon: "arrow.up.right", ink: ink, isEnabled: !isBlocked) { openLaunch(price) }
                    .accessibilityIdentifier(buyID)
                note("business.launch.hop".localized)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 6)
                codeButton(price)
            }
        }
    }

    private func codeButton(_ price: BusinessLaunchPrice) -> some View {
        BusinessPlanButton(title: "business.launch.code".localized(with: price.code), look: .plain, ink: ink, isEnabled: !isBlocked) { enterCode(price) }
            .accessibilityIdentifier("business.plans.code.\(tier.rawValue)")
    }
}
