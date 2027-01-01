import Foundation
import StoreKit
import UIKit

@MainActor
final class SubscriptionManager: ObservableObject {
    static let shared = SubscriptionManager()

    enum ProductID {
        static let monthly = "sweezy_plus_monthly"
        static let yearly = "sweezy_plus_yearly"
        static let all: Set<String> = [monthly, yearly]
    }

    enum PurchaseError: LocalizedError {
        case productUnavailable
        case verificationFailed
        case pending

        var errorDescription: String? {
            switch self {
            case .productUnavailable:
                return "Підписка ще не доступна в App Store. Спробуйте пізніше.".localized
            case .verificationFailed:
                return "Apple не вдалося підтвердити покупку.".localized
            case .pending:
                return "Покупка очікує підтвердження.".localized
            }
        }
    }

    /// Letters, CV and career tools are unlocked by the server, so a purchase it has not
    /// confirmed only unlocks what the app checks on its own.
    enum ServerSyncIssue: Equatable {
        /// Bought while signed out: the account features wait for a Sweezy account.
        case signInRequired
        /// This Apple subscription already belongs to another Sweezy account (HTTP 409).
        case otherAccount
        /// The server could not check the purchase right now (network or server error).
        case unavailable
    }

    @Published private(set) var products: [Product] = []
    /// The App Store answered with no plans or did not answer, so there is no price to show and
    /// nothing to buy. Stays false until the first answer.
    @Published private(set) var productsUnavailable = false
    @Published private(set) var isPremium = false
    @Published private(set) var isLoading = false
    @Published private(set) var purchasingProductID: String?
    /// Apple reports an active Plus subscription for this Apple ID on this device.
    @Published private(set) var hasStoreSubscription = false
    /// Why Apple says Plus is active but the Sweezy server has not unlocked it (nil when it has).
    @Published private(set) var serverSyncIssue: ServerSyncIssue?
    @Published private(set) var isConfirmingPurchase = false
    @Published private(set) var isMonthlyTrialEligible = false
    @Published private(set) var entitlementStatus = "free"
    @Published private(set) var entitlementPlan: String?
    @Published private(set) var entitlementProvider: String?
    @Published private(set) var entitlementExpiresAt: Date?
    /// What came of the last purchase or restore, for the screen that started it.
    @Published var lastError: String?
    /// Free uses left per metered feature from the server ("letter_explain", "career_kit",
    /// "interview_turns", "cv_tools"); empty until signed in and loaded.
    @Published private(set) var freeUsesRemaining: [String: Int] = [:]
    @Published private(set) var isYearlyTrialEligible = false
    /// A paid intro offer on the yearly plan (e.g. the first year for less) that this person can
    /// still get; nil when there is none, it is a free trial, or they already used it.
    @Published private(set) var yearlyIntroOffer: Product.SubscriptionOffer?

    private var updatesTask: Task<Void, Never>?
    private var lastLoadedAt: Date?
    /// Who was signed in at the last load, so signing in or out never waits out the throttle.
    private var lastLoadedAccount: String?
    private let fetchProducts: (Set<String>) async throws -> [Product]

    /// Tests pass their own App Store answer; the app uses `shared`.
    init(fetchProducts: @escaping (Set<String>) async throws -> [Product] = { try await Product.products(for: $0) }) {
        self.fetchProducts = fetchProducts
        updatesTask = observeTransactionUpdates()
    }

    deinit {
        updatesTask?.cancel()
    }

    var monthlyProduct: Product? { product(id: ProductID.monthly) }
    var yearlyProduct: Product? { product(id: ProductID.yearly) }
    var planDisplayName: String {
        guard isPremium else { return "Sweezy Free" }
        return entitlementStatus == "trial" ? "Sweezy Plus · Trial" : "Sweezy Plus"
    }
    var planDetails: String {
        guard isPremium else { return "Базовий доступ".localized }
        let period = entitlementPlan == "yearly" ? "Річний план".localized : entitlementPlan == "monthly" ? "Місячний план".localized : "Активний план".localized
        guard let entitlementExpiresAt else { return period }
        return "%@ · до %@".localized(with: "\(period)", "\(entitlementExpiresAt.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: AppLanguage.current.locale)))")
    }

    /// Loads products and entitlements. Many screens call this on appear, so repeat calls within
    /// five minutes are skipped unless `force` is set (purchase, restore, explicit refresh).
    func load(force: Bool = false) async {
        guard !isLoading else { return }
        let account = Self.currentAccountKey
        if !force, let lastLoadedAt, Date().timeIntervalSince(lastLoadedAt) < 300,
           account == lastLoadedAccount { return }
        isLoading = true
        defer { isLoading = false }
        lastLoadedAt = Date()
        lastLoadedAccount = account

        do {
            let plans = try await fetchProducts(ProductID.all).sorted { $0.price < $1.price }
            update(\.products, to: plans)
            if let subscription = monthlyProduct?.subscription,
               subscription.introductoryOffer?.paymentMode == .freeTrial {
                update(\.isMonthlyTrialEligible, to: await subscription.isEligibleForIntroOffer)
            } else {
                update(\.isMonthlyTrialEligible, to: false)
            }
            if let subscription = yearlyProduct?.subscription,
               let offer = subscription.introductoryOffer {
                let eligible = await subscription.isEligibleForIntroOffer
                update(\.isYearlyTrialEligible, to: eligible && offer.paymentMode == .freeTrial)
                update(\.yearlyIntroOffer, to: eligible && offer.paymentMode != .freeTrial ? offer : nil)
            } else {
                update(\.isYearlyTrialEligible, to: false)
                update(\.yearlyIntroOffer, to: nil)
            }
        } catch {
            // No answer is not an answer to rest on: the next screen asks again.
            lastLoadedAt = nil
            update(\.products, to: [])
            update(\.isMonthlyTrialEligible, to: false)
            update(\.isYearlyTrialEligible, to: false)
            update(\.yearlyIntroOffer, to: nil)
        }
        // An app whose plans are not on sale yet gets an empty list, not an error.
        update(\.productsUnavailable, to: products.isEmpty)

        await refreshEntitlements()
    }

    /// Many screens watch this object, and each assignment draws them anew, also when nothing is different.
    private func update<Value: Equatable>(_ property: ReferenceWritableKeyPath<SubscriptionManager, Value>, to value: Value) {
        if self[keyPath: property] != value { self[keyPath: property] = value }
    }

    func purchase(productID: String) async -> Bool {
        guard let product = product(id: productID) else {
            lastError = PurchaseError.productUnavailable.localizedDescription
            return false
        }

        purchasingProductID = productID
        lastError = nil
        defer { purchasingProductID = nil }

        do {
            let options: Set<Product.PurchaseOption>
            if let rawUserID = KeychainStore.get("user_id"), let accountToken = UUID(uuidString: rawUserID) {
                options = [.appAccountToken(accountToken)]
            } else {
                options = []
            }
            switch try await product.purchase(options: options) {
            case .success(let verification):
                let transaction = try verified(verification)
                _ = await syncWithBackend(verification.jwsRepresentation)
                await transaction.finish()
                await refreshEntitlements()
                if isPremium {
                    isMonthlyTrialEligible = false
                    TelemetryService.current?.track(.plusPurchased, source: "storekit", meta: ["product": productID])
                } else {
                    lastError = PurchaseError.pending.localizedDescription
                }
                return isPremium
            case .pending:
                lastError = PurchaseError.pending.localizedDescription
            case .userCancelled:
                break
            @unknown default:
                lastError = "Невідомий статус покупки.".localized
            }
        } catch {
            lastError = error.localizedDescription
        }
        return false
    }

    /// True when Plus is active afterwards. Otherwise `lastError` says why, or is nil when the
    /// person closed Apple's sign-in themselves.
    func restorePurchases() async -> Bool {
        lastError = nil
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if !isPremium {
                lastError = "Активну підписку не знайдено.".localized
            }
            return isPremium
        } catch StoreKitError.userCancelled {
            return false
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func refreshEntitlements() async {
        var activeTransaction: String?

        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  ProductID.all.contains(transaction.productID),
                  transaction.revocationDate == nil else { continue }

            if let expirationDate = transaction.expirationDate,
               expirationDate <= Date() { continue }

            activeTransaction = result.jwsRepresentation
            break
        }

        update(\.hasStoreSubscription, to: activeTransaction != nil)
        var syncIssue: ServerSyncIssue?
        if let activeTransaction {
            syncIssue = await syncWithBackend(activeTransaction)
        }

        if KeychainStore.get("access_token") != nil,
           let server = await APIClient.fetchEntitlements() {
            update(\.isPremium, to: hasStoreSubscription || server.is_premium)
            update(\.entitlementStatus, to: server.status)
            update(\.entitlementPlan, to: server.plan)
            update(\.entitlementProvider, to: server.provider)
            update(\.entitlementExpiresAt, to: Self.parseDate(server.expire_at))
            update(\.freeUsesRemaining, to: server.free_uses_remaining ?? ["cv_tools": server.cv_free_uses_remaining])
            // Synced fine but the server still says free: treat it as not confirmed yet.
            update(\.serverSyncIssue, to: server.is_premium || !hasStoreSubscription ? nil : (syncIssue ?? .unavailable))
        } else {
            // Signed in but no answer from the server: Plus may be hidden by that, so the next screen asks again.
            if KeychainStore.get("access_token") != nil { lastLoadedAt = nil }
            update(\.isPremium, to: hasStoreSubscription)
            update(\.entitlementStatus, to: hasStoreSubscription ? "premium" : "free")
            update(\.entitlementPlan, to: nil)
            update(\.entitlementProvider, to: hasStoreSubscription ? "apple" : nil)
            update(\.entitlementExpiresAt, to: nil)
            update(\.serverSyncIssue, to: hasStoreSubscription ? (syncIssue ?? .unavailable) : nil)
        }
        #if DEBUG
        applyScreenshotMembership()
        #endif
    }

    #if DEBUG
    /// `-screenshotPlusMember` shows a yearly Plus member for screenshots; add `-screenshotPlusPending`
    /// for a purchase Apple accepted but the server has not confirmed yet. Debug builds only.
    private func applyScreenshotMembership() {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-screenshotPlusMember") else { return }
        isPremium = true
        hasStoreSubscription = true
        entitlementStatus = "premium"
        entitlementPlan = "yearly"
        entitlementProvider = "apple"
        entitlementExpiresAt = Calendar.current.date(byAdding: .year, value: 1, to: Date())
        serverSyncIssue = arguments.contains("-screenshotPlusPending") ? .unavailable : nil
    }
    #endif

    /// Sends the Apple subscription to the server again, for the "Try again" button.
    func retryServerConfirmation() async {
        guard !isConfirmingPurchase else { return }
        isConfirmingPurchase = true
        defer { isConfirmingPurchase = false }
        await refreshEntitlements()
    }

    /// Plus paid through Apple on this Apple ID, so Apple's own screen can manage it.
    var canManageInAppStore: Bool {
        hasStoreSubscription || entitlementProvider == "apple"
    }

    /// Apple's sheet to change plan or cancel. Falls back to the App Store web page.
    func showManageSubscriptions() async {
        if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
            do {
                try await AppStore.showManageSubscriptions(in: scene)
                await refreshEntitlements()
                return
            } catch {}
        }
        if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
            await UIApplication.shared.open(url)
        }
    }

    /// Length of the free trial on a product in days, from its App Store intro offer (nil if none).
    func trialDays(for productID: String) -> Int? {
        guard let offer = product(id: productID)?.subscription?.introductoryOffer,
              offer.paymentMode == .freeTrial else { return nil }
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

    /// How much cheaper a year is than twelve months, in whole percent (nil until both prices load).
    var yearlySavingsPercent: Int? {
        guard let monthly = monthlyProduct?.price, let yearly = yearlyProduct?.price, monthly > 0 else { return nil }
        let twelve = monthly * 12
        let saving = (twelve - yearly) / twelve * 100
        // NSDecimalNumber.intValue is unreliable for fractional decimals; go through Double.
        let value = Int(NSDecimalNumber(decimal: saving).doubleValue.rounded(.down))
        return value > 0 ? value : nil
    }

    /// The yearly price spread over twelve months, formatted like the product's own price.
    var yearlyPricePerMonth: String? {
        guard let yearly = yearlyProduct else { return nil }
        return (yearly.price / 12).formatted(yearly.priceFormatStyle)
    }

    /// The first-year price of a paid intro offer, e.g. "19.95 CHF". Nil unless the App Store returned
    /// one and this person can still get it.
    var yearlyIntroPrice: String? {
        guard let offer = yearlyIntroOffer, offer.paymentMode == .payUpFront else { return nil }
        return offer.displayPrice
    }

    /// "Plus for all of 2027 — 19.95 CHF for the first year" for the plan card in the festive season.
    /// Nil until the App Store returns a price, so the card never promises one that cannot be bought.
    func festivePlanLine(on date: Date = Date()) -> String? {
        let year = "\(FestiveSeason.newYear(for: date))"
        if let yearlyIntroPrice {
            return "settings.festive.plan_line.intro".localized(with: year, yearlyIntroPrice)
        }
        return displayPrice(for: ProductID.yearly).map { "settings.festive.plan_line.yearly".localized(with: year, $0) }
    }

    /// Apple's sheet for redeeming offer codes (NGO and community promo codes).
    func presentOfferCodeRedemption() {
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else { return }
        Task {
            try? await AppStore.presentOfferCodeRedeemSheet(in: scene)
            await load(force: true)
        }
    }

    /// The price from the App Store; nil when there is none, so no screen can show a made-up one.
    func displayPrice(for productID: String) -> String? {
        product(id: productID)?.displayPrice
    }

    private func product(id: String) -> Product? {
        products.first { $0.id == id }
    }

    private static func parseDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        return ISO8601DateFormatter().date(from: value)
    }

    private func verified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let safe): return safe
        case .unverified: throw PurchaseError.verificationFailed
        }
    }

    private func observeTransactionUpdates() -> Task<Void, Never> {
        Task { [weak self] in
            for await result in Transaction.updates {
                guard !Task.isCancelled else { return }
                // Business placement products are credited and finished by BusinessStoreManager.
                guard case .verified(let transaction) = result,
                      ProductID.all.contains(transaction.productID) else { continue }
                _ = await self?.syncWithBackend(result.jwsRepresentation)
                await transaction.finish()
                await self?.refreshEntitlements()
            }
        }
    }

    private static var currentAccountKey: String {
        if let userID = KeychainStore.get("user_id") { return userID }
        return KeychainStore.get("access_token") == nil ? "guest" : "signed-in"
    }

    private func syncWithBackend(_ signedTransaction: String) async -> ServerSyncIssue? {
        guard KeychainStore.get("access_token") != nil else { return .signInRequired }
        do {
            _ = try await APIClient.syncAppleTransaction(signedTransaction)
            return nil
        } catch let error as NSError where error.domain == "API" && error.code == 409 {
            return .otherAccount
        } catch {
            return .unavailable
        }
    }
}
