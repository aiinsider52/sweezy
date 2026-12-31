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
    /// The phone has a network at all.
    @Published private(set) var isOnline = true
    /// Conversations whose latest messages could not be loaded. What is saved can still be read.
    @Published private(set) var unloadedConversationIDs: Set<String> = []
    /// Words that were typed but not sent. They stay on this phone, for each person and conversation.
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

    private let cache: ChatCache
    private let socket = ChatSocketService()
    private var activeUserID: String?
    private var started = false
    /// Goes up with every sign-out. Whatever was started before that must not touch what comes after.
    private var session = 0
    /// What was saved on this phone has been read. Nothing is written before that.
    private var isOpen = false
    private var opening: Task<Void, Never>?
    private var refreshing: Task<Void, Never>?
    private var refreshedAt = Date.distantPast
    private var loadedAt: [String: Date] = [:]
    /// The live connection was gone, so something may have been missed.
    private var lostConnection = false
    private var saved: ChatCache.Snapshot?
    private var revision = 0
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
    /// Whoever sends the texts of a conversation, one after the other.
    private var textWork: [String: Task<Void, Never>] = [:]
    private var textPauses: [String: Date] = [:]
    private var textTries: [String: ChatTextQueue.Tries] = [:]
    private var textAlarm: Task<Void, Never>?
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
        isOpen = true
        self.conversations = conversations
        self.messages = messages
        outbox.start(userID: userID)
    }

    /// A new start of the app with what is saved for this person, but without a socket.
    func openForTest(_ userID: String) async {
        activeUserID = userID
        await open(userID)
        wakeTexts()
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

    init(
        outbox: ChatOutbox? = nil,
        cache: ChatCache = ChatCache(),
        postText: @escaping PostText = { try await ChatAPI.send(conversationID: $0, clientMessageID: $1, body: $2) }
    ) {
        self.outbox = outbox ?? ChatOutbox()
        self.cache = cache
        self.postText = postText
        self.outbox.onChange = { [weak self] item in self?.show(item) }
        self.outbox.onSent = { [weak self] message, item, file in self?.sent(message, item, file) }
        self.outbox.onNetworkChange = { [weak self] isOnline in self?.networkChanged(isOnline) }
        self.outbox.waitsForText = { [weak self] conversationID, date in self?.queuedTexts(in: conversationID).contains { $0.createdAt < date } ?? false }
        isOnline = !self.outbox.isWaitingForNetwork
        VoicePlayer.shared.onPlay = { [weak self] message in Task { await self?.markPlayed(message) } }
        VoicePlayer.shared.next = { [weak self] track in self?.nextVoice(after: track) }
        VoicePlayer.shared.source = { [weak self] message in try await self?.voice(of: message) ?? Data() }
        socket.onConnectionChange = { [weak self] connected in self?.connectionChanged(connected) }
        socket.onEvent = { [weak self] event in self?.handle(event) }
    }

    func start() async {
        if isSample { return }
        guard let userID = KeychainStore.get("user_id"), !userID.isEmpty else {
            stop()
            return
        }
        if activeUserID != userID {
            if activeUserID != nil { stop() }
            activeUserID = userID
        }
        await open(userID)
        guard activeUserID == userID else { return }
        if !started {
            started = true
            socket.connect()
        }
        wakeTexts()
        if let id = activeConversationID, isOlder(loadedAt[id], than: 10) {
            Task { await loadMessages(conversationID: id, force: true) }
        }
        // Several screens call this one after the other. The live connection reports what is new.
        if isOlder(refreshedAt, than: isConnected ? 45 : 10) { await refresh() }
    }

    private func isOlder(_ date: Date?, than seconds: TimeInterval) -> Bool {
        date.map { abs($0.timeIntervalSinceNow) > seconds } ?? true
    }

    /// Reads what this phone has saved. Everybody who starts the chat at the same time waits for the same reading.
    private func open(_ userID: String) async {
        guard !isOpen else { return }
        if let opening { return await opening.value }
        let session = session
        let task = Task { [weak self] in
            guard let self else { return }
            await self.read(userID, session)
        }
        opening = task
        await task.value
    }

    private func read(_ userID: String, _ session: Int) async {
        let snapshot = await cache.load(userID: userID)
        let words = await cache.loadDrafts(userID: userID)
        guard session == self.session else { return }
        opening = nil
        if let snapshot {
            // One that was opened in the meantime is there already.
            conversations += snapshot.conversations.filter { old in !conversations.contains { $0.id == old.id } }
            for (id, list) in snapshot.messages {
                messages[id] = mergedMessages(ChatTextQueue.afterRestart(list) + messages[id, default: []])
            }
            drafts = (words ?? [:]).merging(drafts) { _, typed in typed }
            unreadCount = conversations.reduce(0) { $0 + $1.unreadCount }
            saved = snapshot
            isOpen = true
        }
        covers = .load(userID: userID)
        await ChatMediaFiles.shared.open(userID: userID)
        guard session == self.session else { return }
        outbox.start(userID: userID)
    }

    func stop() {
        if isSample { return }
        started = false
        session += 1
        activeUserID = nil
        isOpen = false
        opening = nil
        refreshing?.cancel()
        refreshing = nil
        refreshedAt = .distantPast
        loadedAt = [:]
        saved = nil
        isLoading = false
        hasLoaded = false
        drafts = [:]
        reportedRead = [:]
        openedToTheStart = []
        socket.disconnect()
        outbox.stop()
        covers = ChatPhotoCovers()
        playedHere = [:]
        // The texts themselves stay in the saved messages and go on when the same person comes back.
        textWork.values.forEach { $0.cancel() }
        textWork = [:]
        textPauses = [:]
        textTries = [:]
        textAlarm?.cancel()
        unloadedConversationIDs = []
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
        // Hanging up is no loss of the connection.
        lostConnection = false
    }

    /// Signing out on purpose: the copy of the chats leaves this phone.
    func forgetCopy(of userID: String, keepingUnsent: Bool) {
        guard !isSample, !userID.isEmpty else { return }
        stop()
        revision += 1
        Task { [cache, revision] in await cache.forget(userID: userID, keepingUnsent: keepingUnsent, revision: revision) }
    }

    func reconnect() {
        guard started else { return }
        socket.reconnect()
    }

    private func networkChanged(_ isOnline: Bool) {
        guard self.isOnline != isOnline else { return }
        self.isOnline = isOnline
        guard isOnline else { return }
        wakeTexts()
        reconnect()
        watchActiveConversation()
    }

    private func connectionChanged(_ isConnected: Bool) {
        guard self.isConnected != isConnected else { return }
        self.isConnected = isConnected
        guard started, !isSample else { return }
        // The pause between two looks at the server depends on the connection.
        watchActiveConversation()
        guard isConnected else { return lostConnection = true }
        wakeTexts()
        let missed = lostConnection
        lostConnection = false
        if missed || isOlder(refreshedAt, than: 10) { Task { await refresh() } }
        if let id = activeConversationID, missed || isOlder(loadedAt[id], than: 10) {
            Task { await loadMessages(conversationID: id, force: true) }
        }
    }

    /// Whoever asks while the server is already answering gets the same answer.
    func refresh() async {
        guard activeUserID != nil, !isSample else { return }
        if let refreshing { return await refreshing.value }
        let session = session
        let task = Task { [weak self] in
            guard let self else { return }
            await self.loadConversations(session)
        }
        refreshing = task
        await task.value
    }

    /// Something has just changed on the server. An answer that is already on its way may not know it yet.
    private func refreshAnew() async {
        await refreshing?.value
        await refresh()
    }

    private func loadConversations(_ session: Int) async {
        guard session == self.session else { return }
        isLoading = conversations.isEmpty
        var failed = false
        async let activePage = try? ChatAPI.conversations()
        async let archivedPage = try? ChatAPI.conversations(archived: true)
        let (active, archived) = await (activePage, archivedPage)
        // Somebody else may have signed in while the server was answering.
        guard session == self.session else { return }
        refreshing = nil
        isLoading = false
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
        if !failed { refreshedAt = Date() }
        persist()
    }

    /// The view went away, or somebody signed out. That is nothing to tell anybody.
    private static func isCancelled(_ error: any Error) -> Bool {
        Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    func loadMoreConversations(archived: Bool) async {
        guard let cursor = nextConversationCursor[archived], !isLoadingMoreConversations else { return }
        let session = session
        isLoadingMoreConversations = true
        defer { if session == self.session { isLoadingMoreConversations = false } }
        do {
            let page = try await ChatAPI.conversations(archived: archived, cursor: cursor)
            guard session == self.session else { return }
            for conversation in page.items { upsert(conversation) }
            conversations.sort { ($0.lastMessageAt ?? $0.createdAt) > ($1.lastMessageAt ?? $1.createdAt) }
            setNextConversationCursor(page.nextCursor, archived: archived)
            persist()
        } catch {
            // Asked for by the list itself while scrolling, so a line in the list is enough.
            if session == self.session, !Self.isCancelled(error) { conversationLoadError = "chat.error.partial_load".localized }
        }
    }

    /// An answer of the server joins the list, unless somebody else has signed in while it was on its way.
    private func take(_ conversation: ChatConversation, _ session: Int) {
        guard session == self.session else { return }
        upsert(conversation)
        persist()
    }

    func openConversation(for listingID: String) async throws -> ChatConversation {
        if let existing = conversations.first(where: { $0.listingID == listingID && !$0.archived }) {
            return existing
        }
        let session = session
        let conversation = try await ChatAPI.createConversation(listingID: listingID)
        take(conversation, session)
        return conversation
    }

    func openJobConversation(for jobID: String) async throws -> ChatConversation {
        if let existing = conversations.first(where: { $0.jobID == jobID && !$0.archived }) {
            return existing
        }
        let session = session
        let conversation = try await ChatAPI.createJobConversation(jobID: jobID)
        take(conversation, session)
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
        let session = session
        do {
            let remote = try await ChatAPI.conversation(id: id)
            take(remote, session)
            return session == self.session ? remote : nil
        } catch {
            await refresh()
            return conversations.first(where: { $0.id == id })
        }
    }

    func setActiveConversation(_ id: String?) {
        activeConversationID = id
        // Opened before the app had started the chat: without a person, a text could neither be sent nor kept.
        if id != nil, activeUserID == nil { Task { await start() } }
        watchActiveConversation()
    }

    /// The live connection brings new messages. Looking at the server is only the safety net, and without a
    /// live connection the replacement for it.
    private func watchActiveConversation() {
        fallbackPollingTask?.cancel()
        fallbackPollingTask = nil
        guard let id = activeConversationID, !isSample else { return }
        fallbackPollingTask = Task { [weak self] in
            var misses = 0
            while let pause = self?.pauseBetweenLooks(misses: misses) {
                guard (try? await Task.sleep(for: .seconds(pause))) != nil, let self else { return }
                guard self.isOnline else { continue }
                await self.loadMessages(conversationID: id, force: true)
                misses = self.unloadedConversationIDs.contains(id) ? misses + 1 : 0
            }
        }
    }

    private func pauseBetweenLooks(misses: Int) -> Double {
        isConnected || !isOnline ? 60 : min(4 * pow(2, Double(min(misses, 3))), 30)
    }

    /// Nothing comes in and nothing goes out here right now.
    func isCutOff(_ conversationID: String) -> Bool {
        !isSample && (!isOnline || !isConnected && unloadedConversationIDs.contains(conversationID))
    }

    /// False when the server no longer has this conversation.
    /// A failure is no alert: it is noted in `unloadedConversationIDs`, and the saved messages stay readable.
    @discardableResult
    func loadMessages(conversationID: String, force: Bool = false) async -> Bool {
        if isSample { return true }
        if !force, messages[conversationID]?.isEmpty == false { return true }
        let session = session
        let known = Set(messages[conversationID, default: []].filter { !$0.isUnsent }.map(\.id))
        do {
            let answer = try await ChatAPI.messages(conversationID: conversationID)
            guard session == self.session else { return true }
            take(answer, in: conversationID, known: known)
            await markLatestRead(conversationID: conversationID)
        } catch {
            guard session == self.session else { return true }
            if ChatAPI.isNotFound(error) {
                removeStaleConversation(conversationID)
                return false
            }
            if !Self.isCancelled(error), !unloadedConversationIDs.contains(conversationID) { unloadedConversationIDs.insert(conversationID) }
        }
        return true
    }

    /// The latest page of a conversation. `known` are the ids that were here when the server was asked.
    func take(_ answer: ChatMessagePage, in conversationID: String, known: Set<String>) {
        let page = tidied(answer)
        let current = messages[conversationID, default: []]
        // The older pages that were already opened stay.
        let oldest = page.items.map(\.createdAt).min()
        let opened = current.filter { message in
            page.nextCursor != nil && oldest.map { message.createdAt < $0 } ?? false
        }
        // Sent or received while the server was answering: this page may not have them yet.
        let justIn = current.filter { !$0.isUnsent && !known.contains($0.id) }
        let merged = mergedMessages(opened + page.items + justIn + current.filter(\.isUnsent))
        if current != merged { messages[conversationID] = merged }
        noteAnswers(in: page.items)
        if opened.isEmpty || (nextMessageCursor[conversationID] == nil && !openedToTheStart.contains(conversationID)) {
            setNextMessageCursor(page.nextCursor, conversationID: conversationID)
        }
        loadedAt[conversationID] = Date()
        if unloadedConversationIDs.contains(conversationID) { unloadedConversationIDs.remove(conversationID) }
        persist()
        // A text may have arrived after all, and a photo may have waited for it.
        if current.contains(where: { $0.isUnsent && $0.media == nil }) { outbox.work() }
    }

    func loadOlderMessages(conversationID: String) async {
        #if DEBUG
        if isSample { return await loadOlderSample(conversationID) }
        #endif
        guard let cursor = nextMessageCursor[conversationID], isOnline,
              !loadingOlderConversationIDs.contains(conversationID) else { return }
        let session = session
        loadingOlderConversationIDs.insert(conversationID)
        defer { loadingOlderConversationIDs.remove(conversationID) }
        // Asked for by scrolling. If it fails, the next scroll asks again, and nobody has to press "OK".
        guard let answer = try? await ChatAPI.messages(conversationID: conversationID, before: cursor), session == self.session else { return }
        let page = tidied(answer)
        noteAnswers(in: page.items)
        messages[conversationID] = mergedMessages(page.items + messages[conversationID, default: []])
        if page.nextCursor == nil { openedToTheStart.insert(conversationID) }
        setNextMessageCursor(page.nextCursor, conversationID: conversationID)
        persist()
    }

    /// Returns when the text is sent, refused, or waits for a connection.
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
            // Two texts never have the same time, so their order cannot get lost.
            createdAt: max(Date(), queuedTexts(in: conversationID).last?.createdAt.addingTimeInterval(0.002) ?? .distantPast),
            deliveryState: isOnline || isSample ? .sending : .waiting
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
        // Saved before it is sent: the text is not lost if the app ends now.
        persist()
        textTries[clientMessageID] = nil
        textPauses[conversationID] = nil
        await workTexts(in: conversationID)?.value
    }

    /// Texts of this person that still have to go out, the oldest first.
    private func queuedTexts(in conversationID: String) -> [ChatMessage] {
        messages[conversationID, default: []]
            .filter { $0.media == nil && $0.senderID == activeUserID && ($0.deliveryState == .sending || $0.deliveryState == .waiting) }
    }

    /// There is a reason to believe that the server can be reached again.
    private func wakeTexts() {
        textPauses = [:]
        workAllTexts()
    }

    private func workAllTexts() {
        for id in messages.keys { workTexts(in: id) }
        setTextAlarm()
    }

    @discardableResult
    private func workTexts(in conversationID: String) -> Task<Void, Never>? {
        if let running = textWork[conversationID] { return running }
        guard isOnline, activeUserID != nil, !isSample, textPauses[conversationID] ?? .distantPast <= Date(), !queuedTexts(in: conversationID).isEmpty else { return nil }
        let session = session
        let task = Task { [weak self] in
            guard let self else { return }
            await self.sendTexts(in: conversationID, session)
        }
        textWork[conversationID] = task
        return task
    }

    private func sendTexts(in conversationID: String, _ session: Int) async {
        guard session == self.session else { return }
        textPauses[conversationID] = nil
        // The minute for a stuck photo is waited once, not again by every text behind it.
        var waitedUntil = Date.distantPast
        while isOnline, let text = queuedTexts(in: conversationID).first {
            if ChatTextQueue.isTooOld(text) {
                settle(text, as: .failed)
                continue
            }
            // A text does not overtake the photos that were sent before it.
            await waitForMedia(after: waitedUntil, before: text, session)
            guard session == self.session else { return }
            waitedUntil = text.createdAt
            // Meanwhile it can have been taken back, or the connection is gone.
            guard isOnline, queuedTexts(in: conversationID).first?.clientMessageID == text.clientMessageID else { continue }
            do {
                let sent = try await postText(conversationID, text.clientMessageID, text.body)
                guard session == self.session else { return }
                textTries[text.clientMessageID] = nil
                replaceMessage(sent, matchingClientID: text.clientMessageID)
                updateConversationPreview(with: sent)
                noteAnswers(in: [sent])
                persist()
                outbox.work()
            } catch {
                guard session == self.session else { return }
                guard goesOn(after: error, with: text) else { break }
            }
        }
        // The first one could not go out, so the others wait behind it.
        for text in queuedTexts(in: conversationID) { settle(text, as: .waiting) }
        textWork[conversationID] = nil
        outbox.work()
        setTextAlarm()
    }

    /// False if the whole conversation has to pause.
    private func goesOn(after error: any Error, with text: ChatMessage) -> Bool {
        let verdict = ChatTextQueue.verdict(error)
        if verdict == .busy {
            textPauses[text.conversationID] = Date().addingTimeInterval(ChatTextQueue.pauseWhenBusy)
            return false
        }
        var tries = textTries[text.clientMessageID] ?? .init()
        tries.all += 1
        if verdict == .broken { tries.breakdowns += 1 }
        if verdict == .refused || tries.breakdowns >= ChatTextQueue.breakdownsBeforeFailure {
            textTries[text.clientMessageID] = nil
            // The message itself says that it was not sent and offers to try again.
            settle(text, as: .failed)
            return true
        }
        textTries[text.clientMessageID] = tries
        textPauses[text.conversationID] = Date().addingTimeInterval(ChatTextQueue.pause(after: tries))
        return false
    }

    private func settle(_ text: ChatMessage, as state: ChatDeliveryState) {
        guard var list = messages[text.conversationID],
              let index = list.firstIndex(where: { $0.clientMessageID == text.clientMessageID && $0.isUnsent }),
              list[index].deliveryState != state else { return }
        list[index].deliveryState = state
        messages[text.conversationID] = list.sorted(by: Self.inOrder)
        persist()
        if state == .failed { outbox.work() }
    }

    private func setTextAlarm() {
        textAlarm?.cancel()
        textPauses = textPauses.filter { !queuedTexts(in: $0.key).isEmpty }
        guard isOnline, let next = textPauses.filter({ textWork[$0.key] == nil }).values.min() else { return }
        textAlarm = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 0.2)))) != nil else { return }
            self?.workAllTexts()
        }
    }

    /// Until the photos are there, one of them failed, the connection is gone, or a minute is over.
    private func waitForMedia(after earlier: Date, before text: ChatMessage, _ session: Int) async {
        let start = Date()
        while !Task.isCancelled, session == self.session, outbox.holdsBack(text.conversationID, after: earlier, before: text.createdAt), Date().timeIntervalSince(start) < 60 {
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    func retry(_ message: ChatMessage) async {
        if message.media != nil { return outbox.retry(message.clientMessageID) }
        await send(message.body, in: message.conversationID, clientMessageID: message.clientMessageID)
    }

    /// Takes back a text that has not gone out. If the server had it already, it comes back as sent.
    func removeUnsentText(_ message: ChatMessage) {
        guard message.media == nil else { return }
        messages[message.conversationID]?.removeAll { $0.clientMessageID == message.clientMessageID && $0.isUnsent }
        textTries[message.clientMessageID] = nil
        persist()
        outbox.work()
    }

    func markLatestRead(conversationID: String) async {
        guard let userID = activeUserID,
              let latest = messages[conversationID]?.last(where: { $0.senderID != userID }),
              reportedRead[conversationID] != latest.id || conversations.contains(where: { $0.id == conversationID && $0.unreadCount > 0 })
        else { return }
        let session = session
        do {
            if !isSample { try await ChatAPI.markRead(conversationID: conversationID, messageID: latest.id) }
            guard session == self.session else { return }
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
        // A page that closes after signing out must not leave its words to the next person.
        guard activeUserID != nil, drafts[conversationID] ?? "" != text else { return }
        drafts[conversationID] = text.isEmpty ? nil : text
        saveDrafts()
    }

    private func saveDrafts() {
        guard let userID = activeUserID, isOpen, !isSample else { return }
        revision += 1
        Task { [cache, drafts, revision] in await cache.save(drafts: drafts, userID: userID, revision: revision) }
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

        let session = session
        do {
            let updated = try await ChatAPI.update(conversationID: conversationID, archived: archived)
            take(updated, session)
        } catch {
            guard session == self.session else { return }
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
        let session = session
        do {
            let updated = try await ChatAPI.update(conversationID: conversationID, muted: muted)
            take(updated, session)
        } catch { if session == self.session { errorMessage = "chat.error.update_failed".localized } }
    }

    func closeDeal(conversationID: String) async throws {
        let session = session
        let updated = try await ChatAPI.close(conversationID: conversationID)
        guard session == self.session else { return }
        take(updated, session)
        await loadMessages(conversationID: conversationID, force: true)
    }

    func report(messageID: String, reason: String) async throws {
        try await ChatAPI.report(messageID: messageID, reason: reason)
    }

    func block(conversationID: String) async throws {
        let session = session
        try await ChatAPI.block(conversationID: conversationID)
        guard session == self.session else { return }
        conversations.removeAll { $0.id == conversationID }
        // Nothing more goes to this person.
        messages[conversationID]?.removeAll { $0.isUnsent && $0.media == nil }
        setDraft("", conversationID: conversationID)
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
                guard !items[index].isUnsent else { continue }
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
                    Task { await refreshAnew() }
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
            Task { await refreshAnew() }
        }
    }

    private func updateConversationPreview(with message: ChatMessage) {
        guard let index = conversations.firstIndex(where: { $0.id == message.conversationID }) else {
            Task { await refreshAnew() }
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
                let rank: [ChatDeliveryState: Int] = [.failed: 0, .sending: 1, .waiting: 1, .sent: 2, .delivered: 3, .read: 4]
                if rank[existing.deliveryState, default: 0] > rank[message.deliveryState, default: 0] { continue }
            }
            byIdentity[key] = message
        }
        return byIdentity.values.sorted(by: Self.inOrder)
    }

    /// What is still on its way stands at the end. Otherwise the second photo would jump above the first one as soon as
    /// that one gets the time of the server.
    static func inOrder(_ first: ChatMessage, _ second: ChatMessage) -> Bool {
        let onTheWay: [ChatDeliveryState] = [.sending, .waiting]
        let (firstWaits, secondWaits) = (onTheWay.contains(first.deliveryState), onTheWay.contains(second.deliveryState))
        guard firstWaits == secondWaits else { return secondWaits }
        return first.createdAt == second.createdAt ? first.clientMessageID < second.clientMessageID : first.createdAt < second.createdAt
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
        setDraft("", conversationID: conversationID)
        nextMessageCursor[conversationID] = nil
        olderMessageConversationIDs.remove(conversationID)
        loadingOlderConversationIDs.remove(conversationID)
        typingConversationIDs.remove(conversationID)
        typingExpiryTasks[conversationID]?.cancel()
        typingExpiryTasks[conversationID] = nil
        unloadedConversationIDs.remove(conversationID)
        unreadCount = conversations.reduce(0) { $0 + $1.unreadCount }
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
        if messages[item.conversationID]?.contains(where: { $0.clientMessageID == item.id && !$0.isUnsent }) == true { return }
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

    /// Writes the copy on this phone, but only if something is different.
    private func persist() {
        guard let userID = activeUserID, isOpen, !isSample else { return }
        let snapshot = ChatCache.Snapshot(conversations: conversations, messages: messages)
        guard snapshot != saved else { return }
        saved = snapshot
        revision += 1
        Task { [weak self, cache, revision] in
            // Not possible while the phone is locked. The next change, or the next look at the server, writes it again.
            let isSaved = await cache.save(snapshot, userID: userID, revision: revision)
            if !isSaved, self?.saved == snapshot { self?.saved = nil }
        }
    }
}
