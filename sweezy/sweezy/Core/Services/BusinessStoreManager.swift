import Foundation
import StoreKit

/// StoreKit purchases for business placement: monthly and yearly Pro/Business plans and consumable 7-day boosts.
/// The backend is the source of truth; a transaction is finished only after the server credited it.
@MainActor
final class BusinessStoreManager: ObservableObject {
    static let shared = BusinessStoreManager()

    enum ProductID {
        static let pro = "sweezy_business_pro_monthly"
        static let proYearly = "sweezy_business_pro_yearly"
        static let business = "sweezy_business_max_monthly"
        static let businessYearly = "sweezy_business_max_yearly"
        static let boost = "sweezy_business_boost_7d"
        static let plans: Set<String> = [pro, proYearly, business, businessYearly]
        static let all: Set<String> = plans.union([boost])

        static func plan(_ tier: BusinessPlanTier, _ period: BusinessPlanPeriod = .month) -> String? {
            switch tier {
            case .free: return nil
            case .pro: return period == .month ? pro : proYearly
            case .business: return period == .month ? business : businessYearly
            }
        }
    }

    /// A signed purchase on this phone, as the server gets it.
    struct Purchase {
        let id: UInt64
        let productID: String
        let signed: String
        /// The Sweezy account that pressed "buy". Nil for codes redeemed in the App Store.
        let owner: UUID?
        let finish: () async -> Void
    }

    enum PurchaseScope { case unfinished, active }

    /// What the server said about one purchase.
    enum Verdict: Equatable {
        case credited
        /// A clear no: another account, no business page. Asking again changes nothing.
        case refused(message: String, isOtherAccount: Bool)
        /// No answer, or the server cannot check right now.
        case noAnswer
    }

    enum PurchaseCheck: Equatable {
        case arrived
        case nothing
        case otherAccount(String)
    }

    enum FreeBoostProblem: Error, Equatable {
        case appleFailed
        case server(code: String?, message: String)
    }

    @Published private(set) var products: [Product] = []
    /// Prices, trial and running subscription as plain values: everything a screen needs.
    @Published private(set) var shelf = BusinessShelf()
    @Published private(set) var isLoading = false
    /// The App Store has answered at least once, with products or without.
    @Published private(set) var hasLoaded = false
    /// The last request got no answer at all, for example without internet.
    @Published private(set) var loadFailed = false
    @Published private(set) var purchasingProductID: String?
    @Published private(set) var lastPlan: BusinessPlanInfo?
    /// A purchase of this very account that the server has not confirmed yet.
    @Published private(set) var hasUnconfirmedPurchase = false
    /// Written only by something the person did: buy, restore. Never by a check in the background.
    @Published var lastError: String?

    private var updatesTask: Task<Void, Never>?
    private var checkedUserID: String?
    private let sampleShelf: BusinessShelf?
    private let fetchProducts: (Set<String>) async throws -> [Product]
    private let purchases: (PurchaseScope) async -> [Purchase]
    private let sync: (String) async throws -> BusinessPlanInfo
    private let userID: () -> String?
    private let appTransaction: () async -> String?
    private let sendClaim: (String) async throws -> BusinessPlanInfo

    /// Tests pass their own App Store and server; the app uses `shared`.
    init(
        sampleShelf: BusinessShelf? = nil,
        fetchProducts: @escaping (Set<String>) async throws -> [Product] = { try await Product.products(for: $0) },
        purchases: @escaping (PurchaseScope) async -> [Purchase] = BusinessStoreManager.purchasesOnThisPhone,
        sync: @escaping (String) async throws -> BusinessPlanInfo = BusinessProAPI.syncApplePurchase,
        userID: @escaping () -> String? = { KeychainStore.get("access_token") == nil ? nil : KeychainStore.get("user_id") ?? "" },
        appTransaction: @escaping () async -> String? = BusinessStoreManager.signedAppTransaction,
        sendClaim: @escaping (String) async throws -> BusinessPlanInfo = BusinessProAPI.claimFreeBoost
    ) {
        self.sampleShelf = sampleShelf
        self.fetchProducts = fetchProducts
        self.purchases = purchases
        self.sync = sync
        self.userID = userID
        self.appTransaction = appTransaction
        self.sendClaim = sendClaim
        guard sampleShelf == nil else { return }
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard !Task.isCancelled else { return }
                guard let purchase = Self.purchase(result) else { continue }
                await self?.report([purchase])
                await self?.updateShelf()
            }
        }
    }

    deinit { updatesTask?.cancel() }

    func product(_ id: String) -> Product? { products.first { $0.id == id } }
    func item(_ id: String) -> BusinessStoreItem? { shelf.items[id] }
    /// What Apple bills after the running period.
    var nextItem: BusinessStoreItem? { (shelf.renewal?.nextProductID ?? shelf.renewal?.productID).flatMap(item) }

    /// The App Store answered and this product is not on sale: no price to show, nothing to buy.
    func isUnavailable(_ id: String) -> Bool { hasLoaded && item(id) == nil }

    /// What the plans screen offers for this card right now.
    func offer(_ tier: BusinessPlanTier, _ period: BusinessPlanPeriod, plan: BusinessPlanInfo?, now: Date = Date()) -> BusinessPlanOffer {
        .decide(tier: tier, period: period, .init(plan: plan, shelf: shelf, hasAnswer: hasLoaded, now: now))
    }

    // MARK: Prices

    func load(force: Bool = false) async {
        guard !isLoading, force || shelf.items.isEmpty else { return }
        isLoading = true
        if let sampleShelf {
            shelf = sampleShelf
        } else {
            do {
                products = try await fetchProducts(ProductID.all)
                loadFailed = false
            } catch {
                products = []
                loadFailed = true
            }
            await updateShelf()
        }
        hasLoaded = true
        isLoading = false
        await report(purchases(.unfinished))
    }

    /// Reads again what can change while the app is open: the trial and the running subscription.
    private func updateShelf() async {
        guard sampleShelf == nil else { return }
        var next = BusinessShelf()
        for product in products {
            next.items[product.id] = BusinessStoreItem(
                id: product.id, price: product.price, displayPrice: product.displayPrice,
                format: product.priceFormatStyle, trialDays: product.freeTrialDays
            )
        }
        next.storefront = await Storefront.current?.countryCode
        if let subscription = products.lazy.compactMap(\.subscription).first {
            next.isTrialEligible = await subscription.isEligibleForIntroOffer
            next.renewal = await renewal(subscription, items: next.items)
        }
        if next != shelf { shelf = next }
    }

    private func renewal(_ subscription: Product.SubscriptionInfo, items: [String: BusinessStoreItem]) async -> BusinessRenewal? {
        guard let statuses = try? await subscription.status else { return nil }
        for status in statuses where [.subscribed, .inGracePeriod, .inBillingRetryPeriod].contains(status.state) {
            guard case .verified(let transaction) = status.transaction, case .verified(let info) = status.renewalInfo else { continue }
            let next = info.autoRenewPreference
            let item = next.flatMap { items[$0] }
            let price = info.renewalPrice.flatMap { amount in
                item.flatMap { $0.format.currencyCode == info.currency?.identifier ? $0.display(amount) : nil }
            }
            return BusinessRenewal(
                productID: transaction.productID, nextProductID: next, renewsAt: info.renewalDate ?? transaction.expirationDate,
                willAutoRenew: info.willAutoRenew, nextPrice: price
            )
        }
        return nil
    }

    // MARK: Buying

    /// Returns the refreshed plan when the purchase was credited by the server.
    func purchase(_ productID: String) async -> BusinessPlanInfo? {
        if products.isEmpty { await load() }
        guard let product = product(productID) else {
            lastError = "business.store.unavailable".localized
            return nil
        }
        purchasingProductID = productID
        lastError = nil
        defer { purchasingProductID = nil }
        var options: Set<Product.PurchaseOption> = []
        if let token = userID().flatMap(UUID.init) {
            options.insert(.appAccountToken(token))
        }
        do {
            switch try await product.purchase(options: options) {
            case .success(let verification):
                guard let purchase = Self.purchase(verification) else {
                    lastError = "Apple не вдалося підтвердити покупку.".localized
                    return nil
                }
                switch await credit(purchase) {
                case .credited:
                    await updateShelf()
                    return lastPlan
                case .refused(let message, true):
                    lastError = message
                case .refused, .noAnswer:
                    lastError = "business.store.sync_failed".localized
                }
                return nil
            case .pending:
                lastError = "Покупка очікує підтвердження.".localized
            case .userCancelled:
                break
            @unknown default:
                lastError = "Невідомий статус покупки.".localized
            }
        } catch {
            lastError = error.localizedDescription
        }
        return nil
    }

    /// True when the server accepted an active plan of this Apple ID. Otherwise `lastError` says why,
    /// or is nil when the person closed Apple's sign-in themselves.
    func restore() async -> Bool {
        lastError = nil
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return false
        } catch {
            lastError = error.localizedDescription
        }
        await report(purchases(.unfinished))
        let verdicts = await report(purchases(.active))
        await updateShelf()
        if verdicts.contains(.credited) {
            lastError = nil
            return true
        }
        if let message = verdicts.lazy.compactMap(\.otherAccountMessage).first {
            lastError = message
        } else if verdicts.contains(.noAnswer) {
            lastError = "business.store.sync_failed".localized
        } else if lastError == nil {
            lastError = "business.plans.restore.none".localized
        }
        return false
    }

    // MARK: Purchases made elsewhere

    /// Reports everything this Apple Account holds: plans bought with a code in the App Store never pass `purchase`.
    /// Silent on purpose. The caller decides whether the person asked for it and wants to read an answer.
    func refreshPurchases() async -> PurchaseCheck {
        var seen: Set<UInt64> = []
        let found = (await purchases(.unfinished) + purchases(.active)).filter { seen.insert($0.id).inserted }
        let verdicts = await report(found)
        await updateShelf()
        let plans = zip(found, verdicts).filter { ProductID.plans.contains($0.0.productID) }.map(\.1)
        if plans.contains(.credited), (lastPlan?.tier ?? .free) != .free { return .arrived }
        if let message = plans.lazy.compactMap(\.otherAccountMessage).first { return .otherAccount(message) }
        return .nothing
    }

    /// Apple asks for this check at every start, for codes redeemed while the app was closed.
    /// Once per signed-in person; again on the next occasion only if the server gave no answer.
    func checkAtStart() async {
        guard let user = userID(), checkedUserID != user else { return }
        checkedUserID = user
        var seen: Set<UInt64> = []
        let found = (await purchases(.unfinished) + purchases(.active)).filter { seen.insert($0.id).inserted }
        if await report(found).contains(.noAnswer) { checkedUserID = nil }
    }

    /// Hands purchases to the server one by one. Never writes `lastError`: a person who bought nothing now,
    /// or whose Apple Account belongs to another Sweezy account, must not read about a failed purchase.
    @discardableResult
    private func report(_ found: [Purchase]) async -> [Verdict] {
        var verdicts: [Verdict] = []
        for purchase in found { verdicts.append(await credit(purchase)) }
        return verdicts
    }

    private func credit(_ purchase: Purchase) async -> Verdict {
        guard let user = userID() else { return .noAnswer }
        let isOwn = purchase.owner != nil && purchase.owner == UUID(uuidString: user)
        do {
            lastPlan = try await sync(purchase.signed)
            await purchase.finish()
            if isOwn { hasUnconfirmedPurchase = false }
            return .credited
        } catch {
            let error = error as NSError
            let isClearNo = (400..<500).contains(error.code) && ![401, 408, 429].contains(error.code) && error.domain == "BusinessProAPI"
            guard isClearNo else {
                if isOwn { hasUnconfirmedPurchase = true }
                return .noAnswer
            }
            return .refused(message: error.localizedDescription, isOtherAccount: error.userInfo["api.code"] as? String == "business_purchase_other_account")
        }
    }

    nonisolated private static func purchase(_ result: VerificationResult<Transaction>) -> Purchase? {
        guard case .verified(let transaction) = result, ProductID.all.contains(transaction.productID) else { return nil }
        return Purchase(
            id: transaction.id, productID: transaction.productID, signed: result.jwsRepresentation,
            owner: transaction.appAccountToken, finish: { await transaction.finish() }
        )
    }

    nonisolated static func purchasesOnThisPhone(_ scope: PurchaseScope) async -> [Purchase] {
        var found: [Purchase] = []
        switch scope {
        case .unfinished: for await result in Transaction.unfinished { if let purchase = purchase(result) { found.append(purchase) } }
        case .active: for await result in Transaction.currentEntitlements { if let purchase = purchase(result) { found.append(purchase) } }
        }
        return found
    }

    // MARK: Free boost

    /// Three days on top, once per business. The signed app transaction shows Apple's id of this App Store account.
    func claimFreeBoost() async -> Result<BusinessPlanInfo, FreeBoostProblem> {
        guard let signed = await appTransaction() else { return .failure(.appleFailed) }
        do {
            let plan = try await sendClaim(signed)
            lastPlan = plan
            return .success(plan)
        } catch {
            return .failure(.server(code: (error as NSError).userInfo["api.code"] as? String, message: error.localizedDescription))
        }
    }

    /// Only a transaction that Apple's signature confirms. `refresh` may ask for the App Store sign-in,
    /// which is fine here: the person has just pressed the button.
    nonisolated static func signedAppTransaction() async -> String? {
        if let result = try? await AppTransaction.shared, case .verified = result { return result.jwsRepresentation }
        if let result = try? await AppTransaction.refresh(), case .verified = result { return result.jwsRepresentation }
        return nil
    }
}

private extension BusinessStoreManager.Verdict {
    var otherAccountMessage: String? {
        if case .refused(let message, true) = self { return message }
        return nil
    }
}

private extension Product {
    /// Length of the free introductory offer in days, nil when there is none.
    var freeTrialDays: Int? {
        guard let offer = subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        let unitDays: Int
        switch offer.period.unit {
        case .day: unitDays = 1
        case .week: unitDays = 7
        case .month: unitDays = 30
        case .year: unitDays = 365
        @unknown default: unitDays = 1
        }
        return offer.period.value * unitDays * max(offer.periodCount, 1)
    }
}
