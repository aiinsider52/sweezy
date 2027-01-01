import Combine
import Foundation
import Testing
@testable import sweezy

/// Texts written without a connection: they go out by themselves, once, in order, and only for the person who wrote them.
@MainActor
struct ChatTextQueueTests {
    private final class Server {
        var received: [(id: String, body: String)] = []
        /// Thrown one after the other. Once nothing is left, everything arrives.
        var errors: [any Error] = []
    }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("texts-\(UUID().uuidString)")
    private let online = CurrentValueSubject<Bool, Never>(true)
    private let server = Server()

    private func makeStore() -> ChatStore {
        let silent = ChatOutbox.Server(send: { _, _, _ in throw URLError(.notConnectedToInternet) }, takeBack: { _ in false })
        let outbox = ChatOutbox(root: root, server: silent, online: online.eraseToAnyPublisher(), wakesItself: false)
        return ChatStore(outbox: outbox, cache: ChatCache(root: root)) { [server] conversation, id, body in
            server.received.append((id, body))
            if !server.errors.isEmpty { throw server.errors.removeFirst() }
            return ChatMessage(id: "server-\(id)", conversationID: conversation, senderID: "me", clientMessageID: id, body: body, createdAt: Date())
        }
    }

    private func signedIn() -> ChatStore {
        let store = makeStore()
        store.signInForTest("me", conversations: [conversation])
        return store
    }

    private var conversation: ChatConversation { conversation("c1") }

    private func conversation(_ id: String) -> ChatConversation {
        ChatConversation(
            id: id, listingID: nil, jobID: nil, networkProfileID: nil, socialProfileID: nil, listingType: "item", listingTitle: "Velo",
            listingImageURL: nil, listingPrice: nil, listingStatus: "approved", otherUserID: "o", otherUserName: "Olena", isSeller: false,
            status: "active", lastMessagePreview: nil, lastMessageSenderID: nil, lastMessageAt: nil, unreadCount: 0, muted: false,
            archived: false, createdAt: Date(timeIntervalSince1970: 1_798_000_000)
        )
    }

    private func until(_ condition: () async -> Bool) async -> Bool {
        for _ in 0..<400 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    private func states(_ store: ChatStore) -> [ChatDeliveryState] { store.messages["c1", default: []].map(\.deliveryState) }

    private func refusal(_ status: Int) -> NSError { APIErrorText.error(domain: "ChatAPI", status: status, data: nil) }

    @Test func textsWrittenOfflineSurviveANewStartAndGoOutOnceInOrder() async {
        let before = signedIn()
        online.send(false)
        for text in ["eins", "zwei", "drei"] { await before.send(text, in: "c1") }
        #expect(states(before) == [.waiting, .waiting, .waiting])
        #expect(server.received.isEmpty)
        let ids = before.messages["c1", default: []].map(\.clientMessageID)
        let file = ChatCache(root: root)
        #expect(await until { await file.load(userID: "me")?.messages["c1"]?.count == 3 })
        before.stop()

        let after = makeStore()
        await after.openForTest("me")
        #expect(states(after) == [.waiting, .waiting, .waiting])
        online.send(true)
        #expect(await until { states(after) == [.sent, .sent, .sent] })
        #expect(server.received.map(\.id) == ids)
        #expect(server.received.map(\.body) == ["eins", "zwei", "drei"])
    }

    @Test func aLostConnectionIsNoFailure() async {
        let store = signedIn()
        server.errors = [URLError(.networkConnectionLost)]
        await store.send("Hallo", in: "c1")
        #expect(states(store) == [.waiting])

        // Written behind it, but it does not overtake.
        online.send(false)
        await store.send("Morgen?", in: "c1")
        online.send(true)
        #expect(await until { states(store) == [.sent, .sent] })
        #expect(server.received.map(\.body) == ["Hallo", "Hallo", "Morgen?"])
        #expect(server.received[0].id == server.received[1].id)
    }

    @Test func aRefusedTextWaitsForThePerson() async throws {
        let store = signedIn()
        server.errors = [refusal(403)]
        await store.send("Hallo", in: "c1")
        #expect(states(store) == [.failed])
        online.send(false)
        online.send(true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.received.count == 1)

        await store.retry(try #require(store.messages["c1"]?.first))
        #expect(states(store) == [.sent])
        #expect(server.received.count == 2)
        #expect(server.received[0].id == server.received[1].id)
    }

    /// More than 30 messages in a minute, for example after a day without a connection.
    @Test func tooManyTextsAtOnceOnlyWait() async throws {
        let store = signedIn()
        online.send(false)
        for text in ["eins", "zwei", "drei"] { await store.send(text, in: "c1") }
        server.errors = [refusal(429)]
        online.send(true)
        #expect(await until { server.received.count == 1 })
        try await Task.sleep(for: .milliseconds(100))
        // Nobody else is asked for the same "no", and nothing is marked as failed.
        #expect(server.received.count == 1)
        #expect(states(store) == [.waiting, .waiting, .waiting])

        online.send(false)
        online.send(true)
        #expect(await until { states(store) == [.sent, .sent, .sent] })
        #expect(server.received.map(\.body) == ["eins", "eins", "zwei", "drei"])
    }

    @Test func aPageThatClosesAfterSigningOutKeepsNoDraft() {
        let store = signedIn()
        store.stop()
        store.setDraft("Nur für mich", conversationID: "c1")
        store.signInForTest("somebody")
        #expect(store.drafts.isEmpty)
    }

    /// A chat can be opened before the saved list has been read. That must not replace the list.
    @Test func aChatOpenedEarlyKeepsTheSavedList() async {
        let before = signedIn()
        before.setDraft("x", conversationID: "c1")
        await before.send("Hallo", in: "c1")
        let file = ChatCache(root: root)
        #expect(await until { await file.load(userID: "me")?.conversations.map(\.id) == ["c1"] })
        before.stop()

        let after = makeStore()
        after.keep(conversation("c2"))
        await after.openForTest("me")
        #expect(Set(after.conversations.map(\.id)) == ["c2", "c1"])
    }

    /// The time of the server ends with "+00:00", and a plus in an address means a space.
    @Test func theNextPageIsAskedForWithAWholeDate() {
        #expect(ChatAPI.encoded(cursor: "2026-12-31T10:00:00.123456+00:00") == "2026-12-31T10:00:00.123456%2B00:00")
    }

    @Test func aTextTakenBackIsNotSent() async throws {
        let store = signedIn()
        online.send(false)
        await store.send("Hallo", in: "c1")
        store.removeUnsentText(try #require(store.messages["c1"]?.first))
        online.send(true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.received.isEmpty)
    }

    @Test func theAnswerDecidesWhetherItIsTriedAgain() {
        for code in [400, 403, 404, 409, 422] { #expect(ChatTextQueue.verdict(refusal(code)) == .refused) }
        for code in [500, 503] { #expect(ChatTextQueue.verdict(refusal(code)) == .broken) }
        #expect(ChatTextQueue.verdict(refusal(429)) == .busy)
        #expect(ChatTextQueue.verdict(refusal(401)) == .unreachable)
        #expect(ChatTextQueue.verdict(URLError(.timedOut)) == .unreachable)
    }

    @Test func draftsBelongToOnePersonAndOneConversation() async {
        let store = signedIn()
        store.setDraft("Wann passt es", conversationID: "c1")
        store.setDraft("Danke", conversationID: "c2")
        let file = ChatCache(root: root)
        #expect(await until { await file.loadDrafts(userID: "me")?.count == 2 })

        let same = makeStore()
        await same.openForTest("me")
        #expect(same.drafts == ["c1": "Wann passt es", "c2": "Danke"])
        let other = makeStore()
        await other.openForTest("somebody")
        #expect(other.drafts.isEmpty)
    }

    /// Version 2.5 wrote dates without milliseconds and knew neither drafts nor waiting texts.
    @Test func theCopyOfTheLastVersionIsRead() async throws {
        let now = Date(), format = Date.ISO8601FormatStyle()
        func message(_ id: String, _ state: String, _ date: Date) -> String {
            #"{"id":"\#(id)","conversation_id":"c1","sender_id":"me","client_message_id":"client-\#(id)","kind":"text","body":"\#(id)","created_at":"\#(date.formatted(format))","delivery_state":"\#(state)"}"#
        }
        let list = [
            message("read", "read", now.addingTimeInterval(-300)), message("refused", "failed", now.addingTimeInterval(-200)),
            message("old", "sending", now.addingTimeInterval(-25 * 3600)), message("fresh", "sending", now.addingTimeInterval(-100)),
        ].joined(separator: ",")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(#"{"conversations":[],"messages":{"c1":[\#(list)]}}"#.utf8).write(to: root.appendingPathComponent("me.json"))
        online.send(false)
        let store = makeStore()
        await store.openForTest("me")
        let states = Dictionary(uniqueKeysWithValues: store.messages["c1", default: []].map { ($0.id, $0.deliveryState) })
        #expect(states == ["read": .read, "refused": .failed, "old": .failed, "fresh": .waiting])
    }

    /// The server put the page together before the text arrived there.
    @Test func aPageThatIsAlreadyOldDoesNotRemoveWhatWasJustSent() async {
        let store = signedIn()
        let old = ChatMessage(id: "o1", conversationID: "c1", senderID: "o", clientMessageID: "client-o1", body: "Hallo", createdAt: Date().addingTimeInterval(-60))
        store.take(ChatMessagePage(items: [old], nextCursor: nil), in: "c1", known: [])
        await store.send("Ja", in: "c1")
        store.take(ChatMessagePage(items: [old], nextCursor: nil), in: "c1", known: ["o1"])
        #expect(store.messages["c1"]?.map(\.body) == ["Hallo", "Ja"])
    }

    @Test func aTextFromYesterdayGetsNoSecondLabel() {
        let now = Date()
        func message(_ id: String, _ sender: String, days: Double, _ state: ChatDeliveryState) -> ChatMessage {
            ChatMessage(id: id, conversationID: "c1", senderID: sender, clientMessageID: id, body: id, createdAt: now.addingTimeInterval(days * 86_400), deliveryState: state)
        }
        let items = ChatThread.items([message("a", "o", days: -1, .sent), message("b", "o", days: 0, .sent), message("c", "me", days: -1, .waiting)], me: "me")
        #expect(Set(items.map(\.id)).count == items.count)
    }
}
