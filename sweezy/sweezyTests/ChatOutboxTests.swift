import Combine
import Foundation
import os
import Testing
import UIKit
@testable import sweezy

/// The queue of photos and voice messages with a scripted server and a clock that only moves when a test says so.
@MainActor
struct ChatOutboxTests {
    /// Answers in the order that was written down. Once nothing is left, everything arrives.
    private final class Script: @unchecked Sendable {
        enum Answer { case arrives, fails(any Error), hangs }

        private struct State {
            var answers: [Answer] = []
            var sent: [String] = []
            var takenBack: [String] = []
            /// What the server has in the end.
            var stored: Set<String> = []
            var knowsOnTry = 1
        }

        private let state = OSAllocatedUnfairLock(initialState: State())
        var sent: [String] { state.withLock { $0.sent } }
        var takenBack: [String] { state.withLock { $0.takenBack } }
        var stored: Set<String> { state.withLock { $0.stored } }

        func next(_ answers: Answer...) { state.withLock { $0.answers = answers } }
        func store(_ id: String) { state.withLock { _ = $0.stored.insert(id) } }
        func forget(_ id: String) { state.withLock { _ = $0.stored.remove(id) } }

        var server: ChatOutbox.Server {
            ChatOutbox.Server(
                send: { [self] item, _, progress in
                    let answer = state.withLock { state -> Answer in
                        state.sent.append(item.id)
                        return state.answers.isEmpty ? .arrives : state.answers.removeFirst()
                    }
                    switch answer {
                    case .hangs:
                        try await Task.sleep(for: .seconds(60))
                        throw URLError(.timedOut)
                    case .fails(let error): throw error
                    case .arrives:
                        progress(1)
                        store(item.id)
                        return ChatMessage(id: "server-\(item.id)", conversationID: item.conversationID, senderID: "me", clientMessageID: item.id, body: item.media.label, createdAt: Date(), media: item.media)
                    }
                },
                takeBack: { [self] item in
                    state.withLock { state in
                        state.takenBack.append(item.id)
                        return state.stored.remove(item.id) != nil
                    }
                }
            )
        }
    }

    private final class Clock { var now = Date(timeIntervalSince1970: 1_798_280_000) }

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)")
    private let script = Script()
    private let clock = Clock()
    private let online = CurrentValueSubject<Bool, Never>(true)

    private func outbox(signedIn: Bool = true) -> ChatOutbox {
        let outbox = ChatOutbox(root: root, server: script.server, online: online.eraseToAnyPublisher(), now: { [clock] in clock.now }, wakesItself: false)
        if signedIn { outbox.start(userID: "me") }
        return outbox
    }

    private func photo() throws -> ChatPhotoPreparer.Prepared {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("p-\(UUID().uuidString).jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xD9]).write(to: file)
        return ChatPhotoPreparer.Prepared(file: file, width: 100, height: 80, tone: "AABBCC", preview: UIImage())
    }

    private func add(_ outbox: ChatOutbox, to conversation: String = "c1", caption: String? = nil) throws -> String {
        outbox.add(photo: try photo(), caption: caption, to: conversation)
        return try #require(outbox.items.last?.id)
    }

    private func until(_ what: String = "", _ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(condition(), "\(what)")
    }

    private func refusal(_ status: Int, _ code: String?) -> NSError {
        APIErrorText.error(domain: "ChatAPI", status: status, data: Data((code.map { #"{"detail":{"code":"\#($0)"}}"# } ?? "{}").utf8))
    }

    private var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: ChatFolders.outbox(userID: "me", in: root).path)) ?? []).filter { $0 != "queue.json" } }

    // MARK: Arriving

    @Test func aPhotoArrivesAndNothingIsLeft() async throws {
        let outbox = outbox()
        var steps: [ChatOutboxItem.Step] = [], arrived: [String] = []
        outbox.onChange = { steps.append($0.step) }
        outbox.onSent = { message, _, file in arrived.append(message.clientMessageID); #expect(!file.isEmpty) }
        let id = try add(outbox, caption: "  Hallo  ")
        #expect(outbox.items.first?.media.caption == "Hallo")
        await until { outbox.items.isEmpty }
        #expect(arrived == [id])
        #expect(steps == [.waiting, .sending])
        #expect(files.isEmpty)
    }

    @Test func photosOfOneChatGoOneAfterTheOther() async throws {
        let outbox = outbox()
        script.next(.hangs)
        let first = try add(outbox), second = try add(outbox), other = try add(outbox, to: "c2")
        await until { self.script.sent.count == 2 }
        // The second photo of this chat waits, another chat does not.
        #expect(Set(script.sent) == [first, other])
        #expect(outbox.item(second)?.step == .waiting)
        outbox.cancel(first)
        await until { self.script.sent.contains(second) }
    }

    // MARK: Trouble

    @Test func withoutAConnectionItWaitsAndThenGoesOn() async throws {
        online.send(false)
        let outbox = outbox()
        let id = try add(outbox)
        try await Task.sleep(for: .milliseconds(40))
        #expect(script.sent.isEmpty)
        #expect(outbox.isWaitingForNetwork)
        #expect(outbox.item(id)?.step == .waiting)
        online.send(true)
        await until { outbox.items.isEmpty }
        #expect(script.sent == [id])
    }

    @Test func theSameIDIsTriedAgainAfterEveryPause() async throws {
        let outbox = outbox()
        let trouble = Script.Answer.fails(URLError(.networkConnectionLost))
        script.next(trouble, trouble, trouble, trouble, trouble, trouble)
        let id = try add(outbox)
        for (attempt, pause) in [2.0, 8, 30, 60, 60].enumerated() {
            await until("try \(attempt + 1)") { outbox.item(id)?.attempts == attempt + 1 }
            #expect(outbox.item(id)?.nextTry == clock.now.addingTimeInterval(pause))
            clock.now += pause - 1
            outbox.work()
            #expect(script.sent.count == attempt + 1)
            clock.now += 1
            outbox.work()
        }
        await until { outbox.item(id)?.step == .failed }
        #expect(script.sent == Array(repeating: id, count: 6))
        #expect(outbox.item(id)?.canRetry == true)
        #expect(outbox.item(id)?.failureText == nil)

        outbox.retry(id)
        await until { outbox.items.isEmpty }
        #expect(Set(script.sent) == [id])
    }

    @Test func theCodeDecidesAndNotTheNumber() {
        #expect(ChatOutbox.verdict(refusal(429, "chat_media_busy")) == .again)
        #expect(ChatOutbox.verdict(refusal(429, "chat_media_too_fast")) == .later(60))
        #expect(ChatOutbox.verdict(refusal(429, "chat_media_daily_limit")) == .failed(code: "chat_media_daily_limit"))
        #expect(ChatOutbox.verdict(refusal(409, "chat_media_full")) == .failed(code: "chat_media_full"))
        #expect(ChatOutbox.verdict(refusal(403, "chat_media_off")) == .failed(code: "chat_media_off"))
        #expect(ChatOutbox.verdict(refusal(400, nil)) == .again)
        #expect(ChatOutbox.verdict(refusal(502, nil)) == .again)
        #expect(ChatOutbox.verdict(refusal(404, nil)) == .failed(code: "status_404"))
        #expect(ChatOutbox.verdict(URLError(.timedOut)) == .again)
    }

    @Test func aRefusalFailsAtOnceAndSaysWhy() async throws {
        let outbox = outbox()
        script.next(.fails(refusal(400, "chat_media_dimensions")))
        let id = try add(outbox)
        await until { outbox.item(id)?.step == .failed }
        #expect(script.sent.count == 1)
        #expect(outbox.item(id)?.canRetry == false)
        #expect(outbox.item(id)?.failureText == "api.error.code.chat_media_dimensions".localized)
        #expect(outbox.item(id)?.message(from: "me").deliveryState == .failed)
        // The next photo does not wait for it.
        let next = try add(outbox)
        await until { self.script.stored.contains(next) }
    }

    @Test func everyRefusalHasWordsInEveryLanguage() {
        for code in ["off", "wait_reply", "closed", "type", "dimensions", "duration", "broken", "too_large", "too_fast", "daily_limit", "storage_limit", "full"] {
            let key = "api.error.code.chat_media_\(code)"
            #expect(key.localized != key, "\(key)")
        }
    }

    // MARK: A new start of the app

    @Test func theQueueSurvivesTheEndOfTheApp() async throws {
        online.send(false)
        var first: ChatOutbox? = outbox()
        let id = try add(try #require(first), caption: "Ось він")
        first = nil
        online.send(true)
        let second = outbox()
        #expect(second.items.first?.media.caption == "Ось він" || script.sent == [id])
        await until { second.items.isEmpty }
        #expect(script.sent == [id])
    }

    @Test func filesNobodyKnowsAreRemoved() throws {
        let stray = ChatFolders.outbox(userID: "me", in: root).appendingPathComponent("stray.jpg")
        try Data([1]).write(to: stray)
        _ = outbox()
        #expect(!FileManager.default.fileExists(atPath: stray.path))
    }

    @Test func anotherPersonDoesNotSendThem() async throws {
        online.send(false)
        let outbox = outbox()
        _ = try add(outbox)
        outbox.stop()
        #expect(outbox.items.isEmpty)
        online.send(true)
        outbox.start(userID: "somebody")
        try await Task.sleep(for: .milliseconds(40))
        #expect(script.sent.isEmpty)
        outbox.start(userID: "me")
        await until { self.script.sent.count == 1 }
    }

    @Test func yesterdaysPhotoIsNotSentBySurprise() async throws {
        online.send(false)
        let outbox = outbox()
        let id = try add(outbox)
        clock.now += 24 * 60 * 60 + 1
        online.send(true)
        await until { outbox.item(id)?.step == .failed }
        #expect(script.sent.isEmpty)
        outbox.retry(id)
        await until { outbox.items.isEmpty }
        #expect(script.sent == [id])
    }

    // MARK: Taking back

    @Test func whatWasNeverSentIsSimplyGone() throws {
        online.send(false)
        let outbox = outbox()
        let id = try add(outbox)
        outbox.cancel(id)
        #expect(outbox.items.isEmpty)
        #expect(files.isEmpty)
        #expect(script.takenBack.isEmpty)
    }

    @Test func aPhotoThatArrivedAfterAllIsTakenBack() async throws {
        let outbox = outbox()
        script.next(.hangs)
        let id = try add(outbox)
        await until { self.script.sent == [id] }
        // The server got it, only the answer is missing.
        script.store(id)
        outbox.cancel(id)
        #expect(files.isEmpty)
        #expect(outbox.isCancelled(id))
        await until { outbox.items.isEmpty }
        #expect(script.stored.isEmpty)
        #expect(script.takenBack == [id])
    }

    @Test func itAsksAgainUntilThePhotoCanNoLongerArrive() async throws {
        let outbox = outbox()
        script.next(.hangs)
        let id = try add(outbox)
        await until { self.script.sent == [id] }
        outbox.cancel(id)
        await until { self.script.takenBack.count == 1 && outbox.items.first?.nextTry != self.clock.now }
        // It arrives late, between the first and the second question.
        script.store(id)
        clock.now += 5
        outbox.work()
        await until { outbox.items.isEmpty }
        #expect(script.stored.isEmpty)
        #expect(script.takenBack.count == 2)
    }

    @Test func afterFortySecondsNothingCanArriveAnyMore() async throws {
        let outbox = outbox()
        script.next(.hangs)
        let id = try add(outbox)
        await until { self.script.sent == [id] }
        outbox.cancel(id)
        await until { self.script.takenBack.count == 1 && outbox.items.first?.attempts == 1 }
        clock.now += 5
        outbox.work()
        await until { self.script.takenBack.count == 2 && outbox.items.first?.attempts == 2 }
        clock.now += 34
        outbox.work()
        #expect(outbox.items.count == 1)
        clock.now += 1
        outbox.work()
        await until { outbox.items.isEmpty }
        #expect(script.takenBack.count == 3)
    }

    @Test func aCancelledPhotoIsStillTakenBackAfterANewStart() async throws {
        var first: ChatOutbox? = outbox()
        script.next(.hangs)
        let id = try add(try #require(first))
        await until { self.script.sent == [id] }
        script.store(id)
        online.send(false)
        first?.cancel(id)
        #expect(script.takenBack.isEmpty)
        first = nil

        let second = outbox()
        var shown: [String] = []
        second.onChange = { shown.append($0.id) }
        #expect(second.isCancelled(id))
        online.send(true)
        await until { second.items.isEmpty }
        #expect(script.stored.isEmpty)
        #expect(shown.isEmpty)
        #expect(script.sent == [id])
    }

    // MARK: In the conversation

    private func conversation(_ attachments: ChatAttachments? = ChatAttachments(photo: true, voice: true)) -> ChatConversation {
        var conversation = ChatConversation(id: "c1", listingID: nil, jobID: nil, networkProfileID: nil, socialProfileID: nil, listingType: "item", listingTitle: "", listingImageURL: nil,
                                            listingPrice: nil, listingStatus: "approved", otherUserID: "o", otherUserName: "Olena", isSeller: false, status: "open", lastMessagePreview: nil,
                                            lastMessageSenderID: nil, lastMessageAt: nil, unreadCount: 0, muted: false, archived: false, createdAt: Date())
        conversation.attachments = attachments
        return conversation
    }

    private func store(_ outbox: ChatOutbox, texts: Texts) -> ChatStore {
        let store = ChatStore(outbox: outbox) { conversation, id, body in
            texts.sent.append(body)
            return ChatMessage(id: "server-\(id)", conversationID: conversation, senderID: "me", clientMessageID: id, body: body, createdAt: Date())
        }
        let answer = ChatMessage(id: "o1", conversationID: "c1", senderID: "o", clientMessageID: "o1", body: "Hallo", createdAt: Date().addingTimeInterval(-60))
        store.signInForTest("me", conversations: [conversation()], messages: ["c1": [answer]])
        return store
    }

    private final class Texts { var sent: [String] = [] }

    @Test func aSentenceDoesNotOvertakeThreePhotos() async throws {
        let texts = Texts()
        clock.now = Date()
        let outbox = outbox(signedIn: false)
        let store = store(outbox, texts: texts)
        script.next(.hangs)
        let photos = try (0..<3).map { _ in try add(outbox) }
        await until { self.script.sent.count == 1 }
        clock.now = Date()
        let writing = Task { await store.send("Подобається?", in: "c1") }
        try await Task.sleep(for: .milliseconds(150))
        #expect(texts.sent.isEmpty)
        #expect(store.messages["c1"]?.last?.body == "Подобається?")
        #expect(store.messages["c1"]?.last?.deliveryState == .sending)

        // The first photo is taken back, the others arrive.
        try await store.removeMedia(try #require(store.messages["c1"]?.first { $0.clientMessageID == photos[0] }))
        await writing.value
        #expect(script.sent.suffix(2) == photos.suffix(2))
        #expect(texts.sent == ["Подобається?"])
        #expect(store.messages["c1"]?.map(\.clientMessageID).suffix(3).dropLast() == photos.suffix(2))
        #expect(store.messages["c1"]?.last?.body == "Подобається?")
    }

    @Test func aTextDoesNotWaitForAPhotoThatFailed() async throws {
        let texts = Texts()
        clock.now = Date()
        let outbox = outbox(signedIn: false)
        let store = store(outbox, texts: texts)
        script.next(.fails(refusal(400, "chat_media_broken")))
        let id = try add(outbox)
        await until { outbox.item(id)?.step == .failed }
        await store.send("Hallo", in: "c1")
        #expect(texts.sent == ["Hallo"])
        #expect(store.messages["c1"]?.first { $0.clientMessageID == id }?.deliveryState == .failed)

        try await store.removeMedia(try #require(store.messages["c1"]?.first { $0.clientMessageID == id }))
        #expect(store.messages["c1"]?.contains { $0.clientMessageID == id } == false)
        await until { outbox.items.contains { $0.step != .cancelled } == false }
    }

    @Test func aReceiptKeepsThePhoto() throws {
        let store = store(outbox(signedIn: false), texts: Texts())
        let photo = ChatMessage(id: "p1", conversationID: "c1", senderID: "me", clientMessageID: "p1", body: "Фото", createdAt: Date(), media: ChatMedia(kind: .photo, caption: "Ось", width: 10, height: 20))
        store.receiveForTest(try event(photo))
        store.receiveForTest(try event(#"{"type":"message.read","conversation_id":"c1","message_id":"p1","read_at":"2026-12-26T10:00:00Z"}"#))
        let message = try #require(store.messages["c1"]?.first { $0.id == "p1" })
        #expect(message.deliveryState == .read)
        #expect(message.media?.caption == "Ось")
    }

    @Test func listenedAndDeletedArriveOnTheOtherPhone() throws {
        let store = store(outbox(signedIn: false), texts: Texts())
        let voice = ChatMessage(id: "v1", conversationID: "c1", senderID: "me", clientMessageID: "v1", body: "Voice", createdAt: Date(), media: ChatMedia(kind: .voice, durationMS: 3000))
        store.receiveForTest(try event(voice))
        #expect(store.conversations.first?.lastMedia?.kind == .voice)
        store.receiveForTest(try event(#"{"type":"message.played","conversation_id":"c1","message_id":"v1","played_at":"2026-12-26T10:00:00Z"}"#))
        #expect(store.messages["c1"]?.first { $0.id == "v1" }?.media?.playedAt != nil)
        store.receiveForTest(try event(#"{"type":"message.media_removed","conversation_id":"c1","message_id":"v1","body":"Голосове видалено"}"#))
        #expect(store.messages["c1"]?.first { $0.id == "v1" }?.has(.voice) == false)
        #expect(store.conversations.first?.lastMedia?.removed == true)
    }

    private func event(_ json: String) throws -> ChatSocketEvent { try ChatAPI.decoder.decode(ChatSocketEvent.self, from: Data(json.utf8)) }

    private func event(_ message: ChatMessage) throws -> ChatSocketEvent {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try #require(String(data: encoder.encode(message), encoding: .utf8))
        return try event(#"{"type":"message.created","conversation_id":"c1","message":\#(body)}"#)
    }

    @Test func theFormHasExactlyWhatTheServerReads() throws {
        let item = ChatOutboxItem(id: "id-1", conversationID: "c1", media: ChatMedia(kind: .photo, caption: "Ось він", width: 1, height: 1), createdAt: Date())
        let text = String(decoding: ChatMediaAPI.form(item, file: Data("FILE".utf8), boundary: "B"), as: UTF8.self)
        #expect(text.contains("name=\"client_message_id\"\r\n\r\nid-1\r\n"))
        #expect(text.contains("name=\"kind\"\r\n\r\nphoto\r\n"))
        #expect(text.contains("name=\"caption\"\r\n\r\nОсь він\r\n"))
        #expect(text.contains("filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\nFILE\r\n--B--\r\n"))
        #expect(!text.contains("waveform"))
    }
}
