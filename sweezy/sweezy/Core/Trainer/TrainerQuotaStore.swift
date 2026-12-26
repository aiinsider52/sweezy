import Combine
import Foundation

/// How many conversations are left, and whether the server offers them at all.
@MainActor
final class TrainerQuotaStore: ObservableObject {
    enum Availability { case unknown, open, closed }

    static let shared = TrainerQuotaStore(server: TrainerDesk.server())

    @Published private(set) var quota: TrainerQuota?
    @Published private(set) var availability = Availability.unknown

    private let server: TrainerServing
    private var asking: Task<Void, Never>?
    private var scopeChange: AnyCancellable?

    init(server: TrainerServing) {
        self.server = server
        scopeChange = NotificationCenter.default.publisher(for: .accountScopeDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.quota = nil } }
    }

    /// A guest only learns whether conversations are closed.
    func lookAsGuest() async {
        if await server.isClosedForEverybody() { close() } else if availability == .closed { availability = .unknown }
    }

    /// Only for signed-in people.
    func refresh() async {
        if let asking { return await asking.value }
        let task = Task {
            do {
                update(try await server.quota())
            } catch TrainerError.unavailable {
                close()
            } catch {
                // No internet or a sleeping server: nothing is known, so the app promises nothing and hides nothing.
            }
        }
        asking = task
        await task.value
        asking = nil
    }

    func update(_ quota: TrainerQuota) {
        self.quota = quota
        availability = .open
    }

    func close() {
        quota = nil
        availability = .closed
    }
}
