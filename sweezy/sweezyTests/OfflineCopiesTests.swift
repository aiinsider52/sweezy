import XCTest
@testable import sweezy

/// What stays on the phone for a place without a connection, and what helps under an explained letter.
@MainActor
final class OfflineCopiesTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: Letters

    func testAScannedLetterSurvivesARestartUntilItIsExplained() {
        let url = folder.appendingPathComponent("scan.json")
        let slip = PaymentSlip(iban: "CH44", creditor: "Steueramt", amount: 12.5, currency: "CHF", reference: nil, message: nil)
        let scan = PendingLetterScan(text: "Sehr geehrte Frau Muster", payment: slip, pageCount: 2)
        LetterScanStore(url: { url }).keep(scan)
        let next = LetterScanStore(url: { url })
        XCTAssertEqual(next.scan?.text, scan.text)
        XCTAssertEqual(next.scan?.payment, slip)
        next.remove(UUID())
        XCTAssertNotNil(next.scan, "The answer for an older letter does not take this one away")
        next.remove(scan.id)
        XCTAssertNil(next.scan)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testAnotherAccountDoesNotSeeTheScannedLetter() {
        var account = "a"
        let folder = folder!
        let store = LetterScanStore(url: { folder.appendingPathComponent("\(account).json") })
        store.keep(PendingLetterScan(text: "Brief", payment: nil, pageCount: 1))
        account = "b"
        NotificationCenter.default.post(name: .accountScopeDidChange, object: nil)
        XCTAssertNil(store.scan)
    }

    private func letter(_ category: String, specialist: String? = nil) -> LetterExplanation {
        LetterExplanation(sender: "", category: category, title: "", summary: "", whatTheyWant: "", urgency: "low", steps: [], specialist: specialist, warnings: [])
    }

    func testHelpFitsTheLetterAndTheCountry() {
        XCTAssertEqual(LetterHelp.cards(for: letter("migration"), country: .switzerland), [.office("ch-migration-office"), .status, .practise(.office)])
        XCTAssertEqual(LetterHelp.cards(for: letter("tax"), country: .germany), [.taxHelper, .moreTime, .practise(.office)])
        XCTAssertEqual(LetterHelp.cards(for: letter("tax"), country: .switzerland, hasTimeLetter: false), [.taxHelper, .practise(.office)])
        XCTAssertEqual(LetterHelp.cards(for: letter("insurance"), country: .switzerland), [.insurance, .practise(.phone)])
        XCTAssertEqual(LetterHelp.cards(for: letter("insurance"), country: .austria), [.practise(.phone)], "Krankenkasse explains the Swiss system")
        XCTAssertTrue(LetterHelp.cards(for: letter("other", specialist: "legal"), country: .switzerland).isEmpty)
        XCTAssertTrue(LetterHelp.cards(for: letter("something new"), country: .switzerland).isEmpty)
    }

    func testCourtAndAppealsStartWithFreeAdvice() {
        for country in ResidenceCountry.allCases {
            XCTAssertEqual(LetterHelp.cards(for: letter("court"), country: country).first, .advice(country))
            let appeal = LetterHelp.cards(for: letter("migration", specialist: "legal"), country: country)
            XCTAssertEqual(appeal.first, .advice(country))
            XCTAssertEqual(appeal.count, 3)
            for card in LetterHelp.cards(for: letter("migration"), country: country) + LetterHelp.cards(for: letter("municipality"), country: country) {
                if case .office(let id) = card { XCTAssertNotNil(LetterHelp.office(id), id) }
            }
        }
    }

    // MARK: Businesses

    private func business(_ id: String, category: String = "beauty", languages: [String] = ["uk"]) throws -> BusinessSummary {
        let json: [String: Any] = [
            "user_id": id, "kind": "business", "display_name": "Салон \(id)", "category": category, "country_code": "CH", "subdivision_code": "ZH",
            "city": "Zürich", "languages": languages, "is_verified": false, "review_count": 0, "plan": "free", "is_sponsored": false
        ]
        return try ChatAPI.decoder.decode(BusinessSummary.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testTheCatalogueIsKeptPerCountryAndFiltered() throws {
        let copy = BusinessDirectoryCopy(items: [try business("1"), try business("2", languages: ["de"])], total: 2, offers: [])
        BusinessDirectoryCopy.write(copy, country: "CH", in: folder)
        XCTAssertNil(BusinessDirectoryCopy.read(country: "DE", in: folder))
        let stored = try XCTUnwrap(BusinessDirectoryCopy.read(country: "CH", in: folder))
        XCTAssertEqual(stored.savedAt.timeIntervalSinceNow, 0, accuracy: 5)
        var query = BusinessProAPI.DirectoryQuery()
        XCTAssertEqual(stored.copy.matching(query).count, 2)
        query.ukrainianOnly = true
        XCTAssertEqual(stored.copy.matching(query).map(\.userID), ["1"])
        query.search = "салон zürich"
        XCTAssertEqual(stored.copy.matching(query).count, 1)
        query.search = "аптека"
        XCTAssertTrue(stored.copy.matching(query).isEmpty)
    }

    private func page(_ id: Int) throws -> PublicBusinessProfile {
        let json: [String: Any] = [
            "user_id": "\(id)", "display_name": "Салон", "description": "", "category": "beauty", "canton": "ZH", "city": "Zürich", "service_area": [String](),
            "languages": ["uk"], "delivery_modes": [String](), "is_verified": false, "services": [Any](), "review_count": 0
        ]
        return try ChatAPI.decoder.decode(PublicBusinessProfile.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testOnlyTheLastTwentyPagesAreKept() async throws {
        let url = folder.appendingPathComponent("pages.json")
        let copies = BusinessPageCopies(url: { url })
        for id in 0..<22 { await copies.keep(try page(id)) }
        await copies.keep(try page(2))
        let next = BusinessPageCopies(url: { url })
        let old = await next.page("1"), again = await next.page("2"), last = await next.page("21")
        XCTAssertNil(old)
        XCTAssertNotNil(again)
        XCTAssertNotNil(last)
        await next.remove("2")
        let gone = await next.page("2")
        XCTAssertNil(gone)
    }

    // MARK: Moments

    func testMomentsThatAreOverAreLeftOut() throws {
        func moment(_ id: String, ends: String) -> String {
            #"{"id":"\#(id)","key":"\#(id)","title":"t","starts_at":"2026-01-01T00:00:00Z","ends_at":"\#(ends)"}"#
        }
        let json = "[\(moment("old", ends: "2026-02-01T00:00:00Z")),\(moment("new", ends: "2026-06-01T00:00:00Z"))]"
        let moments = try JSONDecoder().decode([SwissMoment].self, from: Data(json.utf8))
        let url = folder.appendingPathComponent("moments.json")
        SwissMomentsService.store(moments, at: url)
        let day = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-01T00:00:00Z"))
        XCTAssertEqual(SwissMomentsService.stored(at: url, now: day).map(\.id), ["new"])
    }

    /// What was scheduled is remembered for good, so next year's date needs an id of its own.
    func testAYearlyMomentRemindsAgainNextYear() throws {
        let ids = try ["2027-03-31T12:00:00Z", "2028-03-31T12:00:00Z"].map { end in
            let json = #"{"id":"1","key":"tax","title":"t","starts_at":"2027-01-01T00:00:00Z","ends_at":"\#(end)"}"#
            return SwissMomentsService.reminderID(for: try JSONDecoder().decode(SwissMoment.self, from: Data(json.utf8)), suffix: "t14")
        }
        XCTAssertEqual(ids, ["moment.tax.2027.t14", "moment.tax.2028.t14"])
    }
}
