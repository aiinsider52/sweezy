import Foundation

/// Conversations, messages and drafts on this phone, for each person who signs in.
actor ChatCache {
    struct Snapshot: Codable, Equatable {
        var conversations: [ChatConversation] = []
        var messages: [String: [ChatMessage]] = [:]
    }

    private enum File: String { case chat = "", drafts = "-drafts" }

    private let root: URL
    /// The newest revision written to each file. Saving happens in tasks, and an older one may come last.
    private var written: [URL: Int] = [:]
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        // With milliseconds: several texts of one second have to keep their order after a new start.
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
        }
        return encoder
    }()
    private let decoder = ChatAPI.decoder

    init(root: URL = ChatFolders.root) { self.root = root }

    private func url(_ file: File, _ userID: String) -> URL {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scope = String(userID.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "_" })
        return root.appendingPathComponent("\(scope)\(file.rawValue).json")
    }

    /// `nil` if there is a file that cannot be read now because the phone is locked. It must not be overwritten.
    func load(userID: String) -> Snapshot? { read(.chat, userID, empty: Snapshot()) }

    func loadDrafts(userID: String) -> [String: String]? { read(.drafts, userID, empty: [:]) }

    /// False if the file could not be written.
    func save(_ snapshot: Snapshot, userID: String, revision: Int) -> Bool { write(snapshot, .chat, userID, revision) }

    @discardableResult
    func save(drafts: [String: String], userID: String, revision: Int) -> Bool { write(drafts, .drafts, userID, revision) }

    /// The server has the chats, so their copy can go. Words that were never sent exist only here.
    func forget(userID: String, keepingUnsent: Bool, revision: Int) {
        let chat = url(.chat, userID), drafts = url(.drafts, userID)
        let name = ChatFolders.safeName(userID)
        remove(root.appendingPathComponent("media", isDirectory: true).appendingPathComponent(name, isDirectory: true))
        remove(root.appendingPathComponent("\(name)-photos.json"))
        if keepingUnsent {
            guard let snapshot = load(userID: userID) else { return }
            let unsent = snapshot.messages.mapValues { $0.filter(\.isUnsent) }.filter { !$0.value.isEmpty }
            if !unsent.isEmpty {
                _ = write(Snapshot(messages: unsent), .chat, userID, revision)
                return
            }
        } else {
            remove(root.appendingPathComponent("outbox", isDirectory: true).appendingPathComponent(name, isDirectory: true))
            remove(drafts)
            written[drafts] = revision
        }
        remove(chat)
        // A save that is still on its way must not bring the file back.
        written[chat] = revision
    }

    private func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    private func read<Value: Decodable>(_ file: File, _ userID: String, empty: Value) -> Value? {
        let url = url(file, userID)
        guard FileManager.default.fileExists(atPath: url.path) else { return empty }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? decoder.decode(Value.self, from: data)) ?? empty
    }

    private func write<Value: Encodable>(_ value: Value, _ file: File, _ userID: String, _ revision: Int) -> Bool {
        let url = url(file, userID)
        guard revision > written[url] ?? 0 else { return true }
        guard let data = try? encoder.encode(value),
              (try? data.write(to: url, options: [.atomic, .completeFileProtection])) != nil else { return false }
        written[url] = revision
        return true
    }
}
