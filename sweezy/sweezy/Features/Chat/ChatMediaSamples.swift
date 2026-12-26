#if DEBUG
import AVFoundation
import os
import UIKit

/// Invented photos and sounds for UI tests and pictures. Neither a microphone nor a server is touched.
extension ChatSamples {
    /// The pictures of the sample messages, by message.
    private static let pictures: [String: String] = [
        "m2": "journey-place-housing", "m4": "cityhub-zurich-lake", "m5": "cityhub-zurich-limmat", "m6": "swiss-discovery-oeschinen-2",
        "n2": "swiss-discovery-oeschinen-2", "n3": "cityhub-zurich-lake", "n4": "swiss-discovery-lucerne"
    ]

    /// The bicycle with a photo, a grid and voice messages.
    static let mediaConversation = with(ChatAttachments(photo: true, voice: true), conversations[0], last: voiceMedia(12_000, played: false))
    /// Somebody from the friends page who sends photos.
    static let friendConversation: ChatConversation = {
        let date = Date().addingTimeInterval(-300)
        return with(ChatAttachments(photo: true, voice: true), ChatConversation(
            id: "c8", listingID: nil, jobID: nil, networkProfileID: nil, socialProfileID: "social-1", listingType: "friend", listingTitle: "Друзі", listingImageURL: nil,
            listingPrice: nil, listingStatus: "approved", otherUserID: "u-maria", otherUserName: "Марія", isSeller: false, status: "open", lastMessagePreview: "Фото",
            lastMessageSenderID: "u-maria", lastMessageAt: date, unreadCount: 1, muted: false, archived: false, createdAt: date
        ), last: ChatMedia(kind: .photo))
    }()
    /// The other person has not answered yet.
    static let waitingConversation: ChatConversation = {
        var conversation = friendConversation
        conversation.attachments = ChatAttachments(photo: true, voice: true, waitForReply: true)
        return conversation
    }()

    static let mediaMessages: [ChatMessage] = {
        let id = "c1", olena = "u-olena"
        return [
            message("m1", in: id, from: me, "Вітаю! Можна побачити, де стоїть велосипед?", minutesAgo: 62),
            media("m2", in: id, from: olena, ChatMedia(kind: .photo, caption: "Стоїть унизу в під'їзді, зліва", width: 1200, height: 900, tone: "B49A6E"), minutesAgo: 58),
            message("m3", in: id, from: me, "Дякую! А ось де ми катаємось", minutesAgo: 50),
            media("m4", in: id, from: me, ChatMedia(kind: .photo, width: 583, height: 800, tone: "4B7FA8"), minutesAgo: 49.6),
            media("m5", in: id, from: me, ChatMedia(kind: .photo, width: 600, height: 800, tone: "3F86B8"), minutesAgo: 49.4),
            media("m6", in: id, from: me, ChatMedia(kind: .photo, width: 1122, height: 1402, tone: "3E6E6C"), minutesAgo: 49.2),
            media("m7", in: id, from: me, voiceMedia(8_400, played: true), minutesAgo: 30),
            media("m8", in: id, from: olena, voiceMedia(41_000, played: false), minutesAgo: 9),
            media("m9", in: id, from: olena, voiceMedia(12_000, played: false), minutesAgo: 6),
        ]
    }()

    static let friendMessages: [ChatMessage] = {
        let id = "c8", maria = "u-maria"
        var removed = ChatMedia(kind: .photo)
        removed.removed = true
        return [
            message("n1", in: id, from: me, "Привіт! Як минула прогулянка?", minutesAgo: 30),
            media("n0", in: id, from: maria, removed, minutesAgo: 20),
            media("n2", in: id, from: maria, ChatMedia(kind: .photo, caption: "Неймовірне озеро!", width: 1122, height: 1402, tone: "3E6E6C"), minutesAgo: 12),
            media("n3", in: id, from: maria, ChatMedia(kind: .photo, width: 583, height: 800, tone: "4B7FA8"), minutesAgo: 5.2),
            media("n4", in: id, from: maria, ChatMedia(kind: .photo, width: 591, height: 887, tone: "8C7762"), minutesAgo: 5),
        ]
    }()

    private static func with(_ attachments: ChatAttachments, _ conversation: ChatConversation, last: ChatMedia) -> ChatConversation {
        var conversation = conversation
        conversation.attachments = attachments
        conversation.lastMedia = last
        return conversation
    }

    private static func media(_ id: String, in conversation: String, from sender: String, _ media: ChatMedia, minutesAgo: Double) -> ChatMessage {
        ChatMessage(id: id, conversationID: conversation, senderID: sender, clientMessageID: "client-\(id)", body: media.label, createdAt: Date().addingTimeInterval(-minutesAgo * 60), deliveryState: .read, media: media)
    }

    private static func voiceMedia(_ milliseconds: Int, played: Bool) -> ChatMedia {
        // The ups and downs of a few sentences.
        let levels = (0..<ChatMedia.barCount).map { index in
            let wave = abs(sin(Double(index) * 0.55)) * 9 + abs(sin(Double(index + milliseconds / 1000) * 1.7)) * 5
            return index % 13 == 12 ? 1 : Int(wave) + 1
        }
        return ChatMedia(kind: .voice, durationMS: milliseconds, waveform: levels.map { String(min($0, 15), radix: 16) }.joined(), playedAt: played ? Date() : nil)
    }

    // MARK: Stand-ins

    static func photo(_ message: ChatMessage, maxPixel: Int) async throws -> UIImage {
        try? await Task.sleep(for: .milliseconds(120))
        guard let image = pictures[message.id].flatMap({ UIImage(named: $0) }) ?? sentPhotos.withLock({ $0[message.id] }).flatMap(UIImage.init) else { throw ChatMediaError.unavailable }
        let scale = min(1, CGFloat(maxPixel) / max(image.size.width, image.size.height))
        return await image.byPreparingThumbnail(ofSize: CGSize(width: image.size.width * scale, height: image.size.height * scale)) ?? image
    }

    /// Instead of the picker of iOS, which a test cannot rely on.
    static func pickedPhotos() -> [() async throws -> URL?] {
        ["marketplace-service-moving", "journey-place-housing", "swiss-discovery-lucerne"].map { name in
            {
                guard let data = UIImage(named: name)?.jpegData(compressionQuality: 0.9) else { return nil }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("sample-\(UUID().uuidString).jpg")
                try data.write(to: file)
                return file
            }
        }
    }

    private static let sentPhotos = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])

    /// Takes a moment, as a phone network does, and says that everything arrived.
    static let server = ChatOutbox.Server(
        send: { item, file, progress in
            for step in 1...10 {
                try await Task.sleep(for: .milliseconds(110))
                progress(Double(step) / 10)
            }
            if item.media.kind == .photo { sentPhotos.withLock { $0["sent-\(item.id)"] = file } }
            return ChatMessage(id: "sent-\(item.id)", conversationID: item.conversationID, senderID: me, clientMessageID: item.id, body: item.media.label, createdAt: item.createdAt, deliveryState: .delivered, media: item.media)
        },
        takeBack: { _ in false }
    )

    static func sound(seconds: Double) -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sound-\(UUID().uuidString).aac")
        defer { try? FileManager.default.removeItem(at: file) }
        try? writeHum(seconds: seconds, to: file)
        return (try? Data(contentsOf: file)) ?? Data()
    }

    /// A quiet hum with pauses, as AAC like a real recording.
    static func writeHum(seconds: Double, to file: URL) throws {
        let recording = try AVAudioFile(forWriting: file, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: VoiceFile.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
            AVAudioFileTypeKey: kAudioFileAAC_ADTSType
        ])
        let block: AVAudioFrameCount = 24_000
        guard let buffer = AVAudioPCMBuffer(pcmFormat: recording.processingFormat, frameCapacity: block), let samples = buffer.floatChannelData?[0] else { throw VoiceFile.Failure.unreadable }
        var position = 0
        let total = Int(seconds * VoiceFile.rate)
        while position < total {
            let count = min(Int(block), total - position)
            for index in 0..<count {
                let time = Double(position + index) / VoiceFile.rate
                samples[index] = Float(sin(time * 2 * .pi * 196) * 0.12 * abs(sin(time * 2.4)))
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try recording.write(from: buffer)
            position += count
        }
    }

    /// Records a hum. Its clock is the real one.
    @MainActor
    final class Microphone: VoiceMicrophone {
        var isAllowed: Bool? = true
        var onInterruption: (() -> Void)?
        private var file: URL?
        private var start = Date()
        private var length: Double = 0

        func askForAccess() async -> Bool { true }

        func start(writingTo file: URL) throws {
            self.file = file
            start = Date()
        }

        var seconds: Double { file == nil ? length : Date().timeIntervalSince(start) }
        var decibels: Float { Float(-34 + 24 * abs(sin(seconds * 5.1)) + 6 * sin(seconds * 17)) }

        func stop() {
            guard let file else { return }
            length = seconds
            self.file = nil
            try? ChatSamples.writeHum(seconds: length, to: file)
        }
    }
}
#endif
