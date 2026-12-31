import Foundation

/// A message that is drawn as a card. It travels as plain text, so an older version of the app, the
/// notification and the moderators all see the same words.
enum ChatCard: Equatable {
    /// A proposed meeting.
    case time(Date)
    /// "Yes" to a proposed meeting.
    case agreed(Date)
    case place(String)
    case phone(String)

    /// Meetings happen in Switzerland, Germany or Austria, wherever the phone thinks it is.
    static let timeZone = TimeZone(identifier: "Europe/Zurich") ?? .current
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }()

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.isLenient = false
        formatter.dateFormat = "dd.MM.yyyy, HH:mm"
        return formatter
    }()

    init?(_ body: String) {
        let text = body.trimmed
        guard let mark = text.first, "📅✅📍📞".contains(mark), text.count <= 260, !text.contains("\n") else { return nil }
        let rest = String(text.dropFirst()).trimmed
        switch mark {
        case "📅":
            guard let date = Self.formatter.date(from: rest) else { return nil }
            self = .time(date)
        case "✅":
            guard let date = Self.formatter.date(from: rest) else { return nil }
            self = .agreed(date)
        case "📍":
            guard rest.count >= 3 else { return nil }
            self = .place(rest)
        default:
            guard rest.hasPrefix("+"), rest.filter(\.isASCIIDigit).count >= 7, rest.allSatisfy({ $0.isASCIIDigit || "+ ()-/".contains($0) }) else { return nil }
            self = .phone(rest)
        }
    }

    var text: String {
        switch self {
        case .time(let date): "📅 \(Self.formatter.string(from: date))"
        case .agreed(let date): "✅ \(Self.formatter.string(from: date))"
        case .place(let address): "📍 \(address)"
        case .phone(let number): "📞 \(number)"
        }
    }
}

/// One row of a conversation.
struct ChatThreadItem: Identifiable, Equatable {
    struct Bubble: Equatable {
        let message: ChatMessage
        let isMine: Bool
        /// Messages sent in one go stand close together, and only the last one has a tail.
        var startsGroup = true
        var endsGroup = true
        var card: ChatCard?
        /// The other side said yes to this time.
        var isAgreed = false
        /// Asks for money in advance, codes or documents.
        var isRisky = false
    }

    enum Kind: Equatable {
        case day(Date)
        case notice
        case bubble(Bubble)
        /// Two to ten photos in a row, shown as a grid.
        case photos([Bubble])
    }

    let id: String
    let kind: Kind

    var bubbles: [Bubble] {
        switch kind {
        case .bubble(let bubble): [bubble]
        case .photos(let bubbles): bubbles
        case .day, .notice: []
        }
    }
}

enum ChatThread {
    /// A pause longer than this starts a new group.
    static let groupGap: TimeInterval = 5 * 60
    /// Photos that were chosen together arrive within this time of each other.
    static let photoGap: TimeInterval = 60
    static let photosInGrid = 10

    static func items(_ messages: [ChatMessage], me: String, calendar: Calendar = .current) -> [ChatThreadItem] {
        let visible = messages.filter { $0.deletedAt == nil }
        let cards = visible.map { $0.isNotice || $0.media != nil ? nil : ChatCard($0.body) }
        var items: [ChatThreadItem] = []
        items.reserveCapacity(visible.count + 8)

        var labelledDay = Date.distantPast
        for (index, message) in visible.enumerated() {
            let earlier = index > 0 ? visible[index - 1] : nil
            let later = index + 1 < visible.count ? visible[index + 1] : nil
            // A text that waits since yesterday stands below the messages of today. It does not get a second "yesterday".
            let day = calendar.startOfDay(for: message.createdAt)
            if day > labelledDay {
                labelledDay = day
                items.append(ChatThreadItem(id: "day-\(Int(day.timeIntervalSince1970))", kind: .day(message.createdAt)))
            }
            // The same id before and after the server has answered, so a sent message does not jump.
            let id = "\(message.senderID):\(message.clientMessageID)"
            guard !message.isNotice else {
                items.append(ChatThreadItem(id: id, kind: .notice))
                continue
            }
            var isAgreed = false
            if case .time(let date) = cards[index] {
                isAgreed = visible.indices.dropFirst(index + 1).contains { cards[$0] == .agreed(date) && visible[$0].senderID != message.senderID }
            }
            let isMine = message.senderID == me
            items.append(ChatThreadItem(id: id, kind: .bubble(.init(
                message: message,
                isMine: isMine,
                startsGroup: !belongTogether(earlier, message, calendar),
                endsGroup: !belongTogether(message, later, calendar),
                card: cards[index],
                isAgreed: isAgreed,
                isRisky: !isMine && ChatSafety.isRisky(message.words)
            ))))
        }
        return grouped(items)
    }

    /// Puts photos that were sent together into one grid.
    private static func grouped(_ items: [ChatThreadItem]) -> [ChatThreadItem] {
        var result: [ChatThreadItem] = []
        result.reserveCapacity(items.count)
        for item in items {
            guard case .bubble(let bubble) = item.kind, let last = result.last else {
                result.append(item)
                continue
            }
            let before: [ChatThreadItem.Bubble]
            switch last.kind {
            case .bubble(let single): before = [single]
            case .photos(let several): before = several
            default: before = []
            }
            guard let previous = before.last, before.count < photosInGrid, standInOneGrid(previous.message, bubble.message) else {
                result.append(item)
                continue
            }
            // The id of the first photo stays the id of the grid.
            result[result.count - 1] = ChatThreadItem(id: last.id, kind: .photos(before + [bubble]))
        }
        return result
    }

    private static func standInOneGrid(_ first: ChatMessage, _ second: ChatMessage) -> Bool {
        guard first.senderID == second.senderID, first.has(.photo), second.has(.photo), first.words.isEmpty,
              first.deliveryState != .failed, second.deliveryState != .failed else { return false }
        // While one of them is on its way, the clocks of the phone and the server stand next to each other.
        if first.deliveryState == .sending || second.deliveryState == .sending { return true }
        return second.createdAt.timeIntervalSince(first.createdAt) <= photoGap
    }

    private static func belongTogether(_ first: ChatMessage?, _ second: ChatMessage?, _ calendar: Calendar) -> Bool {
        guard let first, let second, first.senderID == second.senderID, !first.isNotice, !second.isNotice else { return false }
        return second.createdAt.timeIntervalSince(first.createdAt) < groupGap && calendar.isDate(first.createdAt, inSameDayAs: second.createdAt)
    }

    /// The meeting both sides agreed on last, as long as it is still ahead.
    static func nextMeeting(_ messages: [ChatMessage], now: Date = Date()) -> Date? {
        let visible = messages.filter { $0.deletedAt == nil && !$0.isNotice && $0.media == nil }
        for (index, message) in visible.enumerated().reversed() {
            guard case .agreed(let date) = ChatCard(message.body) else { continue }
            let wasProposed = visible[..<index].contains { $0.senderID != message.senderID && ChatCard($0.body) == .time(date) }
            if wasProposed { return date > now ? date : nil }
        }
        return nil
    }
}

extension ChatMessage {
    /// Written by the server, about the conversation. Automatic answers are ordinary bubbles.
    var isNotice: Bool { kind == "system" }
}

/// Words that turn up when somebody is about to be cheated.
enum ChatSafety {
    private static let words = [
        "передоплат", "предоплат", "завдаток", "задаток", "vorauskasse", "vorauszahlung", "anzahlung", "prepayment", "advance payment",
        "western union", "moneygram", "bitcoin", "usdt", "paysafecard",
        "код із смс", "код з смс", "код из смс", "код із sms", "код з sms", "код из sms", "sms-code", "sms code",
        "cvv", "cvc", "фото паспорт", "копію паспорт", "копию паспорт", "фото картк", "фото карт", "foto vom ausweis", "номер картк", "номер карт",
    ]

    static func isRisky(_ text: String) -> Bool {
        let lower = text.lowercased()
        if words.contains(where: lower.contains) { return true }
        // An account number: CH93 0076 2011 6238 5295 7
        return text.range(of: #"\b[A-Z]{2}\d{2}(?:\s?[A-Z0-9]{4}){3,7}(?:\s?[A-Z0-9]{1,3})?\b"#, options: .regularExpression) != nil
    }
}

/// Which of the conversations the list shows.
enum ChatFilter: String, CaseIterable, Identifiable {
    case all, unread, buying, selling, archive
    var id: String { rawValue }

    func keeps(_ conversation: ChatConversation) -> Bool {
        switch self {
        case .all: !conversation.archived
        case .unread: !conversation.archived && conversation.unreadCount > 0
        case .buying: !conversation.archived && !conversation.isSeller
        case .selling: !conversation.archived && conversation.isSeller
        case .archive: conversation.archived
        }
    }

    /// Only filters that lead somewhere; with one kind of conversation there is nothing to choose.
    static func useful(for conversations: [ChatConversation]) -> [ChatFilter] {
        let active = conversations.filter { !$0.archived }
        var filters: [ChatFilter] = []
        if active.contains(where: { $0.unreadCount > 0 }), active.contains(where: { $0.unreadCount == 0 }) { filters.append(.unread) }
        if active.contains(where: \.isSeller), active.contains(where: { !$0.isSeller }) { filters += [.buying, .selling] }
        if conversations.contains(where: \.archived) { filters.append(.archive) }
        return filters.isEmpty ? [] : [.all] + filters
    }

    static func search(_ conversations: [ChatConversation], for text: String) -> [ChatConversation] {
        let text = text.trimmed
        guard !text.isEmpty else { return conversations }
        return conversations.filter { conversation in
            [conversation.displayName, conversation.listingTitle, conversation.lastMedia?.previewText ?? conversation.lastMessagePreview ?? ""].contains { $0.localizedStandardContains(text) }
        }
    }
}

extension ChatConversation {
    /// People without a public profile come from the server as "Sweezy user".
    var displayName: String { otherUserName == "Sweezy user" ? "chat.user.unnamed".localized : otherUserName }

    /// Who the other person is in this conversation.
    var otherRole: String? {
        switch listingType {
        case "item": (isSeller ? "chat.role.buyer" : "chat.role.seller").localized
        case "service": (isSeller ? "chat.role.client" : "chat.role.provider").localized
        case "job": (isSeller ? "chat.role.candidate" : "chat.role.employer").localized
        default: nil
        }
    }

    /// First words that fit the situation.
    var openers: [String] {
        let kind = ["item", "service", "job"].contains(listingType) ? listingType : "other"
        let side = kind == "other" ? "" : (isSeller ? ".seller" : ".buyer")
        return (1...3).map { "chat.start.\(kind)\(side).\($0)".localized }
    }
}
