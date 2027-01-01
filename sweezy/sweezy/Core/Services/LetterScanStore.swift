import Foundation

/// A letter that was read on the phone and is not explained yet. It never leaves the phone by itself.
struct PendingLetterScan: Codable, Equatable, Identifiable {
    var id = UUID()
    let text: String
    let payment: PaymentSlip?
    let pageCount: Int
    var readAt = Date()
}

/// Keeps the last unexplained letter through a "no" to sending, an error, no internet and a restart, so nobody has to scan twice.
@MainActor
final class LetterScanStore: ObservableObject {
    static let shared = LetterScanStore()

    @Published private(set) var scan: PendingLetterScan?

    private let url: () -> URL
    /// Fixed until the account changes, so that a late write cannot land with the next person.
    private var home: URL
    private var scopeObserver: NSObjectProtocol?

    init(url: @escaping () -> URL = { AccountScopedStorage.fileURL(named: "letter-scan.json") }) {
        self.url = url
        home = url()
        reload()
        scopeObserver = NotificationCenter.default.addObserver(forName: .accountScopeDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    private func reload() {
        home = url()
        scan = (try? Data(contentsOf: home)).flatMap { try? JSONDecoder().decode(PendingLetterScan.self, from: $0) }
    }

    func keep(_ scan: PendingLetterScan) {
        self.scan = scan
        guard let data = try? JSONEncoder().encode(scan) else { return }
        try? FileManager.default.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: home, options: [.atomic, .completeFileProtection])
    }

    /// Explained or thrown away. A letter scanned in the meantime stays.
    func remove(_ id: UUID) {
        guard scan?.id == id else { return }
        scan = nil
        try? FileManager.default.removeItem(at: home)
    }
}
