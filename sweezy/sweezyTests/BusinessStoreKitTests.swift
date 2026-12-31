import StoreKit
import StoreKitTest
import Testing
import XCTest
@testable import sweezy

/// The business products against a local App Store with the prices, trials and codes of the design.
final class BusinessStoreKitTests: XCTestCase {
    private typealias ID = BusinessStoreManager.ProductID
    private var session: SKTestSession!
    private var configurationURL: URL!

    override func setUpWithError() throws {
        configurationURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("SweezyBusiness.storekit")
        session = try SKTestSession(contentsOf: configurationURL)
        session.clearTransactions()
        session.resetToDefaultState()
        session.disableDialogs = true
    }

    /// See StoreKitSubscriptionTests: a purchase that stays on the simulator would show up in the app itself.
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

    @MainActor
    private func store(_ answer: BusinessPlanInfo? = nil) -> BusinessStoreManager {
        BusinessStoreManager(
            sync: { _ in
                guard let answer else { throw URLError(.notConnectedToInternet) }
                return answer
            },
            userID: { "11111111-1111-4111-8111-111111111111" }
        )
    }

    // MARK: Prices and trials

    func testConfigurationMatchesTheDesign() throws {
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: configurationURL)) as? [String: Any])
        let groups = try XCTUnwrap(root["subscriptionGroups"] as? [[String: Any]])
        XCTAssertEqual(groups.count, 1, "one group, so nobody can hold Pro and Business at once")
        let plans = groups.flatMap { $0["subscriptions"] as? [[String: Any]] ?? [] }
        let expected: [(id: String, level: Int, price: String, period: String, launch: String, mode: String, offer: String, percent: Decimal)] = [
            (ID.pro, 2, "19.00", "P1M", "3.80", "payAsYouGo", "launch-pro-month", 80),
            (ID.proYearly, 2, "190.00", "P1Y", "19.00", "payUpFront", "launch-pro-year", 90),
            (ID.business, 1, "29.00", "P1M", "5.80", "payAsYouGo", "launch-business-month", 80),
            (ID.businessYearly, 1, "290.00", "P1Y", "29.00", "payUpFront", "launch-business-year", 90)
        ]
        XCTAssertEqual(plans.count, expected.count)
        for item in expected {
            let plan = try XCTUnwrap(plans.first { $0["productID"] as? String == item.id })
            XCTAssertEqual(plan["groupNumber"] as? Int, item.level)
            XCTAssertEqual(plan["displayPrice"] as? String, item.price)
            XCTAssertEqual(plan["recurringSubscriptionPeriod"] as? String, item.period)
            let trial = try XCTUnwrap(plan["introductoryOffer"] as? [String: Any])
            XCTAssertEqual(trial["paymentMode"] as? String, "free")
            XCTAssertEqual(trial["subscriptionPeriod"] as? String, "P2W")
            let code = try XCTUnwrap((plan["codeOffers"] as? [[String: Any]])?.first)
            XCTAssertEqual(code["referenceName"] as? String, item.offer)
            XCTAssertEqual(code["displayPrice"] as? String, item.launch)
            XCTAssertEqual(code["paymentMode"] as? String, item.mode)
            XCTAssertEqual(code["eligibility"] as? [String], ["new"])
            XCTAssertEqual(code["isStackable"] as? Bool, true, "the free days come first, then the launch price")
            let price = try XCTUnwrap(Decimal(string: item.price)), launch = try XCTUnwrap(Decimal(string: item.launch))
            XCTAssertLessThanOrEqual(launch * 100, price * (100 - item.percent), "\(item.id): the advertised percent must be true")
        }
    }

    @MainActor
    func testStoreShowsPricesAndFourteenFreeDays() async throws {
        let store = store()
        await store.load()
        XCTAssertEqual(Set(store.shelf.items.keys), ID.all)
        XCTAssertTrue(store.shelf.isTrialEligible)
        XCTAssertNil(store.shelf.renewal)
        for id in ID.plans { XCTAssertEqual(store.item(id)?.trialDays, 14, id) }
        XCTAssertNil(store.item(ID.boost)?.trialDays)
        XCTAssertEqual(store.item(ID.pro)?.price, 19)
        XCTAssertEqual(store.item(ID.boost)?.price, 9)
        XCTAssertEqual(store.item(ID.pro)?.displayPrice, store.product(ID.pro)?.displayPrice)
        // The launch price is written the way Apple writes the normal one.
        let pro = try XCTUnwrap(store.item(ID.pro))
        XCTAssertEqual(pro.display(pro.price), pro.displayPrice)
        XCTAssertEqual(store.offer(.pro, .month, plan: nil), .trial(days: 14))
    }

    @MainActor
    func testNoSecondTrialAfterTheFirst() async throws {
        _ = try await session.buyProduct(identifier: ID.pro)
        try session.expireSubscription(productIdentifier: ID.pro)
        let store = store()
        await store.load(force: true)
        XCTAssertFalse(store.shelf.isTrialEligible)
        XCTAssertEqual(store.offer(.business, .year, plan: nil), .normal, "one trial for the whole group")
    }

    // MARK: Launch code

    /// The heart of the launch offer: nothing today, the lower price once, then the normal price.
    @MainActor
    func testCodeGivesTheFreeDaysFirstThenTheLaunchPriceOnce() async throws {
        let first = try await session.buyProduct(identifier: ID.pro, options: [.codeOffer(referenceName: "launch-pro-month")])
        XCTAssertEqual(first.offer?.type, .introductory)
        XCTAssertEqual(first.price, 0)
        let store = store()
        await store.load(force: true)
        let pro = try XCTUnwrap(store.item(ID.pro))
        let launch = try XCTUnwrap(Decimal(string: "3.80"))
        XCTAssertEqual(store.shelf.renewal?.productID, ID.pro)
        XCTAssertEqual(store.shelf.renewal?.willAutoRenew, true)
        XCTAssertEqual(store.shelf.renewal?.nextPrice, pro.display(launch), "the status line names the launch price")

        try session.forceRenewalOfSubscription(productIdentifier: ID.pro)
        let second = try await renewal(after: first)
        XCTAssertEqual(second.offer?.type, .code)
        XCTAssertEqual(second.price, launch)
        await store.load(force: true)
        XCTAssertEqual(store.shelf.renewal?.nextPrice, pro.displayPrice)

        try session.forceRenewalOfSubscription(productIdentifier: ID.pro)
        let third = try await renewal(after: second)
        XCTAssertNil(third.offer)
        XCTAssertEqual(third.price, 19)
    }

    private func renewal(after old: Transaction) async throws -> Transaction {
        for _ in 0..<40 {
            if case .verified(let latest)? = await Transaction.latest(for: old.productID), latest.id != old.id { return latest }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        struct NoRenewal: Error {}
        throw NoRenewal()
    }

    // MARK: Changing the plan

    @MainActor
    func testUpgradeStartsAtOnce() async throws {
        _ = try await session.buyProduct(identifier: ID.pro)
        _ = try await session.buyProduct(identifier: ID.business)
        let store = store()
        await store.load(force: true)
        XCTAssertEqual(store.shelf.renewal?.productID, ID.business)
        XCTAssertFalse(store.shelf.isTrialEligible)
    }

    @MainActor
    func testMonthToYearIsOrderedForTheNextPayment() async throws {
        _ = try await session.buyProduct(identifier: ID.business)
        _ = try await session.buyProduct(identifier: ID.businessYearly)
        let store = store()
        var renewal: BusinessRenewal?
        for _ in 0..<20 {
            await store.load(force: true)
            renewal = store.shelf.renewal
            if renewal?.nextProductID == ID.businessYearly { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        print("month to year: now \(renewal?.productID ?? "nil"), next \(renewal?.nextProductID ?? "nil"), entitled \(await entitled())")
        XCTAssertEqual(renewal?.nextProductID, ID.businessYearly)
    }

    private func entitled() async -> [String] {
        var found: [String] = []
        for await result in Transaction.currentEntitlements { if case .verified(let transaction) = result { found.append(transaction.productID) } }
        return found
    }

    /// `buyProduct` returns before StoreKit lists the purchase, and `checkAtStart` reads that list only once.
    private func waitUntilEntitled(to productID: String) async throws {
        for _ in 0..<40 {
            if await entitled().contains(productID) { return }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        struct NotListed: Error {}
        throw NotListed()
    }

    // MARK: Reporting to the server

    @MainActor
    func testPlanFromACodeIsReportedAtStart() async throws {
        _ = try await session.buyProduct(identifier: ID.proYearly, options: [.codeOffer(referenceName: "launch-pro-year")])
        try await waitUntilEntitled(to: ID.proYearly)
        var signed: [String] = []
        let store = BusinessStoreManager(
            sync: { signed.append($0); return try BusinessStoreCheckTests.plan("pro") },
            userID: { "11111111-1111-4111-8111-111111111111" }
        )
        await store.checkAtStart()
        XCTAssertFalse(signed.isEmpty)
        XCTAssertEqual(store.lastPlan?.tier, .pro)
        let check = await store.refreshPurchases()
        XCTAssertEqual(check, .arrived)
    }
}

/// The check of purchases made elsewhere, with a pretended App Store and server.
@MainActor
struct BusinessStoreCheckTests {
    private typealias ID = BusinessStoreManager.ProductID
    private static let me = "11111111-1111-4111-8111-111111111111"

    nonisolated static func plan(_ tier: String) throws -> BusinessPlanInfo {
        let json = """
        {"plan":"\(tier)","effective_plan":"\(tier)","is_boosted":false,"usage":{},"product_ids":[],
         "limits":{"services":3,"offers":0,"quick_replies":5,"stats_days":7,"documents":false,"ai_receptionist":false,"team_members":0}}
        """
        return try ChatAPI.decoder.decode(BusinessPlanInfo.self, from: Data(json.utf8))
    }

    private static func refusal(_ status: Int, _ code: String) -> NSError {
        APIErrorText.error(domain: "BusinessProAPI", status: status, data: Data(#"{"detail":{"code":"\#(code)"}}"#.utf8))
    }

    private final class Calls { var synced = 0; var finished = 0 }

    private func store(_ product: String = ID.pro, owner: String? = nil, user: @escaping () -> String? = { me }, calls: Calls, answer: @escaping () throws -> BusinessPlanInfo) -> BusinessStoreManager {
        BusinessStoreManager(
            fetchProducts: { _ in [] },
            purchases: { _ in [.init(id: 7, productID: product, signed: "signed", owner: owner.flatMap(UUID.init), finish: { calls.finished += 1 })] },
            sync: { _ in calls.synced += 1; return try answer() },
            userID: user
        )
    }

    @Test(arguments: [(404, "business_profile_required"), (422, "business_purchase_other_account")])
    func startIsSilentWhenThePurchaseBelongsElsewhere(status: Int, code: String) async {
        let calls = Calls()
        let store = store(calls: calls) { throw Self.refusal(status, code) }
        await store.checkAtStart()
        await store.load()
        #expect(store.lastError == nil && !store.hasUnconfirmedPurchase)
        #expect(calls.synced == 2 && calls.finished == 0, "one purchase in both lists is reported once per check, and stays open")
        await store.checkAtStart()
        #expect(calls.synced == 2, "a clear no is not asked again for the same person")
    }

    @Test func startAsksAgainOnlyAfterNoAnswer() async {
        let calls = Calls()
        var isOnline = false
        let store = store(calls: calls) {
            guard isOnline else { throw URLError(.notConnectedToInternet) }
            return try Self.plan("pro")
        }
        await store.checkAtStart()
        #expect(store.lastError == nil && calls.finished == 0)
        isOnline = true
        await store.checkAtStart()
        #expect(calls.synced == 2 && calls.finished == 1 && store.lastPlan?.tier == .pro)
        await store.checkAtStart()
        #expect(calls.synced == 2)
    }

    @Test func startDoesNothingWithoutAnAccountAndRunsForEachPerson() async {
        let calls = Calls()
        var user: String?
        let store = store(user: { user }, calls: calls) { try Self.plan("pro") }
        await store.checkAtStart()
        #expect(calls.synced == 0)
        user = Self.me
        await store.checkAtStart()
        user = "22222222-2222-4222-8222-222222222222"
        await store.checkAtStart()
        #expect(calls.synced == 2)
    }

    @Test func ownOpenPurchaseIsMentionedCalmly() async {
        let calls = Calls()
        var isOnline = false
        let store = store(owner: Self.me, calls: calls) {
            guard isOnline else { throw URLError(.timedOut) }
            return try Self.plan("pro")
        }
        await store.checkAtStart()
        #expect(store.hasUnconfirmedPurchase && store.lastError == nil)
        isOnline = true
        await store.checkAtStart()
        #expect(!store.hasUnconfirmedPurchase)
    }

    @Test func waitingScreenLearnsWhatHappened() async throws {
        let calls = Calls()
        #expect(await store(calls: calls) { try Self.plan("pro") }.refreshPurchases() == .arrived)
        #expect(await store(calls: calls) { throw URLError(.timedOut) }.refreshPurchases() == .nothing)
        #expect(await store(ID.boost, calls: calls) { try Self.plan("pro") }.refreshPurchases() == .nothing, "a boost is not a plan")
        let refused = Self.refusal(422, "business_purchase_other_account")
        #expect(await store(calls: calls) { throw refused }.refreshPurchases() == .otherAccount("api.error.code.business_purchase_other_account".localized))
    }

    @Test func freeBoostNamesTheProblem() async throws {
        func claim(_ signed: String?, _ send: @escaping (String) async throws -> BusinessPlanInfo) async -> Result<BusinessPlanInfo, BusinessStoreManager.FreeBoostProblem> {
            await BusinessStoreManager(purchases: { _ in [] }, userID: { nil }, appTransaction: { signed }, sendClaim: send).claimFreeBoost()
        }
        #expect(await claim(nil) { _ in try Self.plan("free") }.failure == .appleFailed)
        let refused = await claim("signed") { _ in throw Self.refusal(409, "business_contact_required") }
        #expect(refused.failure == .server(code: "business_contact_required", message: "api.error.code.business_contact_required".localized))
        let plan = try await claim("signed") { _ in try Self.plan("free") }.get()
        #expect(plan.tier == .free)
    }
}

private extension Result {
    var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
