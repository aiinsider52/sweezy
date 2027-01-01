import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import sweezy

/// What the server says about photos and voice messages, and what the app does with files it did not make itself.
@MainActor
struct ChatMediaModelTests {
    private func decode<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value { try ChatAPI.decoder.decode(type, from: Data(json.utf8)) }

    private func json(_ media: String) -> String {
        """
        {"id":"m1","conversation_id":"c1","sender_id":"o","client_message_id":"x1","kind":"text","body":"Фото","created_at":"2026-12-26T10:00:00Z",
         "delivered_at":null,"read_at":null,"deleted_at":null\(media)}
        """
    }

    @Test func aMessageOfAnOlderServerIsRead() throws {
        let message = try decode(ChatMessage.self, json(""))
        #expect(message.media == nil)
        #expect(message.words == "Фото")
    }

    @Test func photoAndVoiceAreRead() throws {
        let photo = try decode(ChatMessage.self, json(#","media":{"kind":"photo","caption":"Ось він","width":1440,"height":1920,"tone":"7A6F5B","duration_ms":null,"waveform":null,"played_at":null,"removed":false}"#))
        #expect(photo.has(.photo))
        #expect(photo.words == "Ось він")
        #expect(photo.previewText == "Ось він")
        #expect(photo.media?.aspect == 0.75)
        #expect(photo.media?.tone == "7A6F5B")

        let wave = String(repeating: "0123456789abcdef", count: 3)
        let voice = try decode(ChatMessage.self, json(#","media":{"kind":"voice","duration_ms":12400,"waveform":"\#(wave)","played_at":"2026-12-26T10:05:00Z"}"#))
        #expect(voice.has(.voice))
        #expect(voice.media?.seconds == 12.4)
        #expect(voice.media?.levels.count == 48)
        #expect(voice.media?.levels.max() == 15)
        #expect(voice.media?.playedAt != nil)
        // The words for older apps are never shown as if the person had written them.
        #expect(voice.words.isEmpty)
        #expect(voice.previewText.contains("0:12"))
    }

    @Test func aKindOfTheFutureFallsBackToItsWords() throws {
        let message = try decode(ChatMessage.self, json(#","media":{"kind":"video","duration_ms":"long"}"#))
        #expect(message.media == nil)
        #expect(message.words == "Фото")
    }

    @Test func aDeletedPhotoSaysSo() throws {
        let message = try decode(ChatMessage.self, json(#","media":{"kind":"photo","removed":true,"caption":"weg"}"#))
        #expect(!message.has(.photo))
        #expect(message.words.isEmpty)
        #expect(message.previewText == "chat.photo.removed".localized)
    }

    @Test func attachmentsAreOffUnlessTheServerSaysOtherwise() throws {
        #expect(try decode(ChatAttachments.self, #"{"photo":true,"voice":true,"wait_for_reply":true}"#) == ChatAttachments(photo: true, voice: true, waitForReply: true))
        #expect(try !decode(ChatAttachments.self, #"{"photo":false,"voice":false,"wait_for_reply":false}"#).isOn)
        // Without a decoder at the server there are no photos, but voice messages.
        #expect(try decode(ChatAttachments.self, #"{"photo":false,"voice":true,"wait_for_reply":false}"#).isOn)
    }

    @Test func aBubbleNeverGetsOutOfHand() {
        #expect(ChatMedia(kind: .photo, width: 100, height: 4000).aspect == 0.6)
        #expect(ChatMedia(kind: .photo, width: 4000, height: 100).aspect == 1.8)
        #expect(ChatMedia(kind: .photo).aspect == 1)
        #expect(ChatMedia(kind: .photo, width: 0, height: -3).aspect == 1)
    }

    @Test func timesAndDamagedWaves() {
        #expect(ChatMedia.clock(7.9) == "0:07")
        #expect(ChatMedia.clock(300) == "5:00")
        #expect(ChatMedia.clock(-1) == "0:00")
        #expect(ChatMedia(kind: .voice, waveform: "xyz").levels == Array(repeating: 1, count: 48))
        #expect(ChatMedia(kind: .voice).levels.count == 48)
    }

    // MARK: Hidden photos

    private func conversation(_ type: String) -> ChatConversation {
        ChatConversation(id: "c1", listingID: nil, jobID: nil, networkProfileID: nil, socialProfileID: nil, listingType: type, listingTitle: "", listingImageURL: nil, listingPrice: nil,
                         listingStatus: "approved", otherUserID: "o", otherUserName: "Olena", isSeller: false, status: "open", lastMessagePreview: nil, lastMessageSenderID: nil,
                         lastMessageAt: nil, unreadCount: 0, muted: false, archived: false, createdAt: Date())
    }

    private func photo(_ id: String, from sender: String) -> ChatMessage {
        ChatMessage(id: id, conversationID: "c1", senderID: sender, clientMessageID: id, body: "Фото", createdAt: Date(), media: ChatMedia(kind: .photo))
    }

    @Test func photosOfStrangersWaitForATap() {
        var covers = ChatPhotoCovers()
        let first = photo("1", from: "o"), second = photo("2", from: "o"), mine = photo("3", from: "me")
        let words = ChatMessage(id: "4", conversationID: "c1", senderID: "me", clientMessageID: "4", body: "Hallo", createdAt: Date())
        for type in ["friend", "network", "item", "job"] { #expect(covers.covers(first, in: conversation(type), me: "me")) }
        #expect(covers.covers(first, in: nil, me: "me"))
        #expect(!covers.covers(mine, in: conversation("friend"), me: "me"))

        // One answer is enough for a listing, but not between people who only know each other from the app.
        covers.noteAnswers(in: [words], me: "me")
        #expect(!covers.covers(first, in: conversation("item"), me: "me"))
        #expect(covers.covers(first, in: conversation("friend"), me: "me"))

        covers.show("1")
        #expect(!covers.covers(first, in: conversation("friend"), me: "me"))
        #expect(covers.covers(second, in: conversation("friend"), me: "me"))
        covers.trust("c1")
        #expect(!covers.covers(second, in: conversation("friend"), me: "me"))
    }

    @Test func aWordThatWasNotSentIsNoAnswer() {
        var covers = ChatPhotoCovers()
        covers.noteAnswers(in: [ChatMessage(id: "4", conversationID: "c1", senderID: "me", clientMessageID: "4", body: "Hallo", createdAt: Date(), deliveryState: .failed)], me: "me")
        #expect(covers.covers(photo("1", from: "o"), in: conversation("item"), me: "me"))
    }

    @Test func coversSurviveANewStart() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var covers = ChatPhotoCovers()
        covers.show("1")
        covers.trust("c7")
        covers.save(userID: "me/../x", to: root)
        #expect(ChatPhotoCovers.load(userID: "me/../x", from: root) == covers)
        #expect(ChatPhotoCovers.load(userID: "other", from: root) == ChatPhotoCovers())
    }

    // MARK: Files of others

    private func jpeg(_ width: Int, _ height: Int) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        return try #require(ChatPhotoPreparer.jpeg(image, quality: 0.7))
    }

    @Test func onlyWhatWasPromisedIsAccepted() throws {
        let photo = try jpeg(40, 30)
        let sound = Data([0, 0, 0, 24]) + Data("ftypM4A ".utf8) + Data(count: 20)
        try ChatMediaAPI.check(photo, type: "image/jpeg", variant: .thumb)
        try ChatMediaAPI.check(sound, type: "audio/mp4", variant: .audio)
        #expect(throws: ChatMediaError.unusable) { try ChatMediaAPI.check(photo, type: "text/html", variant: .full) }
        #expect(throws: ChatMediaError.unusable) { try ChatMediaAPI.check(photo, type: nil, variant: .full) }
        #expect(throws: ChatMediaError.unusable) { try ChatMediaAPI.check(Data("<html>".utf8), type: "image/jpeg", variant: .full) }
        #expect(throws: ChatMediaError.unusable) { try ChatMediaAPI.check(photo, type: "audio/mp4", variant: .audio) }
        #expect(throws: ChatMediaError.unusable) { try ChatMediaAPI.check(Data(), type: "image/jpeg", variant: .full) }
        #expect(throws: ChatMediaError.unusable) { try ChatMediaAPI.check(photo + Data(count: 2_000_000), type: "image/jpeg", variant: .full) }
    }

    @Test func hugeOrStrangePicturesAreNotDecoded() throws {
        #expect(ChatMediaFiles.decode(try jpeg(800, 600), maxPixel: 200)?.size == CGSize(width: 200, height: 150))
        #expect(ChatMediaFiles.decode(try jpeg(2048, 32), maxPixel: 400) != nil)
        // Read from the head of the file, before a pixel is unpacked.
        #expect(ChatMediaFiles.decode(try jpeg(2049, 32), maxPixel: 400) == nil)
        // A small file that pretends to be 60 000 pixels wide.
        var bomb = try jpeg(64, 64)
        let start = try #require(bomb.range(of: Data([0xFF, 0xC0]))?.lowerBound)
        bomb.replaceSubrange((start + 5)..<(start + 9), with: [0xEA, 0x60, 0xEA, 0x60])
        #expect(ChatMediaFiles.decode(bomb, maxPixel: 400) == nil)
        let png = try #require(UIImage(data: try jpeg(40, 40))?.pngData())
        #expect(ChatMediaFiles.decode(png, maxPixel: 400) == nil)
        #expect(ChatMediaFiles.decode(Data([0xFF, 0xD8, 0xFF]) + Data(count: 500), maxPixel: 400) == nil)
    }

    @Test func idsFromTheServerCannotLeaveTheFolder() {
        #expect(!ChatFolders.safeName("../../etc/passwd").contains("/"))
        #expect(!ChatFolders.safeName("../../etc/passwd").contains("."))
        #expect(ChatFolders.safeName("a1-B2_c3") == "a1-B2_c3")
        #expect(ChatFolders.safeName(String(repeating: "x", count: 500)).count == 80)
    }

    @Test func aFileIsLoadedOnceAndTheOldestGoFirst() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let photo = try jpeg(200, 100)
        let calls = Counter()
        let files = ChatMediaFiles(root: root, maximumBytes: photo.count * 2 + 10) { _, _ in
            await calls.add()
            return photo
        }
        await files.open(userID: "me")
        async let one = files.data(for: "a", .thumb)
        async let two = files.data(for: "a", .thumb)
        _ = try await (one, two)
        #expect(await calls.count == 1)
        #expect(try await files.data(for: "a", .thumb, offline: true) == photo)
        await #expect(throws: ChatMediaError.unavailable) { try await files.data(for: "b", .thumb, offline: true) }

        for id in ["b", "c"] {
            try await Task.sleep(for: .milliseconds(20))
            _ = try await files.data(for: id, .thumb)
        }
        await #expect(throws: ChatMediaError.unavailable) { try await files.data(for: "a", .thumb, offline: true) }
        #expect(try await files.data(for: "c", .thumb, offline: true) == photo)

        // Another person on this phone sees nothing of it.
        await files.open(userID: "other")
        await #expect(throws: ChatMediaError.unavailable) { try await files.data(for: "c", .thumb, offline: true) }
    }

    @Test func neverMoreThanFourDownloadsAtOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let gauge = Counter()
        let files = ChatMediaFiles(root: root) { _, _ in
            await gauge.enter()
            try await Task.sleep(for: .milliseconds(20))
            await gauge.leave()
            return Data([1])
        }
        await files.open(userID: "me")
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 { group.addTask { _ = try await files.data(for: "p\(index)", .thumb) } }
            try await group.waitForAll()
        }
        #expect(await gauge.most == 4)
        #expect(await gauge.count == 20)
    }

    // MARK: Sensitive photos

    private final class ScriptedChecker: PhotoChecker {
        var strictness = ChatPhotoGuard.Strictness.off
        var answer = true
        var questions = 0
        func isSensitive(_ image: CGImage) async -> Bool {
            questions += 1
            return answer
        }
    }

    @Test func theCheckRunsOnlyIfItIsSwitchedOn() async throws {
        let checker = ScriptedChecker()
        let watch = ChatPhotoGuard(checker: checker)
        let image = try #require(UIImage(data: try jpeg(20, 20)))
        await watch.check(image, of: "1")
        #expect(!watch.hides("1"))
        #expect(await !watch.refusesToSend(image))
        #expect(checker.questions == 0)

        // An adult: received photos are covered, own ones are not even looked at.
        checker.strictness = .simple
        await watch.check(image, of: "1")
        #expect(watch.hides("1"))
        #expect(await !watch.refusesToSend(image))
        #expect(checker.questions == 1)
        watch.allow("1")
        #expect(!watch.hides("1"))

        // A child: own photos are checked too.
        checker.strictness = .descriptive
        #expect(await watch.refusesToSend(image))
        checker.answer = false
        #expect(await !watch.refusesToSend(image))
    }
}

actor Counter {
    private(set) var count = 0
    private(set) var most = 0
    private var inside = 0
    func add() { count += 1 }
    func enter() {
        count += 1
        inside += 1
        most = max(most, inside)
    }
    func leave() { inside -= 1 }
}
