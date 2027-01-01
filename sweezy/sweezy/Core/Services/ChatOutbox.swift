import Combine
import UIKit

/// A photo or voice message on its way out.
struct ChatOutboxItem: Codable, Identifiable, Equatable {
    enum Step: String, Codable {
        case waiting, sending, failed
        /// Taken back by the person. It stays in the queue until it is certain that the server does not have it.
        case cancelled
    }

    /// Also the `client_message_id`: the same id twice never gives two messages.
    let id: String
    let conversationID: String
    var media: ChatMedia
    let createdAt: Date
    var step: Step = .waiting
    var attempts = 0
    var nextTry: Date?
    /// The code of the server, `status_403` for an answer without one, `nil` for the network.
    var failureCode: String?
    /// The server may have seen this file.
    var wasTried = false

    var fileName: String { "\(ChatFolders.safeName(id)).\(media.kind == .photo ? "jpg" : "aac")" }

    /// The bubble, which is there before anything is sent.
    func message(from senderID: String) -> ChatMessage {
        ChatMessage(id: "local-\(id)", conversationID: conversationID, senderID: senderID, clientMessageID: id, body: media.label, createdAt: createdAt,
                    deliveryState: step == .failed ? .failed : .sending, media: media)
    }

    /// Why it was not sent, if there is more to say than "try again".
    var failureText: String? {
        guard step == .failed, let failureCode else { return nil }
        if failureCode.hasPrefix("status_") { return APIErrorText.statusMessage(Int(failureCode.dropFirst(7)) ?? 0) }
        let key = "api.error.code.\(failureCode)"
        let text = key.localized
        return text == key ? nil : text
    }

    /// Another try makes sense only if the answer can be different.
    var canRetry: Bool {
        ![
            "chat_media_closed", "chat_media_type", "chat_media_dimensions", "chat_media_duration", "chat_media_broken", "chat_media_too_large",
            "status_403", "status_404"
        ].contains(failureCode)
    }
}

/// The queue of photos and voice messages. It survives a lost connection, a locked phone and the end of the app.
@MainActor
final class ChatOutbox: ObservableObject {
    struct Server {
        var send: @Sendable (_ item: ChatOutboxItem, _ file: Data, _ progress: @escaping @Sendable (Double) -> Void) async throws -> ChatMessage
        /// True if the message had arrived and is gone now, false if the server does not know it.
        var takeBack: @Sendable (_ item: ChatOutboxItem) async throws -> Bool

        /// The real server, or a stand-in for UI tests.
        static var standard: Server {
            #if DEBUG
            if ChatUITestHost.requested != nil { return ChatSamples.server }
            #endif
            return live
        }

        static let live = Server(
            send: { try await ChatMediaAPI.send($0, file: $1, progress: $2) },
            takeBack: { try await ChatMediaAPI.takeBack(clientMessageID: $0.id, conversationID: $0.conversationID) }
        )
    }

    /// What an error means for the queue.
    enum Verdict: Equatable {
        case again
        case later(TimeInterval)
        case failed(code: String?)
    }

    static let pauses: [TimeInterval] = [2, 8, 30, 60, 60]
    static let triesBeforeFailure = 6
    static let longestWait: TimeInterval = 24 * 60 * 60
    /// The server may still be busy with a file when the connection is already gone, but never longer than 25 seconds.
    static let takeBackPauses: [TimeInterval] = [0, 5, 35]

    @Published private(set) var items: [ChatOutboxItem] = []
    /// From 0 to 1, by the id of the item. Only the bubbles of these items look at it.
    @Published private(set) var progress: [String: Double] = [:]

    /// The item is new or has another step.
    var onChange: ((ChatOutboxItem) -> Void)?
    var onSent: ((_ message: ChatMessage, _ item: ChatOutboxItem, _ file: Data) -> Void)?
    var onNetworkChange: ((_ isOnline: Bool) -> Void)?
    /// A text of this conversation that was written before `date` still has to go out first.
    var waitsForText: ((_ conversationID: String, _ date: Date) -> Bool)?

    private let root: URL
    private let server: Server
    private let now: () -> Date
    private let wakesItself: Bool
    private var userID: String?
    private var isOnline: Bool
    private var uploads: [String: Task<Void, Never>] = [:]
    private var takingBack: Set<String> = []
    private var alarm: Task<Void, Never>?
    private var network: AnyCancellable?

    init(
        root: URL = ChatFolders.root,
        server: Server = .standard,
        online: AnyPublisher<Bool, Never> = GlobalNetworkMonitor.shared.$isOnline.eraseToAnyPublisher(),
        now: @escaping () -> Date = Date.init,
        wakesItself: Bool = true
    ) {
        self.root = root
        self.server = server
        self.now = now
        self.wakesItself = wakesItself
        isOnline = true
        network = online.removeDuplicates().sink { [weak self] value in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isOnline = value
                // The connection is back: nobody wants to wait for the rest of a minute.
                if value { self.forgetPauses() }
                self.work()
                self.onNetworkChange?(value)
            }
        }
    }

    var isWaitingForNetwork: Bool { !isOnline }

    // MARK: Session

    func start(userID: String) {
        guard self.userID != userID else { return work() }
        stop()
        self.userID = userID
        items = ((try? Data(contentsOf: listURL(userID))).flatMap { try? Self.decoder.decode([ChatOutboxItem].self, from: $0) } ?? []).map {
            var item = $0
            if item.step == .sending { item.step = .waiting }
            item.nextTry = nil
            return item
        }
        removeOrphans()
        for item in items where item.step != .cancelled { onChange?(item) }
        work()
    }

    /// Signed out. The files stay and go on when the same person comes back.
    func stop() {
        uploads.values.forEach { $0.cancel() }
        uploads = [:]
        alarm?.cancel()
        for index in items.indices where items[index].step == .sending { items[index].step = .waiting }
        if userID != nil { save() }
        userID = nil
        items = []
        progress = [:]
        takingBack = []
    }

    // MARK: What the screens do

    func add(photo: ChatPhotoPreparer.Prepared, caption: String?, to conversationID: String) {
        let caption = caption?.trimmed
        add(ChatMedia(kind: .photo, caption: caption?.isEmpty == false ? caption : nil, width: photo.width, height: photo.height, tone: photo.tone), file: photo.file, to: conversationID)
    }

    func add(voice: VoiceTake, to conversationID: String) {
        add(ChatMedia(kind: .voice, durationMS: voice.durationMS, waveform: voice.waveform), file: voice.file, to: conversationID)
    }

    private func add(_ media: ChatMedia, file: URL, to conversationID: String) {
        guard let userID else { return }
        // Photos chosen together keep their order even if the clock did not move on.
        let time = max(now(), items.last?.createdAt.addingTimeInterval(0.001) ?? .distantPast)
        var item = ChatOutboxItem(id: UUID().uuidString.lowercased(), conversationID: conversationID, media: media, createdAt: time)
        let target = folder(userID).appendingPathComponent(item.fileName)
        do {
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: file, to: target)
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: target.path)
        } catch {
            item.step = .failed
            item.failureCode = "chat_media_broken"
        }
        items.append(item)
        save()
        onChange?(item)
        work()
    }

    func retry(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id && $0.step == .failed }) else { return }
        items[index].step = .waiting
        items[index].attempts = 0
        items[index].nextTry = nil
        items[index].failureCode = nil
        // Counted again from now: the person wants it sent.
        items[index] = items[index].renewed(at: now())
        save()
        onChange?(items[index])
        work()
    }

    /// Before, during or after sending. If the message had already arrived, it is deleted for both.
    func cancel(_ id: String) {
        guard let index = items.firstIndex(where: { $0.id == id && $0.step != .cancelled }) else { return }
        uploads[id]?.cancel()
        uploads[id] = nil
        progress[id] = nil
        deleteFile(of: items[index])
        if items[index].wasTried {
            items[index].step = .cancelled
            items[index].attempts = 0
            items[index].nextTry = now()
        } else {
            items.remove(at: index)
        }
        save()
        work()
    }

    func item(_ id: String) -> ChatOutboxItem? { items.first { $0.id == id } }

    func isCancelled(_ id: String) -> Bool { items.contains { $0.id == id && $0.step == .cancelled } }

    /// The file of a message that is not sent yet.
    func file(_ id: String) -> URL? {
        guard let userID, let item = item(id) else { return nil }
        return folder(userID).appendingPathComponent(item.fileName)
    }

    /// The server has this message after all: it came with a page of the conversation.
    func arrived(_ message: ChatMessage) {
        guard let item = items.first(where: { $0.id == message.clientMessageID && $0.step != .cancelled }) else { return }
        uploads[item.id]?.cancel()
        finish(item, with: message)
    }

    /// Something for this conversation is still on its way and was added between these two times.
    func holdsBack(_ conversationID: String, after start: Date, before date: Date) -> Bool {
        isOnline && items.contains { $0.conversationID == conversationID && $0.createdAt > start && $0.createdAt < date && ($0.step == .waiting || $0.step == .sending) }
    }

    // MARK: Working

    /// Starts whatever can start now and sets the alarm for the rest.
    func work() {
        guard let userID else { return }
        let time = now()
        for index in items.indices where items[index].step == .waiting && time.timeIntervalSince(items[index].createdAt) > Self.longestWait {
            // Nobody wants yesterday's photo to be sent by surprise.
            items[index].step = .failed
            items[index].failureCode = nil
            save()
            onChange?(items[index])
        }
        if isOnline {
            var seen = Set(items.filter { $0.step == .sending }.map(\.conversationID))
            for item in items.filter({ $0.step == .waiting }).sorted(by: { $0.createdAt < $1.createdAt }) {
                // One at a time in a conversation, so photos arrive in the order they were chosen.
                guard seen.insert(item.conversationID).inserted, item.nextTry ?? .distantPast <= time,
                      waitsForText?(item.conversationID, item.createdAt) != true else { continue }
                upload(item, userID: userID)
            }
            for item in items where item.step == .cancelled && item.nextTry ?? .distantPast <= time && !takingBack.contains(item.id) { takeBack(item) }
        }
        setAlarm()
    }

    private func upload(_ item: ChatOutboxItem, userID: String) {
        guard let index = items.firstIndex(where: { $0.id == item.id && $0.step == .waiting }) else { return }
        guard let file = try? Data(contentsOf: folder(userID).appendingPathComponent(item.fileName)), !file.isEmpty else {
            return fail(item.id, code: "chat_media_broken")
        }
        items[index].step = .sending
        items[index].wasTried = true
        items[index].nextTry = nil
        progress[item.id] = 0
        save()
        onChange?(items[index])
        let started = items[index]

        uploads[item.id] = Task { [weak self, server] in
            // Tap "send", lock the phone: iOS gives the upload about half a minute more.
            let background = UIApplication.shared.beginBackgroundTask(withName: "chat-media")
            defer { if background != .invalid { UIApplication.shared.endBackgroundTask(background) } }
            do {
                let message = try await server.send(started, file) { value in
                    Task { @MainActor in self?.report(value, for: started.id) }
                }
                guard let self, self.userID == userID, let item = self.item(started.id), item.step == .sending else { return }
                self.onSent?(message, item, file)
                self.finish(item, with: nil)
            } catch {
                guard !Task.isCancelled, let self, self.userID == userID, self.item(started.id)?.step == .sending else { return }
                self.uploads[started.id] = nil
                self.handle(error, id: started.id)
            }
        }
    }

    private func report(_ value: Double, for id: String) {
        guard item(id)?.step == .sending else { return }
        // Fifty steps are enough for a ring.
        if value >= 1 || value - (progress[id] ?? 0) >= 0.02 { progress[id] = value }
    }

    private func finish(_ item: ChatOutboxItem, with message: ChatMessage?) {
        uploads[item.id] = nil
        progress[item.id] = nil
        if let message { onSent?(message, item, (try? Data(contentsOf: file(item.id) ?? URL(fileURLWithPath: "/"))) ?? Data()) }
        deleteFile(of: item)
        items.removeAll { $0.id == item.id }
        save()
        work()
    }

    private func handle(_ error: Error, id: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        progress[id] = nil
        switch Self.verdict(error) {
        case .failed(let code):
            return fail(id, code: code)
        case .later(let pause):
            items[index].step = .waiting
            items[index].nextTry = now().addingTimeInterval(pause)
        case .again:
            items[index].attempts += 1
            if items[index].attempts >= Self.triesBeforeFailure { return fail(id, code: nil) }
            items[index].step = .waiting
            items[index].nextTry = now().addingTimeInterval(Self.pauses[min(items[index].attempts - 1, Self.pauses.count - 1)])
        }
        save()
        onChange?(items[index])
        work()
    }

    private func fail(_ id: String, code: String?) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        progress[id] = nil
        items[index].step = .failed
        items[index].failureCode = code
        items[index].nextTry = nil
        save()
        onChange?(items[index])
        work()
    }

    /// Decided by the code, not by the number: "busy" and "daily limit" have the same status.
    static func verdict(_ error: Error) -> Verdict {
        let error = error as NSError
        guard error.domain == "ChatAPI" else {
            // Signed out in the meantime. `stop` follows, and the item waits for the same person.
            return APIClient.isSessionRejection(error) ? .later(60) : .again
        }
        switch error.userInfo["api.code"] as? String {
        case "chat_media_busy": return .again
        case "chat_media_too_fast": return .later(60)
        case let code? where code.hasPrefix("chat_media_"): return .failed(code: code)
        default: break
        }
        switch error.code {
        case 401: return .later(60)
        // 400: the connection broke off in the middle of the file.
        case 0, 400, 408, 425, 500...599: return .again
        case 429: return .later(60)
        default: return .failed(code: "status_\(error.code)")
        }
    }

    // MARK: Taking back

    private func takeBack(_ item: ChatOutboxItem) {
        takingBack.insert(item.id)
        let userID = userID
        Task { [weak self, server] in
            let background = UIApplication.shared.beginBackgroundTask(withName: "chat-media-cancel")
            defer { if background != .invalid { UIApplication.shared.endBackgroundTask(background) } }
            let answer = try? await server.takeBack(item)
            guard let self, self.userID == userID else { return }
            self.takingBack.remove(item.id)
            guard let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
            switch answer {
            case true?:
                self.items.remove(at: index)
            case false?:
                // Not there yet. After the last try it can no longer arrive.
                self.items[index].attempts += 1
                let attempts = self.items[index].attempts
                if attempts >= Self.takeBackPauses.count { self.items.remove(at: index) }
                else { self.items[index].nextTry = self.now().addingTimeInterval(Self.takeBackPauses[attempts]) }
            case nil:
                self.items[index].nextTry = self.now().addingTimeInterval(30)
            }
            self.save()
            self.work()
        }
    }

    // MARK: Time and network

    private func setAlarm() {
        alarm?.cancel()
        guard wakesItself, isOnline, let next = items.filter({ $0.step == .waiting || $0.step == .cancelled }).compactMap(\.nextTry).min() else { return }
        let pause = max(next.timeIntervalSince(now()), 0.2)
        alarm = Task { [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            guard !Task.isCancelled else { return }
            self?.work()
        }
    }

    private func forgetPauses() {
        for index in items.indices where items[index].step == .waiting { items[index].nextTry = nil }
    }

    // MARK: Files

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return decoder
    }()

    private func folder(_ userID: String) -> URL { ChatFolders.outbox(userID: userID, in: root) }
    private func listURL(_ userID: String) -> URL { folder(userID).appendingPathComponent("queue.json") }

    private func save() {
        guard let userID, let data = try? Self.encoder.encode(items) else { return }
        try? data.write(to: listURL(userID), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func deleteFile(of item: ChatOutboxItem) {
        guard let userID else { return }
        try? FileManager.default.removeItem(at: folder(userID).appendingPathComponent(item.fileName))
    }

    private func removeOrphans() {
        guard let userID else { return }
        let known = Set(items.filter { $0.step != .cancelled }.map(\.fileName) + ["queue.json"])
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder(userID).path)) ?? [] where !known.contains(name) {
            try? FileManager.default.removeItem(at: folder(userID).appendingPathComponent(name))
        }
    }
}

private extension ChatOutboxItem {
    func renewed(at date: Date) -> ChatOutboxItem {
        var item = ChatOutboxItem(id: id, conversationID: conversationID, media: media, createdAt: date)
        item.wasTried = wasTried
        return item
    }
}
