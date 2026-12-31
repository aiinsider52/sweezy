import Combine
import Foundation

/// What a person keeps for later. Listings and events are kept whole, so that they open without a connection.
@MainActor
final class SavedItemsService: ObservableObject {
    @Published private(set) var eventIDs: Set<String> = []
    @Published private(set) var placeIDs: Set<UUID> = []
    @Published private(set) var listingIDs: Set<String> = []
    /// The latest saved one first. Something saved in 2.5 is missing here until `fillIn` has loaded it.
    @Published private(set) var listings: [ServiceListing] = []
    @Published private(set) var events: [EventListing] = []

    private struct Copies: Codable {
        var listings: [ServiceListing]
        var events: [EventListing]
    }

    /// Saved on the server as well, so that a lower price can be written about.
    typealias Watch = @Sendable (_ listing: String, _ isOn: Bool) async throws -> Void

    private let defaults: UserDefaults
    private let file: () -> URL
    private let watch: Watch
    private let isSignedIn: () -> Bool
    /// Hearts the server has not heard of yet: the listing, and whether it is on.
    private var unsentWatches: [String: Bool] = [:]
    private var isSending = false
    private var cancellables = Set<AnyCancellable>()

    init(
        defaults: UserDefaults = .standard,
        file: @escaping () -> URL = { AccountScopedStorage.fileURL(named: "saved-market.json") },
        isSignedIn: @escaping () -> Bool = { NotificationsAPI.isSignedIn },
        watch: @escaping Watch = { try await NotificationsAPI.watchListing($0, watching: $1) }
    ) {
        self.defaults = defaults
        self.file = file
        self.isSignedIn = isSignedIn
        self.watch = watch
        reload()
        NotificationCenter.default.publisher(for: .accountScopeDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reload()
                self?.sendWatchesSoon()
            }
            .store(in: &cancellables)
        // Starts with the current state, so this also covers every start of the app.
        GlobalNetworkMonitor.shared.$isOnline
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in self?.sendWatchesSoon() }
            .store(in: &cancellables)
    }

    // MARK: Saving

    func toggleEvent(_ event: EventListing) {
        let isSaved = Self.toggle(event.id, in: &eventIDs)
        defaults.set(Array(eventIDs), forKey: key("events"))
        events.removeAll { $0.id == event.id }
        if isSaved { events.insert(event, at: 0) }
        writeCopies()
    }

    func toggleListing(_ listing: ServiceListing) {
        let isSaved = Self.toggle(listing.id, in: &listingIDs)
        defaults.set(Array(listingIDs), forKey: key("listings"))
        listings.removeAll { $0.id == listing.id }
        if isSaved { listings.insert(listing, at: 0) }
        writeCopies()
        guard isSignedIn() else { return }
        unsentWatches[listing.id] = isSaved
        writeWatches()
        sendWatchesSoon()
    }

    func togglePlace(_ id: UUID) {
        if placeIDs.contains(id) { placeIDs.remove(id) } else { placeIDs.insert(id) }
        defaults.set(placeIDs.map(\.uuidString), forKey: key("places"))
    }

    func isEventSaved(_ id: String) -> Bool { eventIDs.contains(id) }
    func isPlaceSaved(_ id: UUID) -> Bool { placeIDs.contains(id) }
    func isListingSaved(_ id: String) -> Bool { listingIDs.contains(id) }

    // MARK: Copies

    /// A newer version that was loaded for another page anyway.
    func update(_ newer: [ServiceListing]) {
        let merged = Self.merged(listings, with: newer.filter { listingIDs.contains($0.id) }, changedAt: \.updatedAt)
        guard merged.count != listings.count || zip(merged, listings).contains(where: { $0.updatedAt != $1.updatedAt || $0.priceDisplay != $1.priceDisplay }) else { return }
        listings = merged
        writeCopies()
    }

    func update(_ newer: [EventListing]) {
        let merged = Self.merged(events, with: newer.filter { eventIDs.contains($0.id) }, changedAt: \.updatedAt)
        guard merged.count != events.count || zip(merged, events).contains(where: { $0.updatedAt != $1.updatedAt || $0.startsAt != $1.startsAt }) else { return }
        events = merged
        writeCopies()
    }

    /// Hearts from before 2.6 were only ids. What has been taken down since then loses its heart.
    func fillIn() async {
        for id in listingIDs.subtracting(listings.map(\.id)) {
            do { update([try await APIClient.fetchListingDetail(id: id)]) } catch where Self.isGone(error) { forgetListing(id) } catch {}
        }
        for id in eventIDs.subtracting(events.map(\.id)) {
            do { update([try await APIClient.fetchEventDetail(id: id)]) } catch where Self.isGone(error) { forgetEvent(id) } catch {}
        }
    }

    private func forgetListing(_ id: String) {
        listingIDs.remove(id)
        defaults.set(Array(listingIDs), forKey: key("listings"))
    }

    private func forgetEvent(_ id: String) {
        eventIDs.remove(id)
        defaults.set(Array(eventIDs), forKey: key("events"))
    }

    /// The server answered that there is no such thing, which is not the same as no answer.
    nonisolated static func isGone(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == "API" && [404, 410].contains(error.code)
    }

    /// Without a connection the lists show older copies, and those must not replace what is known here.
    private static func merged<Item: Identifiable>(_ old: [Item], with newer: [Item], changedAt: KeyPath<Item, Date?>) -> [Item] {
        let byID = Dictionary(newer.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        let known = Set(old.map(\.id))
        return old.map { item in
            guard let new = byID[item.id] else { return item }
            return (new[keyPath: changedAt] ?? .distantPast) < (item[keyPath: changedAt] ?? .distantPast) ? item : new
        } + newer.filter { !known.contains($0.id) }
    }

    private func writeCopies() {
        guard let data = try? MarketCache.encoder.encode(Copies(listings: listings, events: events)) else { return }
        let file = self.file()
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: Watching prices

    private func sendWatchesSoon() {
        Task { await sendWatches() }
    }

    /// Tells the server about every heart it has missed. What does not arrive is tried again with the next connection or start.
    func sendWatches() async {
        guard !isSending, isSignedIn(), !unsentWatches.isEmpty else { return }
        isSending = true
        defer { isSending = false }
        let account = key("watches.unsent")
        while let (listing, isOn) = unsentWatches.first {
            do {
                try await watch(listing, isOn)
            } catch where !Self.isRefusal(error) {
                return
            } catch {}
            // Somebody else may have signed in, or the heart was tapped again in the meantime.
            guard account == key("watches.unsent") else { return sendWatchesSoon() }
            if unsentWatches[listing] == isOn {
                unsentWatches[listing] = nil
                writeWatches()
            }
        }
    }

    /// The listing is gone, or the request makes no sense: asking again changes nothing. A session that ended may come back.
    private static func isRefusal(_ error: Error) -> Bool {
        [400, 403, 404, 409, 410, 422].contains((error as NSError).code) && (error as NSError).domain == "NotificationsAPI"
    }

    private func writeWatches() { defaults.set(unsentWatches, forKey: key("watches.unsent")) }

    // MARK: Reading

    /// Whether the item is saved now.
    @discardableResult
    private static func toggle(_ id: String, in set: inout Set<String>) -> Bool {
        if set.remove(id) != nil { return false }
        set.insert(id)
        return true
    }

    private func key(_ suffix: String) -> String { AccountScopedStorage.namespaced("saved.\(suffix).v1") }

    private func reload() {
        eventIDs = Set(defaults.stringArray(forKey: key("events")) ?? [])
        listingIDs = Set(defaults.stringArray(forKey: key("listings")) ?? [])
        placeIDs = Set((defaults.stringArray(forKey: key("places")) ?? []).compactMap(UUID.init(uuidString:)))
        let copies = (try? Data(contentsOf: file())).flatMap { try? JSONDecoder().decode(Copies.self, from: $0) }
        listings = copies?.listings.filter { listingIDs.contains($0.id) } ?? []
        events = copies?.events.filter { eventIDs.contains($0.id) } ?? []
        // Up to 2.5 a heart without a connection never reached the server, so all of them are sent once.
        unsentWatches = defaults.dictionary(forKey: key("watches.unsent")) as? [String: Bool]
            ?? (isSignedIn() ? Dictionary(uniqueKeysWithValues: listingIDs.map { ($0, true) }) : [:])
    }
}
