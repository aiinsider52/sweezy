import Combine
import UIKit

@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var conversations: [ChatConversation] = []
    @Published private(set) var messages: [String: [ChatMessage]] = [:]
    @Published private(set) var unreadCount = 0
    @Published private(set) var isConnected = false
    @Published private(set) var isLoading = false
    /// The server has answered at least once, so an empty list really is empty.
    @Published private(set) var hasLoaded = false
    /// Words that were typed but not sent. They stay on this phone and go with the session.
    @Published private(set) var drafts: [String: String] = [:]
    @Published private(set) var loadingOlderConversationIDs: Set<String> = []
    @Published private(set) var olderMessageConversationIDs: Set<String> = []
    @Published private(set) var hasMoreActiveConversations = false
    @Published private(set) var hasMoreArchivedConversations = false
    @Published private(set) var isLoadingMoreConversations = false
    @Published private(set) var conversationLoadError: String?
    @Published var typingConversationIDs: Set<String> = []
    @Published var errorMessage: String?
    /// Currently visible conversation — suppresses in-app banners for that thread.
    @Published private(set) var activeConversationID: String?

    private let cache = ChatCache()
    private let socket = ChatSocketService()
    private var activeUserID: String?
    private var started = false
    private var nextMessageCursor: [String: String] = [:]
    private var nextConversationCursor: [Bool: String] = [:]
    private var typingExpiryTasks: [String: Task<Void, Never>] = [:]
    private var fallbackPollingTask: Task<Void, Never>?
    /// The last message reported as read, so an open conversation does not repeat it every few seconds.
    private var reportedRead: [String: String] = [:]
    private var openedToTheStart: Set<String> = []

    /// Photos and voice messages on their way out.
    let outbox: ChatOutbox
    /// Which received photos may be shown without a tap.
    @Published private(set) var covers = ChatPhotoCovers()
    /// Texts that wait for the photos sent before them, by conversation.
    private var heldTexts: [String: (id: String, task: Task<Void, Never>)] = [:]
    /// Listened to on this phone; the server may not know yet.
    private var playedHere: [String: Date] = [:]
    #if DEBUG
    /// Conversations for tests and pictures. Nothing leaves the phone.
    private(set) var isSample = false
    private var sampleOlder: [String: [ChatMessage]] = [:]

    func loadSample(_ conversations: [ChatConversation], messages: [String: [ChatMessage]], userID: String) {
        isSample = true
        activeUserID = userID
        started = true
        isConnected = true
        hasLoaded = true
        self.conversations = conversations
        // In pages of 50, as from the server.
        self.messages = messages.mapValues { Array($0.suffix(50)) }
        sampleOlder = messages.filter { $0.value.count > 50 }.mapValues { Array($0.dropLast(50)) }
        olderMessageConversationIDs = Set(sampleOlder.keys)
        unreadCount = conversations.reduce(0) { $0 + $1.unreadCount }
        // Nothing of an earlier run is left, neither files nor uncovered photos.
        try? FileManager.default.removeItem(at: ChatFolders.outbox(userID: userID))
        covers = ChatPhotoCovers()
        for list in messages.values { covers.noteAnswers(in: list, me: userID) }
        outbox.start(userID: userID)
    }

    /// Signed in as somebody, with the real ways of sending and without a socket.
    func signInForTest(_ userID: String, conversations: [ChatConversation] = [], messages: [String: [ChatMessage]] = [:]) {
        activeUserID = userID
        self.conversations = conversations
        self.messages = messages
        outbox.start(userID: userID)
    }

    func receiveForTest(_ event: ChatSocketEvent) { handle(event) }

    private func loadOlderSample(_ conversationID: String) async {
        guard let rest = sampleOlder[conversationID], loadingOlderConversationIDs.insert(conversationID).inserted else { return }
        try? await Task.sleep(for: .seconds(6))
        messages[conversationID] = mergedMessages(Array(rest.suffix(50)) + messages[conversationID, default: []])
        sampleOlder[conversationID] = rest.count > 50 ? Array(rest.dropLast(50)) : nil
        if sampleOlder[conversationID] == nil { olderMessageConversationIDs.remove(conversationID) }
        loadingOlderConversationIDs.remove(conversationID)
    }

    func receiveSample(_ message: ChatMessage) {
        replaceMessage(message, matchingClientID: message.clientMessageID)
        updateConversationPreview(with: message)
    }

    func typeSample(_ isTyping: Bool, in conversationID: String) {
        if isTyping { typingConversationIDs.insert(conversationID) } else { typingConversationIDs.remove(conversationID) }
    }
    #else
    private let isSample = false
    #endif

    /// Whose messages stand on the right.
    var userID: String { activeUserID ?? KeychainStore.get("user_id") ?? "" }

    typealias PostText = (_ conversationID: String, _ clientMessageID: String, _ body: String) async throws -> ChatMessage
    private let postText: PostText

    init(outbox: ChatOutbox? = nil, postText: @escaping PostText = { try await ChatAPI.send(conversationID: $0, clientMessageID: $1, body: $2) }) {
        self.outbox = outbox ?? ChatOutbox()
        self.postText = postText
        self.outbox.onChange = { [weak self] item in self?.show(item) }
        self.outbox.onSent = { [weak self] message, item, file in self?.sent(message, item, file) }
        VoicePlayer.shared.onPlay = { [weak self] message in Task { await self?.markPlayed(message) } }
        VoicePlayer.shared.next = { [weak self] track in self?.nextVoice(after: track) }
        VoicePlayer.shared.source = { [weak self] message in try await self?.voice(of: message) ?? Data() }
        socket.onConnectionChange = { [weak self] connected in self?.isConnected = connected }
        socket.onEvent = { [weak self] event in self?.handle(event) }
    }

    func start() async {
        if isSample { return }
        guard let userID = KeychainStore.get("user_id"), !userID.isEmpty else {
            stop()
            return
        }
        if activeUserID != userID {
            activeUserID = userID
            let snapshot = await cache.load(userID: userID)
            conversations = snapshot.conversations
            messages = snapshot.messages.mapValues(Self.afterRestart)
            unreadCount = conversations.reduce(0) { $0 + $1.unreadCount }
            covers = .load(userID: userID)
            await ChatMediaFiles.shared.open(userID: userID)
            outbox.start(userID: userID)
        }
        if !started {
            started = true
            socket.connect()
        }
        await refresh()
    }

    func stop() {
        if isSample { return }
        started = false
        activeUserID = nil
        hasLoaded = false
        drafts = [:]
        reportedRead = [:]
        openedToTheStart = []
        socket.disconnect()
        outbox.stop()
        covers = ChatPhotoCovers()
        playedHere = [:]
        heldTexts.values.forEach { $0.task.cancel() }
        heldTexts = [:]
        VoicePlayer.shared.stop()
        VoiceRecorder.shared.forgetEverything()
        Task { await ChatMediaFiles.shared.open(userID: nil) }
        conversations = []
        messages = [:]
        nextMessageCursor = [:]
        nextConversationCursor = [:]
        olderMessageConversationIDs = []
        loadingOlderConversationIDs = []
        hasMoreActiveConversations = false
        hasMoreArchivedConversations = false
        isLoadingMoreConversations = false
        conversationLoadError = nil
        unreadCount = 0
        typingConversationIDs = []
        typingExpiryTasks.values.forEach { $0.cancel() }
        typingExpiryTasks = [:]
        fallbackPollingTask?.cancel()
        fallbackPollingTask = nil
    }

    func reconnect() {
        guard started else { return }
        socket.reconnect()
    }

    func refresh() async {
        guard let userID = activeUserID, !isSample else { return }
        isLoading = conversations.isEmpty
        defer { isLoading = false }
        var failed = false
        async let activePage = try? ChatAPI.conversations()
        async let archivedPage = try? ChatAPI.conversations(archived: true)
        let (active, archived) = await (activePage, archivedPage)
        // Somebody else may have signed in while the server was answering.
        guard activeUserID == userID else { return }
        if let active {
            setNextConversationCursor(active.nextCursor, archived: false)
            replaceConversations(with: active.items, archived: false)
        } else {
            failed = true
        }
        if let archived {
            setNextConversationCursor(archived.nextCursor, archived: true)
            replaceConversations(with: archived.items, archived: true)
        } else {
            failed = true
        }
        hasLoaded = hasLoaded || active != nil
        conversations.sort { ($0.lastMessageAt ?? $0.createdAt) > ($1.lastMessageAt ?? $1.createdAt) }
        unreadCount = conversations.reduce(0) { $0 + $1.unreadCount }
        conversationLoadError = failed ? "chat.error.partial_load".localized : nil
        persist()
    }

    func loadMoreConversations(archived: Bool) async {
        guard let cursor = nextConversationCursor[archived], !isLoadingMoreConversations else { return }
        isLoadingMoreConversations = true
        defer { isLoadingMoreConversations = false }
        do {
            let page = try await ChatAPI.conversations(archived: archived, cursor: cursor)
            for conversation in page.items { upsert(conversation) }
            conversations.sort { ($0.lastMessageAt ?? $0.createdAt) > ($1.lastMessageAt ?? $1.createdAt) }
            setNextConversationCursor(page.nextCursor, archived: archived)
            errorMessage = nil
            persist()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openConversation(for listingID: String) async throws -> ChatConversation {
        if let existing = conversations.first(where: { $0.listingID == listingID && !$0.archived }) {
            return existing
        }
        let conversation = try await ChatAPI.createConversation(listingID: listingID)
        upsert(conversation)
        persist()
        return conversation
    }

    func openJobConversation(for jobID: String) async throws -> ChatConversation {
        if let existing = conversations.first(where: { $0.jobID == jobID && !$0.archived }) {
            return existing
        }
        let conversation = try await ChatAPI.createJobConversation(jobID: jobID)
        upsert(conversation)
        persist()
        return conversation
    }

    /// A conversation that was opened from somewhere else (a business page, a profile) joins the list at once.
    func keep(_ conversation: ChatConversation) {
        guard !conversations.contains(where: { $0.id == conversation.id }) else { return }
        upsert(conversation)
        persist()
    }

    func conversation(id: String) async -> ChatConversation? {
        if let cached = conversations.first(where: { $0.id == id }) { return cached }
        do {
            let remote = try await ChatAPI.conversation(id: id)
            upsert(remote)
            persist()
            return remote
        } catch {
            await refresh()
            return conversations.first(where: { $0.id == id })
        }
    }

    func setActiveConversation(_ id: String?) {
        activeConversationID = id
        fallbackPollingTask?.cancel()
        fallbackPollingTask = nil
        guard let id else { return }
        fallbackPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.isConnected == true ? 8 : 2))
                guard !Task.isCancelled else { return }
                await self?.loadMessages(conversationID: id, force: true)
            }
        }
    }

    /// False when the server no longer has this conversation.
    @discardableResult
    func loadMessages(conversationID: String, force: Bool = false) async -> Bool {
        if isSample { return true }
        if !force, messages[conversationID]?.isEmpty == false { return true }
        do {
            let page = tidied(try await ChatAPI.messages(conversationID: conversationID))
            let pending = messages[conversationID, default: []].filter {
                $0.deliveryState == .sending || $0.deliveryState == .failed
            }
            // The older pages that were already opened stay.
            let oldest = page.items.map(\.createdAt).min()
            let opened = messages[conversationID, default: []].filter { message in
                page.nextCursor != nil && oldest.map { message.createdAt < $0 } ?? false
            }
            let merged = mergedMessages(opened + page.items + pending)
            if messages[conversationID] != merged { messages[conversationID] = merged }
            noteAnswers(in: page.items)
            if opened.isEmpty || (nextMessageCursor[conversationID] == nil && !openedToTheStart.contains(conversationID)) {
                setNextMessageCursor(page.nextCursor, conversationID: conversationID)
            }
            errorMessage = nil
            persist()
            await markLatestRead(conversationID: conversationID)
        } catch {
            if ChatAPI.isNotFound(error) {
                removeStaleConversation(conversationID)
                return false
            } else {
                errorMessage = error.localizedDescription
            }
        }
        return true
    }

    func loadOlderMessages(conversationID: String) async {
        #if DEBUG
        if isSample { return await loadOlderSample(conversationID) }
        #endif
        guard let cursor = nextMessageCursor[conversationID],
              !loadingOlderConversationIDs.contains(conversationID) else { return }
        loadingOlderConversationIDs.insert(conversationID)
        defer { loadingOlderConversationIDs.remove(conversationID) }
        do {
            let page = tidied(try await ChatAPI.messages(conversationID: conversationID, before: cursor))
            noteAnswers(in: page.items)
            messages[conversationID] = mergedMessages(page.items + messages[conversationID, default: []])
            if page.nextCursor == nil { openedToTheStart.insert(conversationID) }
            setNextMessageCursor(page.nextCursor, conversationID: conversationID)
            errorMessage = nil
            persist()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func send(_ body: String, in conversationID: String, clientMessageID: String = UUID().uuidString) async {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let userID = activeUserID else { return }
        let localID = "local-\(clientMessageID)"
        let optimistic = ChatMessage(
            id: localID,
            conversationID: conversationID,
            senderID: userID,
            clientMessageID: clientMessageID,
            body: trimmed,
            createdAt: Date(),
            deliveryState: .sending
        )
        replaceMessage(optimistic, matchingClientID: clientMessageID)
        #if DEBUG
        if isSample {
            var sent = optimistic
            sent.deliveryState = .delivered
            replaceMessage(sent, matchingClientID: clientMessageID)
            updateConversationPreview(with: sent)
            return
        }
        #endif
        // A text does not overtake the photos that were sent before it, nor another text that waits for them.
        let earlier = heldTexts[conversationID]
        guard earlier != nil || outbox.holdsBack(conversationID, before: optimistic.createdAt) else { return await deliver(optimistic) }
        let task = Task { [weak self] in
            await earlier?.task.value
            await self?.waitForMedia(before: optimistic)
            await self?.deliver(optimistic)
        }
        heldTexts[conversationID] = (clientMessageID, task)
        await task.value
        if heldTexts[conversationID]?.id == clientMessageID { heldTexts[conversationID] = nil }
    }

    /// Until the photos are there, one of them failed, the connection is gone, or a minute is over.
    private func waitForMedia(before text: ChatMessage) async {
        let start = Date()
        while !Task.isCancelled, activeUserID == text.senderID, outbox.holdsBack(text.conversationID, before: text.createdAt), Date().timeIntervalSince(start) < 60 {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func deliver(_ optimistic: ChatMessage) async {
        guard activeUserID == optimistic.senderID else { return }
        do {
            let sent = try await postText(optimistic.conversationID, optimistic.clientMessageID, optimistic.body)
            replaceMessage(sent, matchingClientID: optimistic.clientMessageID)
            updateConversationPreview(with: sent)
            noteAnswers(in: [sent])
            errorMessage = nil
        } catch {
            var failed = optimistic
            failed.deliveryState = .failed
            // The message itself says that it was not sent and offers to try again.
            replaceMessage(failed, matchingClientID: optimistic.clientMessageID)
        }
        persist()
    }

    func retry(_ message: ChatMessage) async {
        if message.media != nil { return outbox.retry(message.clientMessageID) }
        await send(message.body, in: message.conversationID, clientMessageID: message.clientMessageID)
    }

    func markLatestRead(conversationID: String) async {
        guard let userID = activeUserID,
              let latest = messages[conversationID]?.last(where: { $0.senderID != userID }),
              reportedRead[conversationID] != latest.id || conversations.contains(where: { $0.id == conversationID && $0.unreadCount > 0 })
        else { return }
        do {
            if !isSample { try await ChatAPI.markRead(conversationID: conversationID, messageID: latest.id) }
            reportedRead[conversationID] = latest.id
            if let index = conversations.firstIndex(where: { $0.id == conversationID }) {
                unreadCount = max(0, unreadCount - conversations[index].unreadCount)
                conversations[index].unreadCount = 0
            }
            persist()
        } catch {
            // Read receipt retries after next refresh/open. Message delivery stays unaffected.
        }
    }

    func setDraft(_ text: String, conversationID: String) {
        let text = text.trimmed
        guard drafts[conversationID] ?? "" != text else { return }
        drafts[conversationID] = text.isEmpty ? nil : text
    }

    /// The address or number this person sent last, so it need not be typed twice.
    func lastCard(where matches: (ChatCard) -> Bool) -> ChatCard? {
        messages.values.joined()
            .filter { $0.senderID == userID }
            .sorted { $0.createdAt > $1.createdAt }
            .lazy.compactMap { $0.media == nil ? ChatCard($0.body) : nil }
            .first(where: matches)
    }

    func setTyping(_ value: Bool, conversationID: String) {
        if isSample { return }
        socket.sendTyping(conversationID: conversationID, isTyping: value)
    }

    func setArchived(_ archived: Bool, conversationID: String) async {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        let previousValue = conversations[index].archived
        conversations[index].archived = archived
        errorMessage = nil
        if isSample { return }
        persist()

        do {
            let updated = try await ChatAPI.update(conversationID: conversationID, archived: archived)
            upsert(updated)
            persist()
        } catch {
            if ChatAPI.isNotFound(error) {
                removeStaleConversation(conversationID)
                await refresh()
            } else {
                if let rollbackIndex = conversations.firstIndex(where: { $0.id == conversationID }) {
                    conversations[rollbackIndex].archived = previousValue
                }
                errorMessage = "chat.error.update_failed".localized
                persist()
            }
        }
    }

    func setMuted(_ muted: Bool, conversationID: String) async {
        if isSample {
            if let index = conversations.firstIndex(where: { $0.id == conversationID }) { conversations[index].muted = muted }
            return
        }
        do {
            let updated = try await ChatAPI.update(conversationID: conversationID, muted: muted)
            upsert(updated)
            persist()
        } catch { errorMessage = error.localizedDescription }
    }

    func closeDeal(conversationID: String) async throws {
        let updated = try await ChatAPI.close(conversationID: conversationID)
        upsert(updated)
        await loadMessages(conversationID: conversationID, force: true)
        persist()
    }

    func report(messageID: String, reason: String) async throws {
        try await ChatAPI.report(messageID: messageID, reason: reason)
    }

    func block(conversationID: String) async throws {
        try await ChatAPI.block(conversationID: conversationID)
        conversations.removeAll { $0.id == conversationID }
        unreadCount = conversations.reduce(0) { $0 + $1.unreadCount }
        persist()
    }

    func review(conversationID: String, rating: Int, comment: String?) async throws {
        try await ChatAPI.review(conversationID: conversationID, rating: rating, comment: comment)
    }

    private func handle(_ event: ChatSocketEvent) {
        guard event.type != "connected" else { return }
        if let conversationID = event.conversationID,
           let messageID = event.messageID,
           event.type == "message.delivered" || event.type == "message.read" {
            var items = messages[conversationID, default: []]
            guard let receiptIndex = items.firstIndex(where: { $0.id == messageID }) else { return }
            let receiptDate = event.readAt ?? event.deliveredAt ?? Date()
            let cutoff = items[receiptIndex].createdAt
            for index in items.indices where items[index].senderID == activeUserID && items[index].createdAt <= cutoff {
                guard ![.sending, .failed].contains(items[index].deliveryState) else { continue }
                // Changed in place, so a photo stays with its message.
                if event.type == "message.read" {
                    items[index].deliveredAt = items[index].deliveredAt ?? receiptDate
                    items[index].readAt = receiptDate
                    items[index].deliveryState = .read
                } else {
                    items[index].deliveredAt = receiptDate
                    items[index].deliveryState = .delivered
                }
            }
            messages[conversationID] = items
            persist()
            return
        }
        if let conversationID = event.conversationID, let messageID = event.messageID, event.type == "message.played" {
            change(messageID, in: conversationID) { $0.media?.playedAt = event.playedAt ?? Date() }
            persist()
            return
        }
        if let conversationID = event.conversationID, let messageID = event.messageID, event.type == "message.media_removed" {
            markRemoved(messageID, in: conversationID, body: event.body)
            return
        }
        if let conversationID = event.conversationID, event.type == "typing" {
            typingExpiryTasks[conversationID]?.cancel()
            if event.isTyping == true {
                typingConversationIDs.insert(conversationID)
                typingExpiryTasks[conversationID] = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(6))
                    guard !Task.isCancelled else { return }
                    self?.typingConversationIDs.remove(conversationID)
                    self?.typingExpiryTasks[conversationID] = nil
                }
            } else {
                typingConversationIDs.remove(conversationID)
                typingExpiryTasks[conversationID] = nil
            }
            return
        }
        if let message = event.message {
            let alreadyKnown = messages[message.conversationID, default: []].contains {
                $0.id == message.id || $0.clientMessageID == message.clientMessageID
            }
            replaceMessage(message, matchingClientID: message.clientMessageID)
            updateConversationPreview(with: message)
            if message.senderID != activeUserID, !alreadyKnown {
                unreadCount += 1
                if let index = conversations.firstIndex(where: { $0.id == message.conversationID }) {
                    conversations[index].unreadCount += 1
                } else {
                    Task { await refresh() }
                }
                if activeConversationID != message.conversationID {
                    ChatInAppNotifier.shared.present(
                        conversationID: message.conversationID,
                        title: conversations.first(where: { $0.id == message.conversationID })?.otherUserName
                            ?? "chat.notification.title".localized,
                        body: message.previewText
                    )
                }
            }
            // An answer is what the photos were waiting for.
            if message.senderID != activeUserID, conversations.first(where: { $0.id == message.conversationID })?.attachments?.waitForReply == true {
                refreshAttachments(message.conversationID)
            }
            typingConversationIDs.remove(message.conversationID)
            typingExpiryTasks[message.conversationID]?.cancel()
            typingExpiryTasks[message.conversationID] = nil
            persist()
        }
        if event.type == "conversation.closed" {
            Task { await refresh() }
        }
    }

    private func updateConversationPreview(with message: ChatMessage) {
        guard let index = conversations.firstIndex(where: { $0.id == message.conversationID }) else {
            Task { await refresh() }
            return
        }
        conversations[index].lastMessagePreview = message.body
        conversations[index].lastMedia = message.media
        conversations[index].lastMessageSenderID = message.senderID
        conversations[index].lastMessageAt = message.createdAt
        conversations.sort { ($0.lastMessageAt ?? $0.createdAt) > ($1.lastMessageAt ?? $1.createdAt) }
    }

    private func replaceMessage(_ message: ChatMessage, matchingClientID: String) {
        var items = messages[message.conversationID, default: []]
        if let index = items.firstIndex(where: { $0.clientMessageID == matchingClientID || $0.id == message.id }) {
            items[index] = message
        } else {
            items.append(message)
        }
        items.sort(by: Self.inOrder)
        messages[message.conversationID] = items
    }

    private func mergedMessages(_ values: [ChatMessage]) -> [ChatMessage] {
        var byIdentity: [String: ChatMessage] = [:]
        for message in values {
            let key = "\(message.senderID):\(message.clientMessageID)"
            if let existing = byIdentity[key] {
                let rank: [ChatDeliveryState: Int] = [.failed: 0, .sending: 1, .sent: 2, .delivered: 3, .read: 4]
                if rank[existing.deliveryState, default: 0] > rank[message.deliveryState, default: 0] { continue }
            }
            byIdentity[key] = message
        }
        return byIdentity.values.sorted(by: Self.inOrder)
    }

    /// What is still on its way stands at the end. Otherwise the second photo would jump above the first one as soon as
    /// that one gets the time of the server.
    static func inOrder(_ first: ChatMessage, _ second: ChatMessage) -> Bool {
        let (firstWaits, secondWaits) = (first.deliveryState == .sending, second.deliveryState == .sending)
        return firstWaits == secondWaits ? first.createdAt < second.createdAt : secondWaits
    }

    private func setNextMessageCursor(_ cursor: String?, conversationID: String) {
        nextMessageCursor[conversationID] = cursor
        if cursor == nil { olderMessageConversationIDs.remove(conversationID) }
        else { olderMessageConversationIDs.insert(conversationID) }
    }

    private func setNextConversationCursor(_ cursor: String?, archived: Bool) {
        nextConversationCursor[archived] = cursor
        if archived { hasMoreArchivedConversations = cursor != nil }
        else { hasMoreActiveConversations = cursor != nil }
    }

    private func replaceConversations(with values: [ChatConversation], archived: Bool) {
        conversations.removeAll { $0.archived == archived }
        conversations.append(contentsOf: values)
    }

    private func upsert(_ conversation: ChatConversation) {
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index] = conversation
        } else {
            conversations.insert(conversation, at: 0)
        }
        unreadCount = conversations.reduce(0) { $0 + $1.unreadCount }
    }

    private func removeStaleConversation(_ conversationID: String) {
        conversations.removeAll { $0.id == conversationID }
        messages[conversationID] = nil
        nextMessageCursor[conversationID] = nil
        olderMessageConversationIDs.remove(conversationID)
        loadingOlderConversationIDs.remove(conversationID)
        typingConversationIDs.remove(conversationID)
        typingExpiryTasks[conversationID]?.cancel()
        typingExpiryTasks[conversationID] = nil
        unreadCount = conversations.reduce(0) { $0 + $1.unreadCount }
        errorMessage = nil
        persist()
    }

    // MARK: Photos and voice messages

    /// The server has photos and voice messages switched on. Without that nothing is asked for that this phone does not have.
    func mediaIsOn(_ conversationID: String) -> Bool {
        isSample || conversations.first { $0.id == conversationID }?.attachments?.isOn == true
    }

    /// The bubble of a photo or voice message follows its place in the queue.
    private func show(_ item: ChatOutboxItem) {
        guard let userID = activeUserID else { return }
        if messages[item.conversationID]?.contains(where: { $0.clientMessageID == item.id && ![.sending, .failed].contains($0.deliveryState) }) == true { return }
        replaceMessage(item.message(from: userID), matchingClientID: item.id)
        // The server knows more about this conversation than the phone: closed, switched off, or still waiting for an answer.
        if ["chat_media_off", "chat_media_wait_reply", "chat_media_closed"].contains(item.failureCode) { refreshAttachments(item.conversationID) }
        persist()
    }

    private func sent(_ message: ChatMessage, _ item: ChatOutboxItem, _ file: Data) {
        if message.has(.photo) {
            // Our own photo need not be loaded again.
            Task { await ChatMediaFiles.shared.keep(file, for: message.id, .full) }
        }
        if let userID = activeUserID { VoicePlayer.shared.renamed(item.message(from: userID).id, to: message.id) }
        replaceMessage(message, matchingClientID: item.id)
        updateConversationPreview(with: message)
        noteAnswers(in: [message])
        let hasAnswer = messages[item.conversationID, default: []].contains { $0.senderID != activeUserID && $0.kind == "text" }
        if !hasAnswer, !outbox.items.contains(where: { $0.conversationID == item.conversationID && $0.id != item.id }) { refreshAttachments(item.conversationID) }
        persist()
    }

    private func refreshAttachments(_ conversationID: String) {
        guard !isSample else { return }
        let userID = activeUserID
        Task {
            guard let remote = try? await ChatAPI.conversation(id: conversationID), activeUserID == userID else { return }
            upsert(remote)
            persist()
        }
    }

    /// Takes back what was cancelled on the way, and tells the queue about messages that had arrived after all.
    private func tidied(_ page: ChatMessagePage) -> ChatMessagePage {
        let items = page.items.filter { !outbox.isCancelled($0.clientMessageID) }.map { message in
            var message = message
            if message.has(.voice), message.media?.playedAt == nil, let date = playedHere[message.id] { message.media?.playedAt = date }
            return message
        }
        for message in items where outbox.item(message.clientMessageID) != nil { outbox.arrived(message) }
        return ChatMessagePage(items: items, nextCursor: page.nextCursor)
    }

    /// Listened to for the first time. The dot goes at once, on the other phone as soon as the server knows.
    func markPlayed(_ message: ChatMessage) async {
        guard message.senderID != activeUserID, message.has(.voice), message.media?.playedAt == nil, playedHere[message.id] == nil else { return }
        let date = Date()
        playedHere[message.id] = date
        change(message.id, in: message.conversationID) { $0.media?.playedAt = date }
        guard !isSample else { return }
        persist()
        // Asked again with the next play after a new start if this fails; the message itself is not touched.
        try? await ChatMediaAPI.played(messageID: message.id)
    }

    /// The picture of a message, decoded to the size it is drawn at. From the queue as long as it is not sent.
    func photo(of message: ChatMessage, _ variant: ChatMediaVariant, maxPixel: Int) async throws -> UIImage {
        if let file = outbox.file(message.clientMessageID) {
            let image = await Task.detached(priority: .userInitiated) { (try? Data(contentsOf: file)).flatMap { ChatMediaFiles.decode($0, maxPixel: maxPixel) } }.value
            guard let image else { throw ChatMediaError.unusable }
            return image
        }
        #if DEBUG
        if isSample { return try await ChatSamples.photo(message, maxPixel: maxPixel) }
        #endif
        return try await ChatMediaFiles.shared.image(for: message.id, variant, maxPixel: maxPixel, offline: !mediaIsOn(message.conversationID))
    }

    /// From the queue as long as it is not sent, then from this phone or the server.
    private func voice(of message: ChatMessage) async throws -> Data {
        if let file = outbox.file(message.clientMessageID) { return try Data(contentsOf: file) }
        #if DEBUG
        if isSample { return ChatSamples.sound(seconds: message.media?.seconds ?? 1) }
        #endif
        return try await ChatMediaFiles.shared.data(for: message.id, .audio, offline: !mediaIsOn(message.conversationID))
    }

    /// The next voice message of the other person that was not listened to yet.
    func nextVoice(after track: VoicePlayer.Track) -> ChatMessage? {
        let list = messages[track.conversationID, default: []]
        guard let index = list.firstIndex(where: { $0.id == track.messageID }), list[index].senderID != userID else { return nil }
        return list[(index + 1)...].first { $0.senderID != userID && $0.has(.voice) && $0.media?.playedAt == nil }
    }

    /// Deletes a photo or voice message for both. One that is still on its way is only taken back.
    func removeMedia(_ message: ChatMessage) async throws {
        if outbox.item(message.clientMessageID) != nil {
            outbox.cancel(message.clientMessageID)
            messages[message.conversationID]?.removeAll { $0.clientMessageID == message.clientMessageID }
            persist()
            return
        }
        if !isSample { try await ChatMediaAPI.remove(messageID: message.id) }
        markRemoved(message.id, in: message.conversationID, body: nil)
    }

    private func markRemoved(_ messageID: String, in conversationID: String, body: String?) {
        var removed: ChatMedia?
        change(messageID, in: conversationID) {
            $0.media?.removed = true
            $0.media?.caption = nil
            $0.media?.waveform = nil
            removed = $0.media
            if let words = body ?? removed?.label { $0.body = words }
        }
        if let removed, messages[conversationID]?.last?.id == messageID, let index = conversations.firstIndex(where: { $0.id == conversationID }) {
            conversations[index].lastMedia = removed
            conversations[index].lastMessagePreview = removed.label
        }
        if VoicePlayer.shared.track?.messageID == messageID { VoicePlayer.shared.stop() }
        Task { await ChatMediaFiles.shared.forget(messageID: messageID) }
        persist()
    }

    private func change(_ messageID: String, in conversationID: String, _ edit: (inout ChatMessage) -> Void) {
        guard let index = messages[conversationID]?.firstIndex(where: { $0.id == messageID }) else { return }
        edit(&messages[conversationID]![index])
    }

    // MARK: Covered photos

    func reveal(_ message: ChatMessage) { editCovers { $0.show(message.id) } }

    func alwaysReveal(conversationID: String) { editCovers { $0.trust(conversationID) } }

    private func noteAnswers(in messages: [ChatMessage]) {
        guard let userID = activeUserID else { return }
        editCovers { $0.noteAnswers(in: messages, me: userID) }
    }

    private func editCovers(_ edit: (inout ChatPhotoCovers) -> Void) {
        var changed = covers
        edit(&changed)
        guard changed != covers else { return }
        covers = changed
        if let userID = activeUserID, !isSample { covers.save(userID: userID) }
    }

    /// Nothing is on its way any more after a new start. A text can be sent again by hand; photos and voice messages come back from the queue.
    static func afterRestart(_ messages: [ChatMessage]) -> [ChatMessage] {
        messages.compactMap { message in
            guard [.sending, .failed].contains(message.deliveryState) else { return message }
            guard message.media == nil else { return nil }
            var message = message
            message.deliveryState = .failed
            return message
        }
    }

    private func persist() {
        guard let userID = activeUserID, !isSample else { return }
        let conversations = conversations
        let messages = messages
        Task { await cache.save(userID: userID, conversations: conversations, messages: messages) }
    }
}
