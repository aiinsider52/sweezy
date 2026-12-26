import SwiftUI
import NaturalLanguage

/// Everyone who wrote, in three groups: nobody has answered yet, talking, booked.
struct BusinessInboxView: View {
    @EnvironmentObject private var store: BusinessModeStore
    @State private var group = 0

    private var lists: [[BusinessLead]] { [store.newLeads, store.activeLeads, store.bookedLeads] }

    var body: some View {
        BusinessPage {
            BusinessTitle(text: "bm.inbox.title".localized).padding(.top, 14).businessRise()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(["bm.inbox.new", "bm.inbox.active", "bm.inbox.booked"].enumerated()), id: \.offset) { index, key in
                        BusinessChip(title: lists[index].isEmpty ? key.localized : "\(key.localized) \(lists[index].count)", isOn: group == index) { group = index }
                    }
                }
                .padding(.horizontal, 20)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -20)
            .padding(.top, 16)
            .businessRise(1)
            if lists[group].isEmpty {
                VStack(spacing: 14) {
                    SweezyCompanionPicture(pose: .people).frame(height: 170).accessibilityHidden(true)
                    Text((store.model.leads.isEmpty ? "bm.inbox.empty.first" : group == 0 ? "bm.inbox.empty.new" : "bm.inbox.empty").localized)
                        .font(.system(size: 17))
                        .foregroundStyle(JourneyVisual.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 48)
            } else {
                VStack(spacing: 0) {
                    ForEach(lists[group]) { lead in row(lead) }
                }
                .padding(.top, 14)
                .id(group)
                .businessRise(2)
            }
        }
        .onAppear { if store.newLeads.isEmpty && !store.activeLeads.isEmpty { group = 1 } }
    }

    private func row(_ lead: BusinessLead) -> some View {
        Button { store.openLeadID = lead.id } label: {
            HStack(alignment: .top, spacing: 14) {
                BusinessGuest(name: lead.customerName, index: store.tint(of: lead), size: 48, hatSize: lead.status == "new" ? 42 : 0, bobs: false)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(lead.customerName).font(.system(size: 18, weight: .heavy)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(BusinessText.ago(lead.lastMessageAt ?? lead.updatedAt)).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText)
                    }
                    if let last = lead.lastMessage ?? (lead.notes.isEmpty ? nil : lead.notes) {
                        Text(last).font(.system(size: 17)).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Text(state(lead)).font(.system(size: 14, weight: .bold)).foregroundStyle(JourneyVisual.secondaryText).padding(.top, 5)
                }
                .foregroundStyle(JourneyVisual.primaryText)
            }
            .padding(.top, 24)
            .padding(.bottom, 16)
            .overlay(alignment: .bottom) { BusinessHairline() }
            .contentShape(Rectangle())
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("business.lead.\(lead.id)")
    }

    private func state(_ lead: BusinessLead) -> String { BusinessLeadState(lead, booking: store.booking(of: lead)).text ?? lead.subject ?? "bm.lead.question".localized }
}

/// Whose turn it is, in words.
struct BusinessLeadState {
    let text: String?

    init(_ lead: BusinessLead, booking: BusinessBooking?) {
        switch lead.status {
        case "new": text = nil
        case "booked", "completed":
            if let date = booking?.startsAt ?? lead.desiredAt {
                text = "bm.lead.booked_at".localized(with: BusinessText.slot(date))
            } else {
                text = "bm.lead.booked".localized
            }
        case "lost", "cancelled": text = "bm.lead.lost".localized
        default: text = (lead.lastMessageMine == false ? "bm.lead.your_turn" : "bm.lead.their_turn").localized
        }
    }
}

/// Answers in the language the customer writes, from the same translations the app uses.
enum BusinessReply {
    static func language(of text: String?, known: String? = nil) -> AppLanguage {
        let code: String
        if let known, !known.isEmpty {
            code = known
        } else if let text, let found = NLLanguageRecognizer.dominantLanguage(for: text) {
            code = found.rawValue
        } else {
            return .current
        }
        switch code.prefix(2) {
        case "uk", "ru": return .uk
        case "de": return .de
        case "en": return .en
        default: return .current
        }
    }

    static func text(_ key: String, in language: AppLanguage, _ arguments: CVarArg...) -> String {
        let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj")
        let format = path.flatMap(Bundle.init(path:))?.localizedString(forKey: key, value: nil, table: nil) ?? key.localized
        return String(format: format, arguments: arguments)
    }
}

// MARK: - One conversation

/// Question, free times, answer, booking: all on one screen.
struct BusinessLeadView: View {
    let leadID: String
    @EnvironmentObject private var store: BusinessModeStore
    @EnvironmentObject private var appContainer: AppContainer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var slots: [BusinessBookingSlot]?
    @State private var chosen: BusinessBookingSlot?
    @State private var draft = ""
    /// What the page wrote by itself; the owner's own words are never replaced.
    @State private var suggested = ""
    @State private var writing: Task<Void, Never>?
    @State private var isBooking = false
    @State private var justBooked = false
    @State private var confetti = 0
    @State private var chat: ChatConversation?
    @State private var editor: BusinessEditor?
    @FocusState private var isTyping: Bool

    private var chatStore: ChatStore { appContainer.chatStore }
    private var lead: BusinessLead? { store.model.leads.first { $0.id == leadID } }

    var body: some View {
        Group {
            if let lead {
                content(lead)
            } else {
                Color.clear.onAppear { dismiss() }
            }
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .interactiveSwipeBackEnabled()
    }

    private func content(_ lead: BusinessLead) -> some View {
        let service = store.service(of: lead), isBooked = ["booked", "completed"].contains(lead.status)
        return VStack(spacing: 0) {
            header(lead)
            serviceCard(lead, service: service)
            BusinessThread(
                chatStore: chatStore, lead: lead,
                footer: AnyView(threadFooter(lead, service: service, isBooked: isBooked)),
                footerID: "\(isBooked)-\(chosen?.id.timeIntervalSince1970 ?? 0)"
            )
            if lead.conversationID != nil || !isBooked {
                composer(lead, service: service, isBooked: isBooked)
            }
        }
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .overlay { ConfettiBurst(trigger: confetti).allowsHitTesting(false) }
        .task(id: leadID) { await open(lead, service: service) }
        .onDisappear {
            writing?.cancel()
            if chatStore.activeConversationID == lead.conversationID { chatStore.setActiveConversation(nil) }
        }
        .fullScreenCover(item: $chat) { ChatConversationView(conversation: $0).environmentObject(appContainer) }
        .businessEditor($editor)
    }

    private func open(_ lead: BusinessLead, service: BusinessServiceItem?) async {
        chosen = store.offers[lead.id]
        if let id = lead.conversationID {
            chatStore.setActiveConversation(id)
            _ = await chatStore.conversation(id: id)
            await chatStore.loadMessages(conversationID: id, force: true)
        }
        await loadSlots(service)
    }

    private func loadSlots(_ service: BusinessServiceItem?) async {
        slots = (try? await BusinessProAPI.freeSlots(serviceID: service?.id)) ?? slots ?? []
    }

    // MARK: Top

    private func header(_ lead: BusinessLead) -> some View {
        HStack(spacing: 12) {
            BusinessRoundButton(icon: "arrow.left", label: "common.back".localized) { dismiss() }
            BusinessGuest(name: lead.customerName, index: store.tint(of: lead), size: 44, hatSize: 0, bobs: false)
            VStack(alignment: .leading, spacing: 1) {
                Text(lead.customerName).font(.system(size: 19, weight: .black)).foregroundStyle(JourneyVisual.primaryText).lineLimit(1)
                Text(BusinessLeadState(lead, booking: store.booking(of: lead)).text ?? "bm.lead.waiting".localized(with: BusinessText.ago(lead.lastMessageAt ?? lead.createdAt)))
                    .font(.system(size: 15))
                    .foregroundStyle(JourneyVisual.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 4)
            Menu {
                if let id = lead.conversationID {
                    Button("bm.lead.full_chat".localized, systemImage: "bubble.left.and.bubble.right") {
                        Task { chat = await chatStore.conversation(id: id) }
                    }
                }
                if !["lost", "completed", "booked"].contains(lead.status) {
                    Button("bm.lead.mark_lost".localized, systemImage: "archivebox") {
                        Task { await store.setStatus("lost", of: lead); dismiss() }
                    }
                }
                if lead.status == "booked" {
                    Button("bm.booking.done".localized, systemImage: "checkmark") { Task { await store.setStatus("completed", of: lead) } }
                }
            } label: { BusinessRoundLabel(icon: "ellipsis") }
            .accessibilityLabel("bm.lead.more".localized)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder private func serviceCard(_ lead: BusinessLead, service: BusinessServiceItem?) -> some View {
        let title = lead.subject ?? service?.title
        if let title {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 17, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText).lineLimit(2)
                    if let service { Text(BusinessText.duration(service.durationMinutes)).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText) }
                }
                Spacer(minLength: 8)
                Text(BusinessText.price(service).isEmpty ? (lead.subjectPrice ?? "") : BusinessText.price(service))
                    .font(.system(size: 21, weight: .black))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.horizontal, 16)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Booking

    @ViewBuilder private func threadFooter(_ lead: BusinessLead, service: BusinessServiceItem?, isBooked: Bool) -> some View {
        if isBooked {
            if let date = store.booking(of: lead)?.startsAt ?? lead.desiredAt {
                BusinessTicket(date: date, service: store.booking(of: lead)?.serviceTitle ?? lead.subject ?? "", isFresh: justBooked)
                    .padding(.top, 18)
                if justBooked {
                    BusinessSecondaryButton(title: (store.newLeads.isEmpty ? "bm.lead.to_home" : "bm.lead.next").localized) {
                        store.tab = .today
                        store.openLeadID = nil
                    }
                    .padding(.top, 8)
                    .businessRise(6)
                    .accessibilityIdentifier("business.lead.home")
                }
            }
        } else if let chosen {
            // Loud once the time has been offered; quiet before that, for somebody who named the time themselves.
            let isOffered = store.offers[lead.id]?.id == chosen.id || lead.status != "new" || lead.conversationID == nil
            let title = "bm.lead.book".localized(with: BusinessText.slot(chosen.startsAt))
            Group {
                if isOffered {
                    BusinessPrimaryButton(title: title, icon: "calendar", isBusy: isBooking) { book(lead, slot: chosen, service: service) }
                } else {
                    BusinessSecondaryButton(title: title, icon: "calendar") { book(lead, slot: chosen, service: service) }.disabled(isBooking)
                }
            }
            .padding(.top, 8)
            .businessPop()
            .accessibilityIdentifier("business.lead.book")
        }
    }

    private func book(_ lead: BusinessLead, slot: BusinessBookingSlot, service: BusinessServiceItem?) {
        isBooking = true
        writing?.cancel()
        Task {
            if await store.book(lead, slot: slot, service: service) != nil {
                draft = ""
                store.offers[lead.id] = nil
                isTyping = false
                withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.62)) { justBooked = true }
                try? await Task.sleep(for: .milliseconds(420))
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                confetti += 1
            } else {
                chosen = nil
                await loadSlots(service)
            }
            isBooking = false
        }
    }

    // MARK: Answer

    private func composer(_ lead: BusinessLead, service: BusinessServiceItem?, isBooked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !isBooked {
                freeTimes(lead, service: service)
                if lead.conversationID != nil && draft.isEmpty { quickReplies(lead, service: service) }
            }
            if lead.conversationID != nil {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField((isBooked ? "bm.lead.write" : "bm.lead.write_or_pick").localized, text: $draft, axis: .vertical)
                        .lineLimit(1...5)
                        .focused($isTyping)
                        .font(.system(size: 17))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
                        .accessibilityIdentifier("business.lead.field")
                    let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    Button { send(lead) } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 20, weight: .black))
                            .foregroundStyle(canSend ? BusinessInk.ink : JourneyVisual.secondaryText)
                            .frame(width: 52, height: 52)
                            .background(canSend ? JourneyVisual.lime : JourneyVisual.softSurface, in: Circle())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .medium))
                    .disabled(!canSend)
                    .accessibilityLabel("bm.lead.send".localized)
                    .accessibilityIdentifier("business.lead.send")
                }
                .padding(.horizontal, 16)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 10)
        .background(JourneyVisual.pageBackground)
        .overlay(alignment: .top) { BusinessHairline() }
    }

    @ViewBuilder private func freeTimes(_ lead: BusinessLead, service: BusinessServiceItem?) -> some View {
        if let slots, !slots.isEmpty {
            // With the keyboard open the conversation needs the room more than the times do.
            if !isTyping {
                Text("bm.lead.free".localized)
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(JourneyVisual.primaryText)
                    .padding(.horizontal, 16)
                HStack(spacing: 8) {
                    ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in slotTile(slot, index: index, lead: lead, service: service) }
                }
                .padding(.horizontal, 16)
            }
        } else if slots != nil {
            BusinessRow(
                icon: "clock", swatch: JourneyCategoryPalette.teal,
                title: (store.hasHours ? "bm.lead.no_time" : "bm.lead.set_hours").localized
            ) { editor = .availability }
            .padding(.horizontal, 16)
        }
    }

    private func slotTile(_ slot: BusinessBookingSlot, index: Int, lead: BusinessLead, service: BusinessServiceItem?) -> some View {
        let isOn = chosen?.id == slot.id
        return Button {
            let earlier = chosen
            chosen = isOn ? nil : slot
            propose(chosen, insteadOf: earlier, to: lead)
        } label: {
            VStack(spacing: 1) {
                Text(BusinessText.shortWeekday(slot.startsAt)).font(.system(size: 14)).foregroundStyle(isOn ? BusinessInk.ink.opacity(0.75) : JourneyVisual.secondaryText)
                Text(BusinessText.dayNumber(slot.startsAt)).font(.system(size: 28, weight: .black)).tracking(-0.8)
                Text(BusinessText.time(slot.startsAt)).font(.system(size: 16, weight: .heavy)).monospacedDigit()
            }
            .foregroundStyle(isOn ? BusinessInk.ink : JourneyVisual.primaryText)
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .background(isOn ? JourneyVisual.lime : JourneyVisual.pageBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(isOn ? JourneyVisual.lime : JourneyVisual.softBorder, lineWidth: 2))
            .offset(y: isOn ? -4 : 0)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.6), value: isOn)
        .accessibilityLabel(BusinessText.slot(slot.startsAt))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("business.slot.\(index)")
    }

    private func quickReplies(_ lead: BusinessLead, service: BusinessServiceItem?) -> some View {
        let language = customerLanguage(lead)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !BusinessText.price(service).isEmpty {
                    BusinessChip(title: "bm.quick.price".localized, isOn: false) {
                        quick(BusinessReply.text("bm.say.price", in: language, service?.title ?? "", BusinessText.price(service)))
                    }
                }
                if let address = store.profile?.address, !address.isEmpty {
                    BusinessChip(title: "bm.quick.address".localized, isOn: false) {
                        quick(BusinessReply.text("bm.say.address", in: language, PostalAddress(line: address, town: store.profile?.city ?? "").full))
                    }
                }
                BusinessChip(title: "bm.quick.later".localized, isOn: false) { quick(BusinessReply.text("bm.say.later", in: language)) }
                // Those in the customer's own language come first.
                let ready = store.model.quickReplies.filter(\.isActive)
                ForEach(ready.filter { $0.language == language.rawValue } + ready.filter { $0.language != language.rawValue }) { reply in
                    BusinessChip(title: reply.title, isOn: false) { quick(filled(reply.body, lead: lead, service: service, language: AppLanguage(rawValue: reply.language) ?? language)) }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func customerLanguage(_ lead: BusinessLead) -> AppLanguage {
        let mine = KeychainStore.get("user_id")
        let theirs = lead.conversationID.flatMap { chatStore.messages[$0] }?.last { $0.senderID != mine && !$0.words.isEmpty }?.words
        return BusinessReply.language(of: theirs ?? lead.lastMessage, known: lead.customerLanguage)
    }

    /// The text always names the time that is lit: a wrong hour here would reach the customer.
    private func propose(_ slot: BusinessBookingSlot?, insteadOf earlier: BusinessBookingSlot?, to lead: BusinessLead) {
        guard lead.conversationID != nil else { return }
        let language = customerLanguage(lead)
        let isOwnText = !draft.isEmpty && !suggested.hasPrefix(draft)
        guard let slot else {
            if !isOwnText { clearDraft() }
            return
        }
        let time = BusinessText.slot(slot.startsAt, language: language)
        if isOwnText {
            // Words written by hand stay, only the time in them moves.
            if let earlier { draft = draft.replacingOccurrences(of: BusinessText.slot(earlier.startsAt, language: language), with: time) }
            return
        }
        let first = lead.customerName.split(separator: " ").first.map(String.init) ?? lead.customerName
        write(BusinessReply.text("bm.say.slot", in: language, first, time))
    }

    private func filled(_ text: String, lead: BusinessLead, service: BusinessServiceItem?, language: AppLanguage) -> String {
        BusinessReplyTemplate.filled(text) { word in
            switch word {
            case .client: return lead.customerName.split(separator: " ").first.map(String.init)
            case .service: return service?.title ?? lead.subject
            case .date: return (chosen ?? store.offers[lead.id]).map { BusinessText.slot($0.startsAt, language: language) }
            case .price: return BusinessText.price(service)
            }
        }
    }

    private func quick(_ text: String) {
        chosen = nil
        write(text)
    }

    private func clearDraft() {
        writing?.cancel()
        suggested = ""
        draft = ""
    }

    /// The answer types itself, quickly, so it is clear that it can still be changed.
    private func write(_ text: String) {
        writing?.cancel()
        suggested = text
        guard !reduceMotion else {
            draft = text
            return
        }
        draft = ""
        writing = Task {
            var shown = text.startIndex
            while shown < text.endIndex {
                shown = text.index(shown, offsetBy: 5, limitedBy: text.endIndex) ?? text.endIndex
                draft = String(text[..<shown])
                try? await Task.sleep(for: .milliseconds(28))
                if Task.isCancelled { return }
            }
        }
    }

    private func send(_ lead: BusinessLead) {
        guard let id = lead.conversationID else { return }
        writing?.cancel()
        // Mid-typing the whole suggestion is meant, not its first half.
        let text = !draft.isEmpty && suggested.hasPrefix(draft) ? suggested : draft
        draft = ""
        suggested = ""
        if let chosen { store.offers[lead.id] = chosen }
        Task {
            await chatStore.send(text, in: id)
            store.markAnswered(lead, with: text)
        }
    }
}

/// The messages. A view of its own, because the chat store reports every change and only this part needs them all.
struct BusinessThread: View {
    @ObservedObject var chatStore: ChatStore
    let lead: BusinessLead
    let footer: AnyView
    let footerID: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var calendar = EventCalendarService()
    @State private var desk: ChatMediaDesk

    init(chatStore: ChatStore, lead: BusinessLead, footer: AnyView, footerID: String) {
        self.chatStore = chatStore
        self.lead = lead
        self.footer = footer
        self.footerID = footerID
        _desk = State(initialValue: ChatMediaDesk(store: chatStore, conversationID: lead.conversationID ?? "", name: lead.customerName))
    }

    private var messages: [ChatMessage] { lead.conversationID.flatMap { chatStore.messages[$0] } ?? [] }
    private var isTheirTurn: Bool { lead.conversationID.map(chatStore.typingConversationIDs.contains) ?? false }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    if messages.isEmpty, let words = lead.lastMessage ?? (lead.notes.isEmpty ? nil : lead.notes) {
                        bubble(words, isMine: lead.lastMessageMine == true)
                    }
                    ForEach(ChatThread.items(messages, me: chatStore.userID)) { item in
                        switch item.kind {
                        case .day(let date): ChatDayLabel(date: date)
                        case .notice: Text("chat.deal.closed.system".localized).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText).multilineTextAlignment(.center).padding(20)
                        case .bubble(let bubble):
                            // Another time is chosen from the free hours below.
                            ChatBubble(bubble: bubble, offersOtherTime: false) { Task { await chatStore.retry(bubble.message) } } act: { act($0) }
                                .transition(.scale(scale: 0.85, anchor: bubble.isMine ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
                        case .photos(let bubbles):
                            ChatPhotosBubble(bubbles: bubbles).transition(.opacity)
                        }
                    }
                    if isTheirTurn { BusinessTypingDots().padding(.top, 10) }
                    footer.padding(.top, 10)
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
                .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.75), value: messages.count)
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: "\(messages.count)-\(isTheirTurn)-\(footerID)") {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        // What the customer has sent can be seen and heard here. The business answers with words.
        .chatMedia(desk)
    }

    private func act(_ action: ChatCardAction) {
        switch action {
        case .agree(let date):
            guard let id = lead.conversationID else { return }
            Task { await chatStore.send(ChatCard.agreed(date).text, in: id) }
        case .calendar(let date):
            Task { try? await calendar.add(title: lead.customerName, startsAt: date, location: "") }
        case .route(let address): ChatCardLink.route(to: address)
        case .call(let number): ChatCardLink.call(number)
        case .otherTime: break
        }
    }

    private func bubble(_ text: String, isMine: Bool) -> some View {
        Text(text)
            .font(.system(size: 17))
            .foregroundStyle(isMine ? BusinessInk.ink : JourneyVisual.primaryText)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                isMine ? JourneyVisual.lime : JourneyVisual.softSurface,
                in: UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: isMine ? 20 : 6, bottomTrailingRadius: isMine ? 6 : 20, topTrailingRadius: 20, style: .continuous)
            )
            .textSelection(.enabled)
            .padding(isMine ? .leading : .trailing, 58)
            .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
            .transition(.scale(scale: 0.8, anchor: isMine ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
    }
}

private struct BusinessTypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { index in
                if reduceMotion {
                    dot
                } else {
                    dot.phaseAnimator([0, 1]) { view, phase in view.offset(y: phase == 1 ? -4 : 0).opacity(phase == 1 ? 1 : 0.45) } animation: { _ in
                        .easeInOut(duration: 0.45).delay(Double(index) * 0.15)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 18)
        .background(JourneyVisual.softSurface, in: UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 6, bottomTrailingRadius: 20, topTrailingRadius: 20, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("bm.lead.typing".localized)
    }

    private var dot: some View { Circle().fill(JourneyVisual.secondaryText).frame(width: 8, height: 8) }
}

/// The booking as a ticket with a stamp.
struct BusinessTicket: View {
    let date: Date
    let service: String
    let isFresh: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isStamped = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                Text(BusinessText.dayNumber(date)).font(.system(size: 76, weight: .black)).tracking(-4.5)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(BusinessText.monthOf(date)), \(BusinessText.weekday(date))").font(.system(size: 16, weight: .bold))
                    Text(BusinessText.time(date)).font(.system(size: 30, weight: .black)).tracking(-0.9)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .frame(height: 74)
            ZStack {
                Line().stroke(BusinessInk.ink.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [7, 6])).frame(height: 2)
                HStack {
                    Circle().fill(JourneyVisual.pageBackground).frame(width: 22, height: 22).offset(x: -11)
                    Spacer()
                    Circle().fill(JourneyVisual.pageBackground).frame(width: 22, height: 22).offset(x: 11)
                }
            }
            .padding(.horizontal, -20)
            .padding(.top, 14)
            .padding(.bottom, 8)
            if !service.isEmpty { Text(service).font(.system(size: 17, weight: .heavy)).lineLimit(2) }
            Text("bm.ticket.visible".localized).font(.system(size: 15)).padding(.top, 2)
        }
        .foregroundStyle(BusinessInk.ink)
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .festiveSnow(cornerRadius: 26)
        .overlay(alignment: .topTrailing) {
            Text("bm.ticket.stamp".localized)
                .font(.system(size: 17, weight: .black))
                .textCase(.uppercase)
                .foregroundStyle(BusinessInk.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(BusinessInk.ink, lineWidth: 3))
                .rotationEffect(.degrees(isStamped ? -9 : 14))
                .scaleEffect(isStamped ? 1 : 2.6)
                .opacity(isStamped ? 1 : 0)
                .padding(.trailing, 18)
                .padding(.top, 88)
        }
        .transition(.offset(y: 60).combined(with: .opacity))
        .onAppear {
            guard isFresh && !reduceMotion else {
                isStamped = true
                return
            }
            withAnimation(.timingCurve(0.5, 0, 0.8, 0.4, duration: 0.3).delay(0.42)) { isStamped = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("bm.ticket.accessibility".localized(with: "\(BusinessText.dayAndMonth(date)), \(BusinessText.time(date))", service))
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { path in
                path.move(to: CGPoint(x: rect.minX + 14, y: rect.midY))
                path.addLine(to: CGPoint(x: rect.maxX - 14, y: rect.midY))
            }
        }
    }
}
