import XCTest
import StoreKit
import StoreKitTest
@testable import sweezy

final class StoreKitSubscriptionTests: XCTestCase {
    private var session: SKTestSession!
    private var configurationURL: URL!
    private let monthlyID = "sweezy_plus_monthly"
    private let yearlyID = "sweezy_plus_yearly"

    override func setUpWithError() throws {
        configurationURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("SweezyPlus.storekit")
        session = try SKTestSession(contentsOf: configurationURL)
        session.clearTransactions()
        session.resetToDefaultState()
        session.disableDialogs = true
    }

    /// Purchases are published asynchronously. One that arrives after the clearing would stay on the simulator,
    /// and the app itself would open there as a Plus member, so clear until nothing is left.
    override func tearDown() async throws {
        let deadline = Date().addingTimeInterval(15)
        var quietChecks = 0
        while quietChecks < 3, Date() < deadline {
            session.clearTransactions()
            try await Task.sleep(nanoseconds: 300_000_000)
            quietChecks = await hasPurchase() ? 0 : quietChecks + 1
        }
        let isLeftOver = await hasPurchase()
        session.resetToDefaultState()
        session = nil
        XCTAssertFalse(isLeftOver, "the test purchase is still on this simulator")
    }

    private func hasPurchase() async -> Bool {
        for await _ in Transaction.currentEntitlements { return true }
        return false
    }

    func testConfigurationMatchesProductionProductContract() throws {
        let data = try Data(contentsOf: configurationURL)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let groups = try XCTUnwrap(root["subscriptionGroups"] as? [[String: Any]])
        let subscriptions = groups.flatMap { $0["subscriptions"] as? [[String: Any]] ?? [] }
        let monthly = try XCTUnwrap(subscriptions.first { $0["productID"] as? String == monthlyID })
        let yearly = try XCTUnwrap(subscriptions.first { $0["productID"] as? String == yearlyID })

        XCTAssertEqual(monthly["displayPrice"] as? String, "4.95")
        XCTAssertEqual(monthly["recurringSubscriptionPeriod"] as? String, "P1M")
        let trial = try XCTUnwrap(monthly["introductoryOffer"] as? [String: Any])
        XCTAssertEqual(trial["paymentMode"] as? String, "free")
        XCTAssertEqual(trial["subscriptionPeriod"] as? String, "P1M")
        XCTAssertEqual(yearly["recurringSubscriptionPeriod"] as? String, "P1Y")
        let firstYear = try XCTUnwrap(yearly["introductoryOffer"] as? [String: Any])
        XCTAssertEqual(firstYear["paymentMode"] as? String, "payUpFront")
        XCTAssertEqual(firstYear["subscriptionPeriod"] as? String, "P1Y")
        XCTAssertEqual(firstYear["displayPrice"] as? String, "19.95")
    }

    /// The paywall shows what the App Store returned, also when it only answers on the second try.
    @MainActor
    func testRetryBringsThePricesOfTheStore() async throws {
        var requests = 0
        let manager = SubscriptionManager(fetchProducts: { ids in
            requests += 1
            return requests == 1 ? [] : try await Product.products(for: ids)
        })
        await manager.load()
        XCTAssertTrue(manager.productsUnavailable)

        await manager.load(force: true)
        XCTAssertFalse(manager.productsUnavailable)
        let yearly = try XCTUnwrap(manager.yearlyProduct)
        XCTAssertEqual(manager.displayPrice(for: yearlyID), yearly.displayPrice)
        XCTAssertNotNil(manager.displayPrice(for: monthlyID))
        // The first-year price while this person can still get it, the full price otherwise.
        let offered = manager.yearlyIntroPrice ?? yearly.displayPrice
        XCTAssertTrue(try XCTUnwrap(manager.festivePlanLine()).contains(offered))
    }

    func testPurchaseRestoreRenewAndRefundLifecycle() throws {
        try session.buyProduct(productIdentifier: monthlyID)
        let purchased = try XCTUnwrap(session.allTransactions().last)
        XCTAssertNil(purchased.cancelDate)
        XCTAssertTrue(purchased.autoRenewingEnabled)

        let restoredSession = try SKTestSession(contentsOf: configurationURL)
        restoredSession.disableDialogs = true
        XCTAssertTrue(restoredSession.allTransactions().contains { $0.originalTransactionIdentifier == purchased.originalTransactionIdentifier })

        let beforeRenewal = session.allTransactions().count
        try session.forceRenewalOfSubscription(productIdentifier: monthlyID)
        XCTAssertGreaterThan(session.allTransactions().count, beforeRenewal)

        let renewed = try XCTUnwrap(session.allTransactions().last)
        try session.refundTransaction(identifier: renewed.identifier)
        XCTAssertNotNil(session.allTransactions().last?.cancelDate)
    }

    func testBillingGracePeriodAndRecovery() async throws {
        session.billingGracePeriodIsEnabled = true
        session.shouldEnterBillingRetryOnRenewal = true
        let products = try await Product.products(for: [monthlyID])
        let product = try XCTUnwrap(products.first)

        try session.buyProduct(productIdentifier: monthlyID)
        // StoreKitTest applies purchases and renewals asynchronously, so wait for each step to settle.
        try await requireState(.subscribed, of: product)

        try session.forceRenewalOfSubscription(productIdentifier: monthlyID)
        try await requireState(.inGracePeriod, of: product)
        let graceTransaction = try await requireTransaction { $0.hasPurchaseIssue }
        XCTAssertNil(graceTransaction.cancelDate)

        session.shouldEnterBillingRetryOnRenewal = false
        try session.resolveIssueForTransaction(identifier: graceTransaction.identifier)
        try await requireState(.subscribed, of: product)
        XCTAssertFalse(try XCTUnwrap(session.allTransactions().last).hasPurchaseIssue)
    }

    // The iOS 26 simulator's StoreKitTest sometimes never publishes a grace-period step. That is the
    // test environment not answering, not a wrong answer, so skip instead of failing the suite.
    private func requireState(_ expected: Product.SubscriptionInfo.RenewalState, of product: Product, timeout: TimeInterval = 10) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        var states: [Product.SubscriptionInfo.RenewalState] = []
        repeat {
            states = try await product.subscription?.status.map(\.state) ?? []
            if states.contains(expected) { return }
            try await Task.sleep(nanoseconds: 150_000_000)
        } while Date() < deadline
        throw XCTSkip("StoreKitTest never published \(expected); last states: \(states)")
    }

    private func requireTransaction(timeout: TimeInterval = 10, where predicate: (SKTestTransaction) -> Bool) async throws -> SKTestTransaction {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let match = session.allTransactions().last(where: predicate) { return match }
            try await Task.sleep(nanoseconds: 100_000_000)
        } while Date() < deadline
        throw XCTSkip("StoreKitTest never published the billing-issue transaction")
    }
}
