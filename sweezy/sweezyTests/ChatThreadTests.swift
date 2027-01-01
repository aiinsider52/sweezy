import Foundation
import Testing
@testable import sweezy

@MainActor
struct ChatThreadTests {
    private let noon = Date(timeIntervalSince1970: 1_798_110_000) // 24.12.2026, 12:00 in Zurich

    private var calendar: Calendar { ChatCard.calendar }

    private func message(_ id: String, _ sender: String, _ body: String, minutes: Double, kind: String = "text", deleted: Bool = false) -> ChatMessage {
        ChatMessage(id: id, conversationID: "c", senderID: sender, clientMessageID: "client-\(id)", kind: kind, body: body,
                    createdAt: noon.addingTimeInterval(minutes * 60), deletedAt: deleted ? noon : nil)
    }

    private func bubbles(_ messages: [ChatMessage]) -> [ChatThreadItem.Bubble] {
        ChatThread.items(messages, me: "me", calendar: calendar).compactMap { if case .bubble(let bubble) = $0.kind { bubble } else { nil } }
    }

    private func conversation(_ id: String, isSeller: Bool = false, unread: Int = 0, archived: Bool = false, name: String = "Olena", title: String = "Velo", type: String = "item") -> ChatConversation {
        ChatConversation(id: id, listingID: "l", jobID: nil, networkProfileID: nil, socialProfileID: nil, listingType: type, listingTitle: title, listingImageURL: nil,
                         listingPrice: nil, listingStatus: "approved", otherUserID: "o", otherUserName: name, isSeller: isSeller, status: "open", lastMessagePreview: "Hallo",
                         lastMessageSenderID: "o", lastMessageAt: noon, unreadCount: unread, muted: false, archived: archived, createdAt: noon)
    }

    @Test func cardsAreReadBackFromTheirWords() throws {
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 14)))
        #expect(ChatCard.time(date).text == "📅 27.12.2026, 14:00")
        for card in [ChatCard.time(date), .agreed(date), .place("Teststrasse 3, 9320 Arbon"), .phone("+41 79 123 45 67")] {
            #expect(ChatCard(card.text) == card)
            #expect(ChatCard("  \(card.text)\n") == card)
        }
    }

    @Test func ordinaryWordsStayWords() {
        for text in ["", "Hallo", "📅", "📅 morgen um drei", "📅 32.12.2026, 14:00", "📅 27.12.2026, 14:00 oder später?", "📞 später", "📞 079 123", "📍", "📍 a\nb", "✅ passt"] {
            #expect(ChatCard(text) == nil, "\(text)")
        }
    }

    @Test func messagesSentInOneGoStandTogether() {
        let all = bubbles([
            message("1", "me", "a", minutes: 0), message("2", "me", "b", minutes: 1), message("3", "me", "c", minutes: 2),
            message("4", "o", "d", minutes: 3), message("5", "o", "e", minutes: 20),
        ])
        #expect(all.map(\.startsGroup) == [true, false, false, true, true])
        #expect(all.map(\.endsGroup) == [false, false, true, true, true])
        #expect(all.map(\.isMine) == [true, true, true, false, false])
    }

    @Test func everyDayGetsItsLabelOnce() {
        let items = ChatThread.items([
            message("1", "me", "a", minutes: -24 * 60), message("2", "o", "b", minutes: -24 * 60 + 5), message("3", "o", "c", minutes: 0),
        ], me: "me", calendar: calendar)
        #expect(items.filter { if case .day = $0.kind { true } else { false } }.count == 2)
        #expect(Set(items.map(\.id)).count == items.count)
    }

    @Test func aSentMessageKeepsItsPlaceWhenTheServerAnswers() {
        let waiting = ChatMessage(id: "local-x", conversationID: "c", senderID: "me", clientMessageID: "x", body: "Hallo", createdAt: noon, deliveryState: .sending)
        let sent = ChatMessage(id: "server-1", conversationID: "c", senderID: "me", clientMessageID: "x", body: "Hallo", createdAt: noon, deliveryState: .sent)
        #expect(ChatThread.items([waiting], me: "me").last?.id == ChatThread.items([sent], me: "me").last?.id)
    }

    @Test func deletedMessagesAreGoneAndNoticesStandAlone() {
        let items = ChatThread.items([
            message("1", "me", "a", minutes: 0), message("2", "me", "b", minutes: 1, deleted: true), message("3", "o", "closed", minutes: 2, kind: "system"),
        ], me: "me", calendar: calendar)
        #expect(items.count == 3)
        #expect(items.last?.kind == .notice)
    }

    // MARK: Photos

    private func photo(_ id: String, _ sender: String, seconds: Double, caption: String? = nil, state: ChatDeliveryState = .sent, removed: Bool = false) -> ChatMessage {
        ChatMessage(id: id, conversationID: "c", senderID: sender, clientMessageID: "client-\(id)", body: "Фото", createdAt: noon.addingTimeInterval(seconds),
                    deliveryState: state, media: ChatMedia(kind: .photo, caption: caption, removed: removed))
    }

    private func grids(_ messages: [ChatMessage]) -> [Int] {
        ChatThread.items(messages, me: "me", calendar: calendar).filter { !$0.bubbles.isEmpty }.map(\.bubbles.count)
    }

    @Test func photosSentTogetherStandInOneGrid() {
        #expect(grids([photo("1", "o", seconds: 0), photo("2", "o", seconds: 20), photo("3", "o", seconds: 70, caption: "Ось")]) == [3])
        // A minute apart, another person, words in between, or a caption: a new bubble.
        #expect(grids([photo("1", "o", seconds: 0), photo("2", "o", seconds: 61)]) == [1, 1])
        #expect(grids([photo("1", "o", seconds: 0), photo("2", "me", seconds: 5)]) == [1, 1])
        #expect(grids([photo("1", "o", seconds: 0), message("w", "o", "a", minutes: 0.1), photo("2", "o", seconds: 10)]) == [1, 1, 1])
        #expect(grids([photo("1", "o", seconds: 0, caption: "Ось"), photo("2", "o", seconds: 10)]) == [1, 1])
        #expect(grids([photo("1", "o", seconds: 0, removed: true), photo("2", "o", seconds: 10), photo("3", "o", seconds: 11)]) == [1, 2])
        #expect(grids([photo("1", "me", seconds: 0, state: .failed), photo("2", "me", seconds: 10)]) == [1, 1])
        #expect(grids((0..<13).map { photo("\($0)", "o", seconds: Double($0)) }) == [10, 3])
    }

    @Test func aGridDoesNotFallApartWhileItIsSent() {
        // The first photo already has the time of the server, whose clock is two minutes ahead.
        let messages = [photo("1", "me", seconds: 120), photo("2", "me", seconds: 1, state: .sending), photo("3", "me", seconds: 2, state: .sending)]
        #expect(grids(messages.sorted(by: ChatStore.inOrder)) == [3])
        #expect(ChatThread.items(messages.sorted(by: ChatStore.inOrder), me: "me").last?.id == ChatThread.items([messages[0]], me: "me").last?.id)
    }

    @Test func anAutomaticAnswerIsABubble() {
        let items = ChatThread.items([message("1", "o", "Ми відкриті до 18:00", minutes: 0, kind: "assistant")], me: "me", calendar: calendar)
        #expect(items.last?.bubbles.first?.message.body == "Ми відкриті до 18:00")
    }

    @Test func aCaptionIsNeverACardButCanBeRisky() {
        let date = noon.addingTimeInterval(86_400)
        let tricky = photo("1", "o", seconds: 0, caption: ChatCard.time(date).text)
        #expect(bubbles([tricky])[0].card == nil)
        #expect(bubbles([photo("1", "o", seconds: 0, caption: "Зроби передоплату на картку")])[0].isRisky)
        #expect(!bubbles([photo("1", "o", seconds: 0)])[0].isRisky)
        #expect(ChatThread.nextMeeting([tricky, message("2", "me", ChatCard.agreed(date).text, minutes: 1)], now: noon) == nil)
    }

    @Test func onlyTheOtherSideCanAgree() {
        let date = noon.addingTimeInterval(86_400), other = noon.addingTimeInterval(2 * 86_400)
        let proposal = message("1", "o", ChatCard.time(date).text, minutes: 0)
        #expect(!bubbles([proposal])[0].isAgreed)
        #expect(!bubbles([proposal, message("2", "o", ChatCard.agreed(date).text, minutes: 1)])[0].isAgreed)
        #expect(!bubbles([proposal, message("2", "me", ChatCard.agreed(other).text, minutes: 1)])[0].isAgreed)
        let agreed = [proposal, message("2", "me", ChatCard.agreed(date).text, minutes: 1)]
        #expect(bubbles(agreed)[0].isAgreed)
        #expect(ChatThread.nextMeeting(agreed, now: noon) == date)
        #expect(ChatThread.nextMeeting(agreed, now: date.addingTimeInterval(60)) == nil)
        // Nobody proposed this one.
        #expect(ChatThread.nextMeeting([message("2", "me", ChatCard.agreed(date).text, minutes: 1)], now: noon) == nil)
    }

    @Test func theLastAgreementCounts() {
        let first = noon.addingTimeInterval(86_400), second = noon.addingTimeInterval(2 * 86_400)
        let messages = [
            message("1", "o", ChatCard.time(first).text, minutes: 0), message("2", "me", ChatCard.agreed(first).text, minutes: 1),
            message("3", "me", ChatCard.time(second).text, minutes: 2), message("4", "o", ChatCard.agreed(second).text, minutes: 3),
        ]
        #expect(ChatThread.nextMeeting(messages, now: noon) == second)
    }

    @Test func warnsOnlyAboutWordsOfTheOtherSide() {
        for text in ["Зроби передоплату на картку", "Скинь код із SMS", "Bitte Anzahlung vorab", "IBAN CH93 0076 2011 6238 5295 7", "DE89370400440532013000"] {
            #expect(ChatSafety.isRisky(text), "\(text)")
            #expect(bubbles([message("1", "o", text, minutes: 0)])[0].isRisky)
            #expect(!bubbles([message("1", "me", text, minutes: 0)])[0].isRisky)
        }
        for text in ["Вітаю! Ще актуально?", "Kann ich bar bezahlen?", "Bahnhofstrasse 12, 8001 Zürich", "+41 79 123 45 67"] {
            #expect(!ChatSafety.isRisky(text), "\(text)")
        }
    }

    @Test func filtersLeadSomewhere() {
        #expect(ChatFilter.useful(for: [conversation("1"), conversation("2")]).isEmpty)
        #expect(ChatFilter.useful(for: [conversation("1", unread: 2), conversation("2")]) == [.all, .unread])
        #expect(ChatFilter.useful(for: [conversation("1"), conversation("2", isSeller: true), conversation("3", archived: true)]) == [.all, .buying, .selling, .archive])
        #expect(!ChatFilter.all.keeps(conversation("3", archived: true)))
        #expect(ChatFilter.search([conversation("1", name: "Олена"), conversation("2", name: "Marco", title: "Стіл")], for: " стіл ").map(\.id) == ["2"])
    }

    @Test func everyKindOfConversationHasFirstWords() {
        for type in ["item", "service", "job", "friend", "network"] {
            for isSeller in [true, false] {
                let words = conversation("1", isSeller: isSeller, type: type).openers
                #expect(words.count == 3 && words.allSatisfy { !$0.hasPrefix("chat.") })
            }
        }
        #expect(conversation("1", name: "Sweezy user").displayName != "Sweezy user" || AppLanguage.current == .en)
    }

    @Test func linksAndEmojiAreRecognised() {
        #expect(ChatText.linked("Siehe www.example.com").runs.contains { $0.link != nil })
        #expect(ChatText.linked("Ruf an: +41 79 123 45 67").runs.contains { $0.link?.scheme == "tel" })
        #expect(!ChatText.linked("Ganz normal").runs.contains { $0.link != nil })
        #expect(ChatText.isOnlyEmoji("👍") && ChatText.isOnlyEmoji("🎄❄️") && ChatText.isOnlyEmoji("👨‍👩‍👧"))
        for text in ["", "1", "12", "ok", "👍 ok", "👍👍👍👍"] { #expect(!ChatText.isOnlyEmoji(text), "\(text)") }
    }

    /// The list may be answered by the server just before it hears that the message was read.
    @Test func anOldAnswerDoesNotLeaveTheNumberStanding() async {
        let store = ChatStore()
        for _ in 0..<2 {
            store.loadSample([conversation("a", unread: 1)], messages: ["a": [message("1", "o", "Hallo", minutes: 0)]], userID: "me")
            #expect(store.unreadCount == 1)
            await store.markLatestRead(conversationID: "a")
            #expect(store.unreadCount == 0)
            #expect(store.conversations.first?.unreadCount == 0)
        }
    }

    @Test func aConversationOpenedElsewhereJoinsTheListOnce() {
        let store = ChatStore()
        store.loadSample([conversation("a")], messages: [:], userID: "me")
        store.keep(conversation("b", unread: 2))
        store.keep(conversation("b", unread: 2))
        store.keep(conversation("a", unread: 9))
        #expect(store.conversations.map(\.id).sorted() == ["a", "b"])
        #expect(store.unreadCount == 2)
    }

    @Test func wordsNotSentWaitInTheList() async {
        let store = ChatStore()
        store.loadSample([conversation("c", unread: 3)], messages: ["c": [message("1", "o", "Hallo", minutes: 0)]], userID: "me")
        #expect(store.unreadCount == 3)
        store.setDraft("  Morgen? ", conversationID: "c")
        #expect(store.drafts["c"] == "Morgen?")
        store.setDraft(" ", conversationID: "c")
        #expect(store.drafts["c"] == nil)
        await store.send(ChatCard.place("Teststrasse 3, 9320 Arbon").text, in: "c")
        #expect(store.lastCard { if case .place = $0 { true } else { false } } == .place("Teststrasse 3, 9320 Arbon"))
        #expect(store.messages["c"]?.count == 2)
        await store.markLatestRead(conversationID: "c")
        #expect(store.unreadCount == 0)
        store.stop()
    }
}
