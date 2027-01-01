import Foundation
import StoreKit
import Testing
@testable import sweezy

/// Without products from the App Store no screen may name a price, and "try again" must really ask again.
/// Prices that do arrive are covered by StoreKitSubscriptionTests.
@MainActor
struct PaywallAvailabilityTests {
    private let december = Date(timeIntervalSince1970: 1_798_286_400) // 26 December 2026

    @Test func emptyListMeansNoPriceAnywhere() async {
        let manager = SubscriptionManager(fetchProducts: { _ in [] })
        #expect(!manager.productsUnavailable, "still waiting for the first answer")

        await manager.load()
        #expect(manager.productsUnavailable)
        for id in SubscriptionManager.ProductID.all { #expect(manager.displayPrice(for: id) == nil) }
        #expect(manager.yearlyPricePerMonth == nil && manager.yearlySavingsPercent == nil)
        #expect(manager.yearlyIntroPrice == nil)
        #expect(manager.trialDays(for: SubscriptionManager.ProductID.monthly) == nil)
        #expect(manager.festivePlanLine(on: december) == nil, "Settings promises nothing either")
        #expect(manager.lastError == nil, "an answer without plans is not the result of a purchase")
    }

    @Test func failedRequestCountsAsUnavailableToo() async {
        let manager = SubscriptionManager(fetchProducts: { _ in throw URLError(.notConnectedToInternet) })
        await manager.load()
        #expect(manager.productsUnavailable)
        #expect(manager.festivePlanLine(on: december) == nil)
    }

    @Test func retryAsksTheAppStoreAgain() async {
        var requests = 0
        let manager = SubscriptionManager(fetchProducts: { _ in
            requests += 1
            return []
        })
        await manager.load()
        await manager.load(force: true)
        #expect(requests == 2)
        #expect(!manager.isLoading, "the button can be used again")
    }

    /// Plans are not on sale yet, and Home asks each time it appears.
    /// With somebody signed in, a server that does not answer is asked again too, so the count would say nothing.
    @Test(.enabled(if: KeychainStore.get("access_token") == nil))
    func anEmptyAnswerIsRememberedButAnErrorIsNot() async {
        var requests = 0
        var isOffline = true
        let manager = SubscriptionManager(fetchProducts: { _ in
            requests += 1
            if isOffline { throw URLError(.notConnectedToInternet) }
            return []
        })
        await manager.load()
        isOffline = false
        await manager.load()
        #expect(requests == 2, "an error is no answer")
        await manager.load()
        #expect(requests == 2, "an empty list is one")
    }

    @Test func buyingWithoutAProductSaysWhy() async {
        let manager = SubscriptionManager(fetchProducts: { _ in [] })
        #expect(await manager.purchase(productID: SubscriptionManager.ProductID.yearly) == false)
        #expect(manager.lastError != nil)
    }

    @Test func businessPlansAreUnavailableOnlyAfterAnAnswer() async {
        var requests = 0
        let store = BusinessStoreManager(fetchProducts: { _ in
            requests += 1
            if requests == 1 { throw URLError(.timedOut) }
            return []
        }, purchases: { _ in [] })
        #expect(BusinessStoreManager.ProductID.all.allSatisfy { !store.isUnavailable($0) })

        await store.load()
        #expect(BusinessStoreManager.ProductID.all.allSatisfy { store.isUnavailable($0) })
        #expect(store.lastError == nil)
        #expect(store.loadFailed, "no answer is told apart from an empty shop")

        await store.load(force: true)
        #expect(requests == 2)
        #expect(!store.loadFailed, "the App Store answered: nothing is on sale")
        #expect(BusinessStoreManager.ProductID.all.allSatisfy { store.isUnavailable($0) })
        #expect(!store.isLoading)
    }
}
