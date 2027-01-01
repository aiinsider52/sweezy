import SwiftUI

/// Placement at the top: three days once for free, seven days for money. Both carry the "Ad" label.
struct BusinessBoostCard: View {
    @ObservedObject var growth: BusinessGrowthModel
    @ObservedObject var store: BusinessStoreManager
    let isApproved: Bool
    let editProfile: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isClaiming = false
    @State private var problem: String?
    /// Set when the server or the page itself says that a phone number or UID is missing.
    @State private var needsContact = false
    @State private var doneUntil: Date?
    @State private var celebrations = 0

    private var free: BusinessPlanInfo.FreeBoost? {
        guard let free = growth.plan?.freeBoost, ["available", "needs_approval"].contains(free.state) else { return nil }
        return free
    }

    private var isBoosted: Bool { growth.plan?.isBoosted == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let doneUntil { done(doneUntil) } else if let free { freePart(free) }
            paidPart
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .businessCard(stroke: isBoosted ? JourneyVisual.lime : JourneyVisual.softBorder)
        .overlay { ConfettiBurst(trigger: celebrations).allowsHitTesting(false) }
        .onChange(of: growth.plan?.freeBoost) { needsContact = false; problem = nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("business.boost.card")
    }

    // MARK: Three free days

    private func freePart(_ free: BusinessPlanInfo.FreeBoost) -> some View {
        let ink = BusinessCardInk(isDark: true)
        let asksContact = free.contactRequired == true || needsContact
        let isReady = free.state == "available" && isApproved
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("business.boost.free.title".localized)
                    .planFont(24, .black)
                    .tracking(-0.5)
                    .foregroundStyle(JourneyVisual.lime)
                    .accessibilityAddTraits(.isHeader)
                Text("business.boost.free.text".localized).planFont(16, .medium).foregroundStyle(ink.text)
            }
            .fixedSize(horizontal: false, vertical: true)
            if isReady, asksContact {
                message("api.error.code.business_contact_required".localized, ink: ink, id: "business.boost.free.contact_note")
                BusinessPlanButton(title: "business.boost.free.contact".localized, icon: "arrow.right", ink: ink, action: editProfile)
                    .accessibilityIdentifier("business.boost.free.contact")
            } else {
                if let problem { message(problem, ink: ink, id: "business.boost.free.problem") }
                BusinessPlanButton(title: "business.boost.free.button".localized, icon: "arrow.up", ink: ink, isBusy: isClaiming, isEnabled: isReady) { Task { await claim() } }
                    .accessibilityIdentifier("business.boost.free.button")
                if !isReady { message("business.boost.needs_approval".localized, ink: ink, id: "business.boost.needs_approval") }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BusinessInk.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func message(_ text: String, ink: BusinessCardInk, id: String) -> some View {
        Text(text).planFont(15).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(id)
    }

    private func done(_ until: Date) -> some View {
        HStack(spacing: 14) {
            BusinessTick()
            Text("business.boost.free.done".localized(with: Self.moment(until)))
                .planFont(17, .bold)
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("business.boost.free.done")
    }

    private func claim() async {
        isClaiming = true
        problem = nil
        defer { isClaiming = false }
        switch await store.claimFreeBoost() {
        case .success(let plan):
            growth.plan = plan
            doneUntil = plan.boostUntil
            celebrations += 1
            if let until = plan.boostUntil { UIAccessibility.post(notification: .announcement, argument: "business.boost.free.done".localized(with: Self.moment(until))) }
        case .failure(.appleFailed):
            problem = "business.boost.free.apple_failed".localized
        case .failure(.server(let code, let message)):
            if code == "business_contact_required" { needsContact = true } else { problem = message }
        }
    }

    // MARK: Seven days

    private var paidPart: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize { JourneyCategoryIcon(symbol: "flame.fill", swatch: JourneyCategoryPalette.coral, size: 44) }
                VStack(alignment: .leading, spacing: 2) {
                    Text("business.boost.title".localized).planFont(19, .black).foregroundStyle(JourneyVisual.primaryText)
                    Text(subtitle).planFont(15).foregroundStyle(JourneyVisual.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Text("business.boost.explainer".localized).planFont(15).foregroundStyle(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
            if store.isUnavailable(BusinessStoreManager.ProductID.boost) {
                BusinessStoreNote(store: store, subject: .boost)
            } else {
                let price = store.item(BusinessStoreManager.ProductID.boost)?.displayPrice
                BusinessPlanButton(
                    title: [(isBoosted ? "business.boost.extend" : "business.boost.buy").localized, price].compactMap { $0 }.joined(separator: " · "),
                    look: free == nil ? .lime : .quiet,
                    isBusy: price == nil || store.purchasingProductID == BusinessStoreManager.ProductID.boost,
                    isEnabled: isApproved && store.purchasingProductID == nil
                ) { Task { await buy() } }
                    .accessibilityIdentifier("business.boost.buy")
            }
            if !isApproved, free == nil {
                Text("business.boost.needs_approval".localized).planFont(15).foregroundStyle(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            if let error = store.lastError {
                Text(error).planFont(15, .semibold).foregroundStyle(JourneyVisual.coral).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var subtitle: String {
        if isBoosted, let until = growth.plan?.boostUntil { return "business.boost.active_until".localized(with: Self.moment(until)) }
        return "business.boost.inactive".localized
    }

    private func buy() async {
        if let plan = await store.purchase(BusinessStoreManager.ProductID.boost) { growth.plan = plan }
    }

    private static func moment(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: AppLanguage.current.locale))
    }
}
