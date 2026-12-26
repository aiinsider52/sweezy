import Foundation

/// Which received photos may be shown without asking. Kept on this phone only, one file for each person who signs in.
struct ChatPhotoCovers: Codable, Equatable {
    /// Photos that were uncovered by hand.
    private(set) var shown: [String] = []
    /// "Always show photos from this person."
    private(set) var trusted: Set<String> = []
    /// Conversations in which this person has written something.
    private(set) var answered: Set<String> = []

    /// Between people who only know each other from the app, every photo waits for a tap. About a listing or a job
    /// it is enough to have written once.
    func covers(_ message: ChatMessage, in conversation: ChatConversation?, me: String) -> Bool {
        guard message.has(.photo), message.senderID != me else { return false }
        if trusted.contains(message.conversationID) || shown.contains(message.id) { return false }
        let isMarket = conversation.map { !["friend", "network"].contains($0.listingType) } ?? false
        return !(isMarket && answered.contains(message.conversationID))
    }

    mutating func show(_ messageID: String) {
        guard !shown.contains(messageID) else { return }
        shown.append(messageID)
        if shown.count > 1000 { shown.removeFirst(shown.count - 1000) }
    }

    mutating func trust(_ conversationID: String) { trusted.insert(conversationID) }

    mutating func noteAnswers(in messages: [ChatMessage], me: String) {
        for message in messages where message.senderID == me && !message.isNotice && message.deliveryState != .failed && message.deliveryState != .sending {
            answered.insert(message.conversationID)
        }
    }

    // MARK: File

    static func load(userID: String, from root: URL = ChatFolders.root) -> ChatPhotoCovers {
        guard let data = try? Data(contentsOf: url(userID, root)) else { return ChatPhotoCovers() }
        return (try? JSONDecoder().decode(ChatPhotoCovers.self, from: data)) ?? ChatPhotoCovers()
    }

    func save(userID: String, to root: URL = ChatFolders.root) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: Self.url(userID, root), options: [.atomic, .completeFileProtection])
    }

    private static func url(_ userID: String, _ root: URL) -> URL {
        root.appendingPathComponent("\(ChatFolders.safeName(userID))-photos.json")
    }
}
