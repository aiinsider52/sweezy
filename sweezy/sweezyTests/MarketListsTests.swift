import XCTest
@testable import sweezy

/// The lists of the market, what is saved from them, and the forms that add to them.
@MainActor
final class MarketListsTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private let suite = "MarketListsTests"

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private struct Row: Codable, Identifiable, Sendable {
        let id: String
        var topic = "a"
    }

    /// Answers with what the test puts in; the slow filter answers late.
    private final class List: MarketListModel<Row> {
        var topic = ""
        var pages: [[Row]] = []
        var isOffline = false
        var requests = 0

        override var kind: String { "test" }
        override var filter: String { topic }
        override func fitsFilter(_ item: Row) -> Bool { topic.isEmpty || item.topic == topic }
        override func searchableText(_ item: Row) -> [String] { [item.id] }
        override func fetch(page: Int, perPage: Int, search: String?) async throws -> Page {
            requests += 1
            let topic = self.topic
            if topic == "slow" { try await Task.sleep(for: .milliseconds(300)) }
            if isOffline { throw URLError(.notConnectedToInternet) }
            let rows = pages[page - 1].filter { topic.isEmpty || topic == "slow" || $0.topic == topic }
            return Page(items: rows, pages: pages.count, total: pages.flatMap(\.self).count)
        }
    }

    private func list(_ pages: [[Row]]) -> List {
        let list = List(cacheFolder: folder)
        list.pages = pages
        return list
    }

    // MARK: Lists

    func testTheLastTappedFilterWins() async {
        let list = list([[Row(id: "1"), Row(id: "2", topic: "b")]])
        list.topic = "slow"
        let first = Task { await list.applyFilters() }
        try? await Task.sleep(for: .milliseconds(50))
        list.topic = "b"
        await list.applyFilters()
        await first.value
        try? await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(list.visibleItems.map(\.id), ["2"])
        XCTAssertFalse(list.isLoading)
    }

    func testGoingBackToTheFirstFilterNeverLeavesAnEmptyList() async {
        let list = list([[Row(id: "1")]])
        await list.refresh()
        list.topic = "slow"
        let slow = Task { await list.applyFilters() }
        try? await Task.sleep(for: .milliseconds(50))
        list.topic = ""
        list.searchText = "x"
        list.searchChanged()
        list.searchText = ""
        list.searchChanged()
        await slow.value
        try? await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(list.visibleItems.map(\.id), ["1"])
        XCTAssertFalse(list.isLoading)
    }

    func testPagesAreAddedOnceAndAFailureKeepsThem() async {
        let list = list([[Row(id: "1"), Row(id: "2")], [Row(id: "2"), Row(id: "3")], [Row(id: "4")]])
        await list.refresh()
        await list.loadMore()
        XCTAssertEqual(list.visibleItems.map(\.id), ["1", "2", "3"], "a listing that slipped to the next page is shown once")
        list.isOffline = true
        await list.loadMore()
        XCTAssertTrue(list.hasFailedToContinue)
        XCTAssertEqual(list.visibleItems.count, 3)
        list.isOffline = false
        await list.loadMore()
        XCTAssertEqual(list.visibleItems.last?.id, "4")
        XCTAssertFalse(list.hasMore)
    }

    func testSearchFindsWhatIsOnALaterPage() async {
        let list = list([[Row(id: "sofa")], [Row(id: "table")], [Row(id: "Kitchen lamp")]])
        list.searchText = "lamp kitchen"
        await list.refresh()
        XCTAssertEqual(list.visibleItems.map(\.id), ["Kitchen lamp"])
        XCTAssertEqual(list.count, 1)
    }

    func testOfflineShowsTheFullCopyThroughTheFilter() async throws {
        let old = Date(timeIntervalSinceNow: -30 * 24 * 3600)
        MarketCache.write([Row(id: "1"), Row(id: "2", topic: "b")], name: "\(APIClient.countryCode)-test", savedAt: old, in: folder)
        MarketCache.write([Row(id: "abroad", topic: "b")], name: "XX-test", in: folder)
        let list = list([])
        list.isOffline = true
        list.topic = "b"
        await list.refresh()
        XCTAssertEqual(list.visibleItems.map(\.id), ["2"])
        XCTAssertTrue(list.isShowingStaleData)
        XCTAssertEqual(try XCTUnwrap(list.savedAt).timeIntervalSince(old), 0, accuracy: 1)

        list.topic = "c"
        await list.refresh()
        XCTAssertTrue(list.isUnavailable, "no answer is not the same as an empty market")
    }

    // MARK: Saved

    private func listing(_ id: String, title: String = "Sofa", updated: String = "2026-12-20T10:00:00Z") throws -> ServiceListing {
        let raw: [String: Any] = [
            "id": id, "title": title, "description": "A sofa for two", "listing_type": "item", "category": "furniture", "canton": "ZH",
            "contact_type": "telegram", "author_name": "Olena", "status": "approved", "image_urls": ["/media/1.jpg"], "updated_at": updated
        ]
        return try JSONDecoder().decode(ServiceListing.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    private func event(_ id: String) throws -> EventListing {
        let raw: [String: Any] = [
            "id": id, "title": "Club", "description": "German over coffee", "category": "language", "canton": "ZH", "city": "Winterthur",
            "starts_at": "2027-01-24T17:00:00Z", "is_free": true, "organizer_name": "Olena", "status": "approved",
            "image_url": "https://example.com/1.jpg", "website_url": "https://example.com"
        ]
        return try JSONDecoder().decode(EventListing.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    private actor Server {
        var isOffline = true
        var heard: [String: Bool] = [:]
        func watch(_ id: String, _ isOn: Bool) throws {
            if isOffline { throw URLError(.notConnectedToInternet) }
            heard[id] = isOn
        }
        func comeBack() { isOffline = false }
    }

    private func saved(_ server: Server) -> SavedItemsService {
        let file = folder.appendingPathComponent("saved.json")
        return SavedItemsService(defaults: defaults, file: { file }, isSignedIn: { true }, watch: { try await server.watch($0, $1) })
    }

    func testSavedThingsAreWholeAfterARestart() throws {
        let service = saved(Server())
        service.toggleListing(try listing("1"))
        service.toggleListing(try listing("2"))
        service.toggleEvent(try event("e"))
        service.update([try listing("1", title: "Cheaper sofa", updated: "2026-12-30T10:00:00Z"), try listing("not saved")])

        let restarted = saved(Server())
        XCTAssertEqual(restarted.listings.map(\.id), ["2", "1"], "the latest one first")
        XCTAssertEqual(restarted.listings.last?.title, "Cheaper sofa")
        XCTAssertEqual(restarted.listings.first?.imageURLs, ["/media/1.jpg"])
        let copy = try XCTUnwrap(restarted.events.first), original = try event("e")
        XCTAssertEqual(copy.startsAt, original.startsAt)
        XCTAssertEqual(copy.imageURL, original.imageURL)
        XCTAssertEqual(copy.contactValue, original.contactValue)
    }

    func testAnOlderCopyDoesNotReplaceWhatIsSaved() throws {
        let service = saved(Server())
        service.toggleListing(try listing("1", title: "Cheaper sofa", updated: "2026-12-30T10:00:00Z"))
        service.update([try listing("1", title: "Sofa", updated: "2026-12-20T10:00:00Z")])
        XCTAssertEqual(service.listings.first?.title, "Cheaper sofa")
    }

    func testAHeartWithoutAConnectionReachesTheServerLater() async throws {
        let server = Server()
        let service = saved(server)
        service.toggleListing(try listing("1"))
        service.toggleListing(try listing("2"))
        service.toggleListing(try listing("2"))
        await service.sendWatches()
        await server.comeBack()

        let restarted = saved(server)
        // The first sending may still be on its way: only one runs at a time.
        for _ in 0..<40 {
            await restarted.sendWatches()
            if await server.heard.count == 2 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let heard = await server.heard
        XCTAssertEqual(heard, ["1": true, "2": false])
    }

    // MARK: Contacts

    func testContactsOpenHoweverTheyAreWritten() {
        func tidy(_ text: String, _ type: ContactType, _ country: String = "CH") -> String? { ContactLink.tidy(text, type: type, country: country) }
        for text in ["@olena_ch", "olena_ch", "https://t.me/olena_ch", "t.me/olena_ch/", "telegram.me/@olena_ch", "tg://resolve?domain=olena_ch"] {
            XCTAssertEqual(tidy(text, .telegram), "@olena_ch", text)
        }
        XCTAssertEqual(tidy("https://t.me/+AbCdEf123", .telegram), "https://t.me/+AbCdEf123")
        for text in ["079 123 45 67", "+41 79 123 45 67", "0041791234567", "+41 (0)79 123 45 67", "41791234567", "https://wa.me/41791234567"] {
            XCTAssertEqual(ContactLink.addresses(for: text, type: .whatsapp, country: "CH").map(\.absoluteString), ["https://wa.me/41791234567"], text)
        }
        XCTAssertEqual(ContactLink.addresses(for: "0664 1234567", type: .phone, country: "AT").first?.absoluteString, "tel:+436641234567")
        XCTAssertEqual(tidy("mailto:olena@example.com", .email), "olena@example.com")
        XCTAssertEqual(tidy("example.com/market", .website), "https://example.com/market")
        for (text, type) in [("Olena K", ContactType.telegram), ("12", .phone), ("79 123 45 6", .phone), ("call me", .whatsapp), ("olena@example", .email), ("javascript:alert(1)", .website)] {
            XCTAssertNil(tidy(text, type), text)
        }
    }

    // MARK: Drafts

    func testADraftComesBackWithItsPhotos() throws {
        let file = folder.appendingPathComponent("draft-item.json")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        let photo = ListingPhoto(picked: .init(image: image, data: try XCTUnwrap(image.jpegData(compressionQuality: 1))))
        var form = ListingForm()
        form.title = "Sofa"
        form.photos = [.init(id: photo.id, path: nil)]
        PostingDraftStore<ListingForm>(file: file).save(form, photos: [photo])

        let store = PostingDraftStore<ListingForm>(file: file)
        XCTAssertEqual(store.read()?.form, form)
        XCTAssertEqual(store.photo(id: photo.id, path: nil)?.picked?.data, photo.picked?.data)

        store.close()
        store.save(form, photos: [photo])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "nothing is left of a form that was sent")
    }

    func testAnEventDraftKeepsItsTimes() throws {
        let store = PostingDraftStore<EventDraft>(file: folder.appendingPathComponent("draft-event.json"))
        store.save(EventDraft())
        XCTAssertNil(store.read(), "an empty form is no draft")
        var draft = EventDraft()
        draft.title = "Club"
        draft.timing.setMultiDay(true)
        store.save(draft)
        let restored = try XCTUnwrap(store.read()?.form)
        XCTAssertEqual(restored.title, "Club")
        XCTAssertEqual(restored.timing.start, draft.timing.start)
        XCTAssertEqual(restored.timing.end, draft.timing.end)
        XCTAssertTrue(restored.timing.isMultiDay)
    }

    func testASecondTryHasTheSameKeyEvenAfterARestart() {
        let file = folder.appendingPathComponent("draft-service.json")
        var form = ListingForm()
        form.title = "Sofa"
        let key = PostingDraftStore<ListingForm>(file: file).requestKey(for: ["title": "Sofa"], form: form)
        let restarted = PostingDraftStore<ListingForm>(file: file)
        _ = restarted.read()
        XCTAssertEqual(restarted.requestKey(for: ["title": "Sofa"], form: form), key)
        XCTAssertNotEqual(restarted.requestKey(for: ["title": "Table"], form: form), key, "another listing is not a second try")
    }

    // MARK: Requests

    func testAPostIsNotRepeatedWhenItMayHaveArrived() {
        XCTAssertFalse(APIClient.shouldRetry(error: URLError(.timedOut), method: "POST"))
        XCTAssertFalse(APIClient.shouldRetry(error: URLError(.networkConnectionLost), method: "PATCH"))
        XCTAssertTrue(APIClient.shouldRetry(error: URLError(.cannotConnectToHost), method: "POST"))
        XCTAssertTrue(APIClient.shouldRetry(error: URLError(.timedOut), method: nil))
    }
}
