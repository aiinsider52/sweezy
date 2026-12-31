import Foundation

enum ChatDeliveryState: String, Codable {
    case sending
    /// Written without a connection. It goes out by itself as soon as there is one.
    case waiting
    case sent
    case delivered
    case read
    case failed
}

struct ChatConversation: Codable, Identifiable, Hashable {
    let id: String
    let listingID: String?
    let jobID: String?
    let networkProfileID: String?
    let socialProfileID: String?
    let listingType: String
    let listingTitle: String
    let listingImageURL: String?
    let listingPrice: String?
    let listingStatus: String
    let otherUserID: String
    let otherUserName: String
    let isSeller: Bool
    let status: String
    var lastMessagePreview: String?
    var lastMessageSenderID: String?
    var lastMessageAt: Date?
    var unreadCount: Int
    var muted: Bool
    var archived: Bool
    let createdAt: Date
    /// What may be attached here. `nil` from a server that does not know photos and voice messages.
    var attachments: ChatAttachments? = nil
    /// The latest message, if it is a photo or a voice message.
    var lastMedia: ChatMedia? = nil

    private enum CodingKeys: String, CodingKey {
        case id, status, muted, archived, attachments
        case lastMedia = "last_media"
        case listingID = "listing_id"
        case jobID = "job_id"
        case networkProfileID = "network_profile_id"
        case socialProfileID = "social_profile_id"
        case listingType = "listing_type"
        case listingTitle = "listing_title"
        case listingImageURL = "listing_image_url"
        case listingPrice = "listing_price"
        case listingStatus = "listing_status"
        case otherUserID = "other_user_id"
        case otherUserName = "other_user_name"
        case isSeller = "is_seller"
        case lastMessagePreview = "last_message_preview"
        case lastMessageSenderID = "last_message_sender_id"
        case lastMessageAt = "last_message_at"
        case unreadCount = "unread_count"
        case createdAt = "created_at"
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var isClosed: Bool { status == "closed" }
    var isListingUnavailable: Bool { ["removed", "sold", "completed"].contains(listingStatus) }
}

/// What this person may attach in a conversation right now.
struct ChatAttachments: Codable, Equatable {
    var photo = false
    var voice = false
    /// The other person has to answer first.
    var waitForReply = false

    private enum CodingKeys: String, CodingKey {
        case photo, voice
        case waitForReply = "wait_for_reply"
    }

    /// Photos and voice messages are switched on at the server.
    var isOn: Bool { photo || voice }
}

/// The photo or voice message that belongs to a message. The file itself is loaded separately.
struct ChatMedia: Codable, Equatable {
    enum Kind: String, Codable { case photo, voice }

    let kind: Kind
    var caption: String?
    var width: Int?
    var height: Int?
    /// The average colour, "7A6F5B". Shown until the photo is there.
    var tone: String?
    var durationMS: Int?
    /// 48 hexadecimal digits, one for each bar.
    var waveform: String?
    var playedAt: Date?
    var removed = false

    static let barCount = 48

    private enum CodingKeys: String, CodingKey {
        case kind, caption, width, height, tone, waveform, removed
        case durationMS = "duration_ms"
        case playedAt = "played_at"
    }

    /// Width divided by height, kept between 0.6 and 1.8 so that no bubble gets out of hand.
    var aspect: CGFloat {
        guard let width, let height, width > 0, height > 0 else { return 1 }
        return min(max(CGFloat(width) / CGFloat(height), 0.6), 1.8)
    }

    var seconds: Double { Double(max(durationMS ?? 0, 0)) / 1000 }

    /// 48 values from 0 to 15.
    var levels: [Int] {
        let digits = (waveform ?? "").compactMap(\.hexDigitValue)
        return digits.count == Self.barCount ? digits : Array(repeating: 1, count: Self.barCount)
    }

    /// "Photo", "Voice message 0:12", or that it was deleted, in the language of the app.
    var label: String {
        switch (kind, removed) {
        case (.photo, true): "chat.photo.removed".localized
        case (.voice, true): "chat.voice.removed".localized
        case (.photo, false): "chat.photo".localized
        case (.voice, false): "\("chat.voice".localized) \(Self.clock(seconds.rounded()))"
        }
    }

    /// For one line of text: the caption, or what it is.
    var previewText: String {
        guard !removed, let caption = caption?.trimmed, !caption.isEmpty else { return label }
        return caption
    }

    /// 0:07
    static func clock(_ seconds: Double) -> String {
        let whole = Int(max(seconds, 0))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

extension ChatMedia {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(Kind.self, forKey: .kind)
        caption = try container.decodeIfPresent(String.self, forKey: .caption)
        width = try container.decodeIfPresent(Int.self, forKey: .width)
        height = try container.decodeIfPresent(Int.self, forKey: .height)
        tone = try container.decodeIfPresent(String.self, forKey: .tone)
        durationMS = try container.decodeIfPresent(Int.self, forKey: .durationMS)
        waveform = try container.decodeIfPresent(String.self, forKey: .waveform)
        playedAt = try container.decodeIfPresent(Date.self, forKey: .playedAt)
        removed = try container.decodeIfPresent(Bool.self, forKey: .removed) ?? false
    }
}

struct ChatMessage: Codable, Identifiable, Equatable {
    let id: String
    let conversationID: String
    let senderID: String
    let clientMessageID: String
    let kind: String
    var body: String
    let createdAt: Date
    var deliveredAt: Date?
    var readAt: Date?
    let editedAt: Date?
    let deletedAt: Date?
    var deliveryState: ChatDeliveryState
    var media: ChatMedia?

    init(
        id: String,
        conversationID: String,
        senderID: String,
        clientMessageID: String,
        kind: String = "text",
        body: String,
        createdAt: Date,
        deliveredAt: Date? = nil,
        readAt: Date? = nil,
        editedAt: Date? = nil,
        deletedAt: Date? = nil,
        deliveryState: ChatDeliveryState = .sent,
        media: ChatMedia? = nil
    ) {
        self.id = id
        self.conversationID = conversationID
        self.senderID = senderID
        self.clientMessageID = clientMessageID
        self.kind = kind
        self.body = body
        self.createdAt = createdAt
        self.deliveredAt = deliveredAt
        self.readAt = readAt
        self.editedAt = editedAt
        self.deletedAt = deletedAt
        self.deliveryState = deliveryState
        self.media = media
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, body, media
        case conversationID = "conversation_id"
        case senderID = "sender_id"
        case clientMessageID = "client_message_id"
        case createdAt = "created_at"
        case deliveredAt = "delivered_at"
        case readAt = "read_at"
        case editedAt = "edited_at"
        case deletedAt = "deleted_at"
        case deliveryState = "delivery_state"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        conversationID = try container.decode(String.self, forKey: .conversationID)
        senderID = try container.decode(String.self, forKey: .senderID)
        clientMessageID = try container.decode(String.self, forKey: .clientMessageID)
        kind = try container.decode(String.self, forKey: .kind)
        body = try container.decode(String.self, forKey: .body)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        deliveredAt = try container.decodeIfPresent(Date.self, forKey: .deliveredAt)
        readAt = try container.decodeIfPresent(Date.self, forKey: .readAt)
        editedAt = try container.decodeIfPresent(Date.self, forKey: .editedAt)
        deletedAt = try container.decodeIfPresent(Date.self, forKey: .deletedAt)
        deliveryState = try container.decodeIfPresent(ChatDeliveryState.self, forKey: .deliveryState)
            ?? (readAt != nil ? .read : (deliveredAt != nil ? .delivered : .sent))
        // A kind that a later server invents must not make the whole page unreadable: then `body` is shown.
        media = (try? container.decodeIfPresent(ChatMedia.self, forKey: .media)) ?? nil
    }
}

extension ChatMessage {
    /// Only on this phone so far.
    var isUnsent: Bool { [.sending, .waiting, .failed].contains(deliveryState) }

    /// What the person wrote. With media, `body` holds words for older apps only.
    var words: String { media == nil ? body : (media?.removed == true ? "" : media?.caption ?? "") }

    /// One line for the banner and the list.
    var previewText: String { media?.previewText ?? body }

    /// A photo or voice message that is still there.
    func has(_ kind: ChatMedia.Kind) -> Bool { media?.kind == kind && media?.removed == false }
}

struct ChatConversationPage: Decodable {
    let items: [ChatConversation]
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }
}

struct ChatMessagePage: Decodable {
    let items: [ChatMessage]
    let nextCursor: String?

    private enum CodingKeys: String, CodingKey {
        case items
        case nextCursor = "next_cursor"
    }
}

struct ChatSocketEvent: Decodable {
    let type: String
    let conversationID: String?
    let message: ChatMessage?
    let messageID: String?
    let readerID: String?
    let deliveredAt: Date?
    let readAt: Date?
    let isTyping: Bool?
    let playedAt: Date?
    /// The new words of a message whose photo or voice was deleted.
    let body: String?

    private enum CodingKeys: String, CodingKey {
        case type, message, body
        case conversationID = "conversation_id"
        case messageID = "message_id"
        case readerID = "reader_id"
        case deliveredAt = "delivered_at"
        case readAt = "read_at"
        case isTyping = "is_typing"
        case playedAt = "played_at"
    }
}
