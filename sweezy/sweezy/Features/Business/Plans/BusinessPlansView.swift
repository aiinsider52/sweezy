import StoreKit
import SwiftUI
import UIKit

/// Pro and Business: month or year, free days, launch price. What a card offers is decided by `BusinessPlanOffer`.
struct BusinessPlansView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var growth: BusinessGrowthModel
    @ObservedObject private var store: BusinessStoreManager

    @State private var period: BusinessPlanPeriod
    @State private var step: BusinessLaunchStep?
    /// The offer whose code was copied, while Apple's own window is about to open.
    @State private var codeOffer: BusinessLaunchPrice?
    @State private var codeProductID: String?
    @State private var showsCodeSheet = false
    /// What came of a purchase or a restore. An alert, so it is seen from any scroll position.
    @State private var notice: String?
    @State private var isRestoring = false
    @ScaledMetric(relativeTo: .body) private var switchText: CGFloat = 16

    init(growth: BusinessGrowthModel, store: BusinessStoreManager = .shared) {
        self.growth = growth
        self.store = store
        _period = State(initialValue: growth.plan?.period ?? .month)
    }

    private static let paid: [BusinessPlanTier] = [.pro, .business]

    private func offer(_ tier: BusinessPlanTier) -> BusinessPlanOffer { store.offer(tier, period, plan: growth.plan) }
    private func item(_ tier: BusinessPlanTier) -> BusinessStoreItem? { BusinessStoreManager.ProductID.plan(tier, period).flatMap(store.item) }

    private var isNothingOnSale: Bool { BusinessStoreManager.ProductID.plans.allSatisfy(store.isUnavailable) }
    /// Without a yearly product there is nothing to switch to.
    private var hasYear: Bool {
        !store.hasLoaded || growth.plan?.period == .year || Self.paid.contains { BusinessStoreManager.ProductID.plan($0, .year).flatMap(store.item) != nil }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                hero
                if isNothingOnSale {
                    BusinessStoreNote(store: store, subject: .plans)
                        .padding(18)
                        .businessCard()
                        .businessRise(1)
                } else if hasYear {
                    periodSwitch.businessRise(1)
                }
                notes
                ForEach(Array(Self.paid.enumerated()), id: \.element) { index, tier in
                    card(tier).businessRise(index + 2)
                }
                BusinessPlanComparison().padding(.top, 10)
                footer
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background { JourneyPageBackground(isCalm: true).ignoresSafeArea() }
        .safeAreaBar(edge: .top, spacing: 0) { bar }
        .task {
            await store.load()
            if growth.plan == nil { growth.plan = try? await BusinessProAPI.plan() }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { cameBack() } }
        .onChange(of: growth.plan?.period) { _, new in if let new { period = new } }
        .offerCodeRedemption(isPresented: $showsCodeSheet) { _ in
            // The result only says that the window closed. Whether a plan came is up to the App Store and the server.
            if let id = codeProductID { Task { await waitForPlan(id) } }
        }
        .alert(
            "business.launch.code_copied".localized(with: codeOffer?.code ?? ""),
            isPresented: Binding(get: { codeOffer != nil }, set: { if !$0 { codeOffer = nil } })
        ) {
            Button("business.launch.open_sheet".localized) { showsCodeSheet = true }
            Button("common.cancel".localized, role: .cancel) { codeProductID = nil }
        }
        .alert("App Store", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } }), presenting: notice) { _ in
            Button("common.ok".localized, role: .cancel) {}
        } message: { Text($0) }
    }

    // MARK: Head

    private var bar: some View {
        HStack {
            Spacer()
            Button { dismiss() } label: { BusinessRoundLabel(icon: "xmark") }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
                .accessibilityLabel("common.close".localized)
                .accessibilityIdentifier("business.plans.close")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }

    private var hero: some View {
        HStack(alignment: .center, spacing: 4) {
            VStack(alignment: .leading, spacing: 8) {
                Text("business.plans.title".localized)
                    .planFont(34, .black)
                    .tracking(-1)
                    .foregroundStyle(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text("business.plans.subtitle".localized)
                    .planFont(16)
                    .foregroundStyle(JourneyVisual.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize {
                ZStack(alignment: .bottom) {
                    Circle().fill(JourneyVisual.lime).frame(width: 96, height: 96)
                    SweezyCompanionPicture(pose: .celebrate).frame(width: 118, height: 126)
                }
                .frame(width: 108)
                .accessibilityHidden(true)
            }
        }
        .businessRise()
    }

    private var periodSwitch: some View {
        VStack(alignment: .leading, spacing: 8) {
            BusinessSegments(
                titles: BusinessPlanPeriod.allCases.map { "business.plans.period.\($0.rawValue)".localized },
                selection: period == .month ? 0 : 1,
                identifiers: ["business.plans.period.month", "business.plans.period.year"],
                textSize: min(switchText, 26)
            ) { index, _ in period = BusinessPlanPeriod.allCases[index] }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("business.plans.period.label".localized)
                .accessibilityIdentifier("business.plans.period")
            if BusinessPlanOffer.yearCostsTenMonths(month: store.item(BusinessStoreManager.ProductID.pro), year: store.item(BusinessStoreManager.ProductID.proYearly)),
               BusinessPlanOffer.yearCostsTenMonths(month: store.item(BusinessStoreManager.ProductID.business), year: store.item(BusinessStoreManager.ProductID.businessYearly)) {
                Text("business.plans.year_hint".localized)
                    .planFont(15, .semibold)
                    .foregroundStyle(JourneyVisual.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    /// One calm line above the cards for what is true for both of them.
    @ViewBuilder private var notes: some View {
        let offers = Self.paid.map(offer)
        let hasLaunch = offers.contains { if case .launch = $0 { return true } else { return false } }
        if hasLaunch {
            note("business.launch.once".localized, icon: "info.circle", id: "business.launch.once")
        } else if offers.contains(.normal) {
            if growth.plan?.trialUsed == true {
                note("business.plans.trial_used".localized, icon: "info.circle", id: "business.plans.trial_used")
            } else if !store.shelf.isTrialEligible {
                note("business.plans.trial_used_apple".localized, icon: "info.circle", id: "business.plans.trial_used")
            }
        }
        if store.hasUnconfirmedPurchase {
            note("business.store.sync_failed".localized, icon: "clock", id: "business.plans.unconfirmed")
        }
    }

    private func note(_ text: String, icon: String, id: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).planFont(15, .bold).foregroundStyle(JourneyVisual.accentText).accessibilityHidden(true)
            Text(text).planFont(15).foregroundStyle(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    // MARK: Cards

    private func card(_ tier: BusinessPlanTier) -> some View {
        let id = BusinessStoreManager.ProductID.plan(tier, period) ?? ""
        return BusinessPlanCard(
            tier: tier, period: period, offer: offer(tier), item: item(tier), plan: growth.plan, renewal: store.shelf.renewal, nextItem: store.nextItem,
            step: step, isBuying: store.purchasingProductID == id, isBlocked: store.purchasingProductID != nil || isWaiting,
            buy: { Task { await buy(id) } },
            openLaunch: { openLaunch($0, productID: id) },
            enterCode: { enterCode($0, productID: id) },
            checkAgain: { Task { await waitForPlan(id, delays: [0]) } },
            manage: { Task { await SubscriptionManager.shared.showManageSubscriptions(); _ = await store.refreshPurchases() } }
        )
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 14) {
            BusinessPlanButton(title: "business.plans.restore".localized, look: .quiet, isBusy: isRestoring) { Task { await restore() } }
                .accessibilityIdentifier("business.plans.restore")
            // On a card, so the drawing behind the page never runs through the terms.
            VStack(alignment: .leading, spacing: 6) {
                Text("business.plans.legal".localized)
                    .planFont(14)
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 22) { links }
                    VStack(alignment: .leading, spacing: 4) { links }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .businessCard()
        }
    }

    @ViewBuilder private var links: some View {
        ForEach(["terms", "privacy"], id: \.self) { page in
            Button("business.plans.\(page)".localized) { openURL(URL(string: "https://www.sweezy.world/\(page)")!) }
                .planFont(15, .bold)
                .foregroundStyle(JourneyVisual.accentText)
                .frame(minHeight: 44)
        }
    }

    // MARK: Buying

    private func buy(_ productID: String) async {
        if let plan = await store.purchase(productID) {
            growth.plan = plan
            dismiss()
        } else {
            showLastError()
        }
    }

    private func restore() async {
        isRestoring = true
        defer { isRestoring = false }
        let restored = await store.restore()
        await growth.load(isClub: false)
        if restored { notice = "business.plans.restored".localized } else { showLastError() }
    }

    /// Moves the message into the alert, so it does not stay on the screens that share the store.
    private func showLastError() {
        notice = store.lastError
        store.lastError = nil
    }

    // MARK: Launch price: over to Apple and back

    private var isWaiting: Bool {
        if case .waiting = step { return true }
        return false
    }

    private func openLaunch(_ price: BusinessLaunchPrice, productID: String) {
        step = .away(productID)
        openURL(price.redeemURL) { accepted in
            guard !accepted else { return }
            step = nil
            enterCode(price, productID: productID)
        }
    }

    private func enterCode(_ price: BusinessLaunchPrice, productID: String) {
        UIPasteboard.general.string = price.code
        codeProductID = productID
        codeOffer = price
    }

    private func cameBack() {
        if case .away(let id) = step {
            Task { await waitForPlan(id) }
        } else if step == nil, store.purchasingProductID == nil, !showsCodeSheet {
            // Something may have changed in the App Store. Nothing is said when it has not.
            Task { if await store.refreshPurchases() == .arrived { growth.plan = store.lastPlan } }
        }
    }

    /// The App Store needs a moment to hand over a plan that was bought with a code: ask at 0, 2, 5 and 10 seconds.
    private func waitForPlan(_ productID: String, delays: [Double] = [0, 2, 3, 5]) async {
        guard !isWaiting else { return }
        show(.waiting(productID))
        var reason: String?
        for delay in delays {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            switch await store.refreshPurchases() {
            case .arrived:
                growth.plan = store.lastPlan
                step = nil
                dismiss()
                return
            case .otherAccount(let message): reason = message
            case .nothing: break
            }
        }
        show(.notArrived(productID, reason: reason))
    }

    private func show(_ next: BusinessLaunchStep) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { step = next }
    }
}
