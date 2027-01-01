#if DEBUG
import SwiftUI

/// Conversations for UI tests and pictures (`UITESTS=1`). The people are invented and nothing leaves the phone.
struct ChatUITestHost: View {
    enum Screen: String {
        case inbox, empty, thread, new, long, market, business
        /// Photos and voice messages, hidden photos, not answered yet, the list, and the inbox of a business.
        case media, covered, waiting
        case mediaInbox = "media-inbox", mediaBusiness = "media-business"
        /// The two steps for children, for a photo they received and for one of their own.
        case guardReceived = "guard-received", guardOwn = "guard-own"

        var hasMedia: Bool { [.media, .covered, .waiting, .mediaInbox, .mediaBusiness].contains(self) }
    }

    let screen: Screen
    @EnvironmentObject private var appContainer: AppContainer
    @State private var isReady = false

    static var requested: Screen? {
        let process = ProcessInfo.processInfo
        guard process.environment["UITESTS"] == "1" else { return nil }
        return process.arguments.first { $0.hasPrefix("--ui-test-chat-") }.flatMap { Screen(rawValue: String($0.dropFirst("--ui-test-chat-".count))) }
    }

    var body: some View {
        ZStack {
            JourneyVisual.pageBackground.ignoresSafeArea()
            if isReady {
                switch screen {
                case .inbox, .empty: ChatInboxView()
                case .thread: ChatConversationView(conversation: ChatSamples.conversations[0])
                case .new: ChatConversationView(conversation: ChatSamples.conversations[3])
                case .long: ChatConversationView(conversation: ChatSamples.conversations[4])
                case .market: JourneyMarketplaceView()
                case .media: ChatConversationView(conversation: ChatSamples.mediaConversation)
                case .covered: ChatConversationView(conversation: ChatSamples.friendConversation)
                case .waiting: ChatConversationView(conversation: ChatSamples.waitingConversation)
                case .mediaInbox: ChatInboxView()
                case .guardReceived: ChatGuardView(purpose: .received)
                case .guardOwn: ChatGuardView(purpose: .own)
                case .business, .mediaBusiness:
                    BusinessThread(
                        chatStore: appContainer.chatStore, lead: ChatSamples.lead,
                        footer: AnyView(BusinessTicket(date: ChatSamples.meeting(inDays: 3, hour: 14), service: "Стрижка", clientSeesIt: true, isFresh: false).padding(.top, 18)), footerID: "sample"
                    )
                }
            }
        }
        .task {
            let store = appContainer.chatStore
            if screen.hasMedia {
                let friend = screen == .waiting ? ChatSamples.waitingConversation : ChatSamples.friendConversation
                store.loadSample(
                    [ChatSamples.mediaConversation, friend] + ChatSamples.conversations.dropFirst(),
                    messages: ["c1": ChatSamples.mediaMessages, "c8": screen == .waiting ? [ChatSamples.friendMessages[0]] : ChatSamples.friendMessages], userID: ChatSamples.me
                )
                return isReady = true
            }
            // The new one comes from outside: the list does not know it yet.
            let known = ChatSamples.conversations.filter { screen != .new || $0.id != "c4" }
            store.loadSample(screen == .empty ? [] : known, messages: screen == .empty ? [:] : ChatSamples.messages, userID: ChatSamples.me)
            isReady = true
            guard screen == .thread else { return }
            // Somebody answers while nobody touches the screen.
            let id = ChatSamples.conversations[0].id
            try? await Task.sleep(for: .seconds(4))
            store.typeSample(true, in: id)
            try? await Task.sleep(for: .seconds(3))
            store.typeSample(false, in: id)
            store.receiveSample(ChatSamples.message("a9", in: id, from: "u-olena", "Чекатиму біля входу", minutesAgo: 0))
        }
    }
}

enum ChatSamples {
    static let me = "u-me"

    static let lead = BusinessLead(
        id: "lead-1", businessUserID: me, conversationID: "c1", customerUserID: "u-olena", customerName: "Олена Коваль",
        status: "booked", source: "chat", notes: "", createdAt: Date(), updatedAt: Date()
    )

    static func meeting(inDays days: Int, hour: Int) -> Date {
        let day = ChatCard.calendar.date(byAdding: .day, value: days, to: Date()) ?? Date()
        return ChatCard.calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
    }

    static func message(_ id: String, in conversation: String, from sender: String, _ body: String, minutesAgo: Double, state: ChatDeliveryState = .read) -> ChatMessage {
        ChatMessage(id: id, conversationID: conversation, senderID: sender, clientMessageID: "client-\(id)", body: body, createdAt: Date().addingTimeInterval(-minutesAgo * 60), deliveryState: state)
    }

    static let conversations: [ChatConversation] = [
        conversation("c1", type: "item", title: "Дитячий велосипед 16 дюймів", price: "60 CHF", person: ("u-olena", "Олена Коваль"), isSeller: false, last: "Чудово, тоді до суботи", mine: false, minutesAgo: 6, unread: 2),
        conversation("c2", type: "service", title: "Стрижка вдома", price: "45 CHF", person: ("u-marco", "Marco Beispiel"), isSeller: true, last: "📅 28.12.2026, 11:30", mine: false, minutesAgo: 58, unread: 1),
        conversation("c3", type: "item", title: "Письмовий стіл", price: "Безкоштовно", person: ("u-iryna", "Ірина"), isSeller: true, last: "Так, можна забрати сьогодні після шостої", mine: true, minutesAgo: 26 * 60, unread: 0),
        conversation("c4", type: "service", title: "Переклад документів", price: "Від 30 CHF", person: ("u-petro", "Петро Зразок"), isSeller: false, last: nil, mine: false, minutesAgo: 60 * 50, unread: 0),
        conversation("c5", type: "job", title: "Помічник на кухню та в залі, вечірні зміни", price: nil, person: ("u-cafe", "Café Muster am Bahnhof Winterthur"), isSeller: false, last: "Дякуємо, зателефонуємо завтра", mine: false, minutesAgo: 60 * 24 * 9, unread: 0, muted: true),
        conversation("c6", type: "item", title: "Зимова куртка", price: "25 CHF", person: ("u-anna", "Анна"), isSeller: false, last: "Вже продано, вибачте", mine: false, minutesAgo: 60 * 24 * 20, unread: 0, archived: true),
    ]

    static let messages: [String: [ChatMessage]] = {
        let id = "c1", olena = "u-olena"
        let saturday = meeting(inDays: 3, hour: 14)
        // A long one, to see that it opens and scrolls at once.
        let long = (0..<200).map { index in
            message("l\(index)", in: "c2", from: index % 3 == 0 ? me : "u-marco", "Nachricht \(index + 1). " + String(repeating: "Noch ein paar Worte dazu. ", count: index % 5), minutesAgo: Double(200 - index) * 9 + 58)
        }
        return ["c2": long + [message("l200", in: "c2", from: "u-marco", ChatCard.time(meeting(inDays: 4, hour: 11)).text, minutesAgo: 58)], id: [
            message("a1", in: id, from: me, "Вітаю! Велосипед ще актуальний?", minutesAgo: 60 * 26),
            message("a2", in: id, from: olena, "Так 🙂", minutesAgo: 60 * 25),
            message("a3", in: id, from: olena, "Він майже новий, донька їздила одне літо. Фото й розміри тут: www.example.com/bike", minutesAgo: 60 * 25 - 1),
            message("b1", in: id, from: me, ChatCard.time(saturday).text, minutesAgo: 40),
            message("b2", in: id, from: olena, ChatCard.agreed(saturday).text, minutesAgo: 34),
            message("b3", in: id, from: olena, ChatCard.place("Bahnhofstrasse 1, 9320 Arbon").text, minutesAgo: 33),
            message("b4", in: id, from: me, "Дякую! Чи можна оплатити готівкою?", minutesAgo: 20),
            message("b5", in: id, from: olena, "Так. Або зроби передоплату на картку, щоб я точно притримала", minutesAgo: 8),
            message("b6", in: id, from: me, "👍", minutesAgo: 7, state: .delivered),
            message("b7", in: id, from: olena, "Чудово, тоді до суботи", minutesAgo: 6),
        ]]
    }()

    private static func conversation(
        _ id: String, type: String, title: String, price: String?, person: (id: String, name: String), isSeller: Bool,
        last: String?, mine: Bool, minutesAgo: Double, unread: Int, muted: Bool = false, archived: Bool = false
    ) -> ChatConversation {
        let date = Date().addingTimeInterval(-minutesAgo * 60)
        return ChatConversation(
            id: id, listingID: type == "job" ? nil : "listing-\(id)", jobID: type == "job" ? "job-\(id)" : nil, networkProfileID: nil, socialProfileID: nil,
            listingType: type, listingTitle: title, listingImageURL: nil, listingPrice: price, listingStatus: "approved",
            otherUserID: person.id, otherUserName: person.name, isSeller: isSeller, status: "open",
            lastMessagePreview: last, lastMessageSenderID: last == nil ? nil : (mine ? me : person.id), lastMessageAt: last == nil ? nil : date,
            unreadCount: unread, muted: muted, archived: archived, createdAt: date
        )
    }
}
#endif
