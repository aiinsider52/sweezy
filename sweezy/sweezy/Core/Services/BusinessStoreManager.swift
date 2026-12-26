import Foundation
import StoreKit

/// StoreKit purchases for business placement: monthly Pro/Business plans and consumable 7-day boosts.
/// The backend is the source of truth; a transaction is finished only after the server credited it.
@MainActor
final class BusinessStoreManager: ObservableObject {
    static let shared = BusinessStoreManager()

    enum ProductID {
        static let pro = "sweezy_business_pro_monthly"
        static let business = "sweezy_business_max_monthly"
        static let boost = "sweezy_business_boost_7d"
        static let all: Set<String> = [pro, business, boost]

        static func plan(_ tier: BusinessPlanTier) -> String? {
            switch tier {
            case .free: return nil
            case .pro: return pro
            case .business: return business
            }
        }
    }

    @Published private(set) var products: [Product] = []
    @Published private(set) var isLoading = false
    /// The App Store has answered at least once, with products or without.
    @Published private(set) var hasLoaded = false
    @Published private(set) var purchasingProductID: String?
    @Published private(set) var lastPlan: BusinessPlanInfo?
    @Published var lastError: String?

    private var updatesTask: Task<Void, Never>?
    private let fetchProducts: (Set<String>) async throws -> [Product]

    /// Tests pass their own App Store answer; the app uses `shared`.
    init(fetchProducts: @escaping (Set<String>) async throws -> [Product] = { try await Product.products(for: $0) }) {
        self.fetchProducts = fetchProducts
        updatesTask = Task { [weak self] in
            for await result in Transaction.updates {
                guard !Task.isCancelled else { return }
                guard case .verified(let transaction) = result, ProductID.all.contains(transaction.productID) else { continue }
                if await self?.credit(result.jwsRepresentation) == true {
                    await transaction.finish()
                }
            }
        }
    }

    deinit { updatesTask?.cancel() }

    func product(_ id: String) -> Product? { products.first { $0.id == id } }

    /// The App Store answered and this product is not on sale: no price to show, nothing to buy.
    func isUnavailable(_ id: String) -> Bool { hasLoaded && product(id) == nil }

    func load(force: Bool = false) async {
        guard !isLoading, force || products.isEmpty else { return }
        isLoading = true
        // No answer and an empty list end the same way for the person, see `isUnavailable`.
        products = (try? await fetchProducts(ProductID.all)) ?? []
        hasLoaded = true
        isLoading = false
        await creditUnfinished()
    }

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
        if let rawUserID = KeychainStore.get("user_id"), let token = UUID(uuidString: rawUserID) {
            options.insert(.appAccountToken(token))
        }
        do {
            switch try await product.purchase(options: options) {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    lastError = "Apple не вдалося підтвердити покупку.".localized
                    return nil
                }
                guard await credit(verification.jwsRepresentation) else {
                    lastError = "business.store.sync_failed".localized
                    return nil
                }
                await transaction.finish()
                return lastPlan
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
        await creditUnfinished()
        var restored = false
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, ProductID.all.contains(transaction.productID) else { continue }
            if await credit(result.jwsRepresentation) { restored = true }
        }
        if restored {
            lastError = nil
        } else if lastError == nil {
            lastError = "business.plans.restore.none".localized
        }
        return restored
    }

    private func creditUnfinished() async {
        for await result in Transaction.unfinished {
            guard case .verified(let transaction) = result, ProductID.all.contains(transaction.productID) else { continue }
            if await credit(result.jwsRepresentation) {
                await transaction.finish()
            }
        }
    }

    private func credit(_ signedTransaction: String) async -> Bool {
        guard KeychainStore.get("access_token") != nil else { return false }
        do {
            lastPlan = try await BusinessProAPI.syncApplePurchase(signedTransaction)
            return true
        } catch {
            lastError = "business.store.sync_failed".localized
            return false
        }
    }
}
