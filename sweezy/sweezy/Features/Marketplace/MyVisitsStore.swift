import SwiftUI
import Combine

/// Visits the person has booked with businesses: the last answer of the server, readable without a connection.
/// One store, because the market, the home page and the list show the same visits.
@MainActor
final class MyVisitsStore: ObservableObject {
    static let shared = MyVisitsStore()

    @Published private(set) var bookings: [BusinessBooking] = []
    /// When the server last answered; nothing means that nobody knows whether there are any visits.
    @Published private(set) var savedAt: Date?
    @Published private(set) var isLoading = false
    /// The last question got no answer.
    @Published private(set) var hasFailed = false

    @Published private(set) var account: String?
    private var scope: AnyCancellable?

    init() {
        scope = NotificationCenter.default.publisher(for: .accountScopeDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.follow(KeychainStore.get("user_id"), readsAgain: true) }
        follow(KeychainStore.get("user_id"))
    }

    private func follow(_ id: String?, readsAgain: Bool = false) {
        let id = id.flatMap { $0.isEmpty ? nil : $0 }
        guard id != account || readsAgain else { return }
        account = id
        let saved = id.flatMap { BusinessSavedCopy.read(.visits, for: $0, as: [BusinessBooking].self) }
        bookings = saved?.content ?? []
        savedAt = saved?.savedAt
        hasFailed = false
        isLoading = false
    }

    // MARK: Lists

    var upcoming: [BusinessBooking] { Self.upcoming(bookings) }
    var past: [BusinessBooking] { Self.past(bookings) }

    /// The nearest visit comes first.
    nonisolated static func upcoming(_ bookings: [BusinessBooking], now: Date = Date()) -> [BusinessBooking] {
        bookings.filter { isAhead($0, now: now) }.sorted { $0.startsAt < $1.startsAt }
    }

    nonisolated static func past(_ bookings: [BusinessBooking], now: Date = Date()) -> [BusinessBooking] {
        bookings.filter { !isAhead($0, now: now) }.sorted { $0.startsAt > $1.startsAt }
    }

    private nonisolated static func isAhead(_ booking: BusinessBooking, now: Date) -> Bool {
        ["requested", "confirmed"].contains(booking.status) && booking.endsAt > now
    }

    // MARK: Server

    func load() async {
        follow(KeychainStore.get("user_id"))
        guard let account else { return hasFailed = true }
        guard !isLoading else { return }
        isLoading = true
        // Leaving a page must not end the question: another page may be waiting for the same answer.
        await Task { await ask(for: account) }.value
    }

    private func ask(for account: String) async {
        repeat {
            isOutdated = false
            do {
                let answer = try await BusinessProAPI.myPublicBookings()
                guard account == self.account else { return }
                guard !isOutdated else { continue }
                bookings = answer
                savedAt = Date()
                hasFailed = false
                save()
            } catch {
                guard account == self.account else { return }
                hasFailed = true
            }
        } while isOutdated
        isLoading = false
    }

    /// A visit was booked or changed while the question was on its way: the answer does not know it yet.
    private var isOutdated = false

    /// For the home page: often enough to notice a change, rare enough not to ask at every visit.
    func refreshIfOld() async {
        follow(KeychainStore.get("user_id"))
        let age: TimeInterval = upcoming.isEmpty ? 6 * 3600 : 15 * 60
        if let savedAt, Date().timeIntervalSince(savedAt) < age { return }
        await load()
    }

    func cancel(_ booking: BusinessBooking) async throws {
        put(try await BusinessProAPI.cancelPublicBooking(id: booking.id), for: booking.businessUserID)
    }

    func move(_ booking: BusinessBooking, to start: Date) async throws {
        put(try await BusinessProAPI.rescheduleMyBooking(id: booking.id, startsAt: start), for: booking.businessUserID)
    }

    /// The booking that has just been sent; its names arrive with the next loading.
    func booked() {
        isOutdated = true
        Task { await load() }
    }

    private func put(_ booking: BusinessBooking, for business: String) {
        // Somebody else may have signed in while the server was thinking.
        guard let index = bookings.firstIndex(where: { $0.id == booking.id && $0.businessUserID == business }) else { return }
        bookings[index] = booking.named(like: bookings[index])
        isOutdated = true
        save()
    }

    private func save() {
        guard let account, account == KeychainStore.get("user_id") else { return }
        BusinessSavedCopy.save(bookings, as: .visits, for: account, at: savedAt ?? Date())
    }
}

extension BusinessBooking {
    /// Answers to a change can come without the names of the business and the service.
    func named(like known: BusinessBooking) -> BusinessBooking {
        guard businessName == nil || serviceTitle == nil else { return self }
        return BusinessBooking(
            id: id, businessUserID: businessUserID, clientID: clientID, leadID: leadID, serviceID: serviceID, customerName: customerName,
            startsAt: startsAt, endsAt: endsAt, status: status, location: location, notes: notes, priceCents: priceCents, currency: currency,
            reminderMinutes: reminderMinutes, createdAt: createdAt, updatedAt: updatedAt,
            businessName: businessName ?? known.businessName, serviceTitle: serviceTitle ?? known.serviceTitle
        )
    }
}
