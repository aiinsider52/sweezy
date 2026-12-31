import PhotosUI
import SwiftUI

/// One conversation. The page takes the store from the app and watches it itself: `AppContainer` does not pass
/// its changes on, and without that a new message would wait for the next touch.
struct ChatConversationView: View {
    let conversation: ChatConversation
    /// Opened from the listing itself: a tap on it goes back instead of stacking the same page again.
    var isListingBehind = false
    @EnvironmentObject private var appContainer: AppContainer

    var body: some View {
        ChatPage(store: appContainer.chatStore, conversation: conversation, isListingBehind: isListingBehind)
    }
}

struct ChatPage: View {
    @ObservedObject var store: ChatStore
    let conversation: ChatConversation
    var isListingBehind = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var appContainer: AppContainer
    @State private var draft = ChatDraft()
    @State private var tool: ChatTool?
    @State private var typingTask: Task<Void, Never>?
    @State private var draftTask: Task<Void, Never>?
    @State private var isCutOff = false
    @State private var isLoadingAgain = false
    @State private var desk: ChatMediaDesk
    @State private var hold: VoiceHold
    @State private var isPicking = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var isCameraOpen = false
    @State private var batch: ChatPhotoBatch?
    /// Refused by iOS: "voice" or "camera".
    @State private var refused: String?
    @State private var other: ChatConversation?
    @State private var isBlocking = false
    @State private var isReviewing = false
    @State private var isShowingProfile = false
    @State private var isShowingListing = false
    @State private var link: URL?
    @StateObject private var calendar = EventCalendarService()

    init(store: ChatStore, conversation: ChatConversation, isListingBehind: Bool = false) {
        self.store = store
        self.conversation = conversation
        self.isListingBehind = isListingBehind
        _desk = State(initialValue: ChatMediaDesk(store: store, conversationID: conversation.id, name: conversation.displayName))
        _hold = State(initialValue: VoiceHold(recorder: .shared, conversationID: conversation.id))
    }

    private var current: ChatConversation { store.conversations.first { $0.id == conversation.id } ?? conversation }
    private var messages: [ChatMessage] { store.messages[conversation.id] ?? [] }
    private var isTyping: Bool { store.typingConversationIDs.contains(conversation.id) }
    private var isNew: Bool { !messages.contains { !$0.isNotice } && current.lastMessageAt == nil }
    private var composerMedia: ChatComposerMedia? {
        guard let attachments = current.attachments, attachments.isOn else { return nil }
        return ChatComposerMedia(attachments: attachments, hold: hold, sendTake: sendTake)
    }

    var body: some View {
        VStack(spacing: 0) {
            head
            ChatPlayerBar(hiddenIn: conversation.id) { id in other = store.conversations.first { $0.id == id } }
            if isCutOff, !messages.isEmpty { offlineNote }
            if messages.isEmpty, current.lastMessageAt != nil, store.unloadedConversationIDs.contains(conversation.id) {
                notLoaded
            } else if isNew {
                ChatGreeting(conversation: current) { draft.suggest($0) }
            } else {
                ChatThreadView(store: store, conversationID: conversation.id, me: store.userID, desk: desk, act: act)
            }
            if current.isClosed {
                closedBar
            } else {
                replies
                ChatComposer(draft: draft, media: composerMedia, openTool: open, typing: typingChanged, send: send)
            }
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .overlay(alignment: .top) { FestiveStatusGarland() }
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "http" || url.scheme == "https" else { return .systemAction }
            link = url
            return .handled
        })
        .task {
            store.keep(conversation)
            hold.onOutcome = { outcome in
                switch outcome {
                case .take(let take): send(take)
                case .denied: refused = "voice"
                }
            }
            store.setActiveConversation(conversation.id)
            if draft.text.isEmpty { draft.text = store.drafts[conversation.id] ?? "" }
            if await !store.loadMessages(conversationID: conversation.id, force: true) { return dismiss() }
            // Right after the start of the app the saved words are read only now.
            if draft.text.isEmpty { draft.text = store.drafts[conversation.id] ?? "" }
        }
        .onChange(of: messages.count) { Task { await store.markLatestRead(conversationID: conversation.id) } }
        .modifier(ChatConnectionWatch(isCutOff: store.isCutOff(conversation.id), isShown: $isCutOff, leave: keepDraft))
        .onDisappear {
            typingTask?.cancel()
            store.setTyping(false, conversationID: conversation.id)
            keepDraft()
            // A recording waits in the composer. A voice message of the other person plays on.
            VoiceRecorder.shared.leave(conversation.id)
            if VoicePlayer.shared.track?.isTake == true { VoicePlayer.shared.stop() }
            if store.activeConversationID == conversation.id { store.setActiveConversation(nil) }
        }
        .sheet(item: $tool) { tool in
            ChatToolSheet(tool: tool, store: store) { say($0.text) }
        }
        .sheet(isPresented: $isReviewing) {
            ChatReviewSheet(store: store, conversationID: conversation.id).presentationDetents([.height(430)])
        }
        .fullScreenCover(isPresented: $isShowingProfile) {
            PublicProfileView(userID: current.otherUserID, listingID: current.listingID, conversationID: current.id)
                .environmentObject(appContainer)
        }
        .fullScreenCover(isPresented: $isShowingListing) {
            if let id = current.listingID { ListingDetailView(listingId: id) }
        }
        .onChange(of: current.isClosed) { _, isClosed in
            // The composer is gone, and nothing can be sent any more.
            if isClosed { VoiceRecorder.shared.discard(in: conversation.id) }
        }
        .chatMedia(desk)
        .photosPicker(isPresented: $isPicking, selection: $picked, maxSelectionCount: ChatPhotoBatch.limit, matching: .images, preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            prepare { await $0.add(items) }
        }
        .fullScreenCover(isPresented: $isCameraOpen) {
            ChatCamera { image in
                isCameraOpen = false
                if let image { prepare { await $0.add(camera: image) } }
            }
            .ignoresSafeArea()
        }
        .fullScreenCover(item: $batch) { batch in
            ChatPhotoSheet(batch: batch, isFirst: !messages.contains { $0.senderID == store.userID && $0.media?.kind == .photo }) {
                batch.send(with: store.outbox, to: conversation.id)
            }
        }
        .fullScreenCover(item: $other) { ChatConversationView(conversation: $0) }
        .alert("chat.\(refused ?? "voice").denied.title".localized, isPresented: isPresented($refused)) {
            Button("map.open_settings".localized) {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("common.cancel".localized, role: .cancel) {}
        } message: {
            Text("chat.\(refused ?? "voice").denied.body".localized)
        }
        .confirmationDialog("chat.block.title".localized, isPresented: $isBlocking, titleVisibility: .visible) {
            Button("chat.action.block".localized, role: .destructive) { block() }
            Button("common.cancel".localized, role: .cancel) {}
        } message: {
            Text("chat.block.body".localized)
        }
        .alert("chat.link.title".localized, isPresented: isPresented($link), presenting: link) { url in
            Button("chat.link.open".localized) { UIApplication.shared.open(url) }
            Button("common.cancel".localized, role: .cancel) {}
        } message: { url in
            Text("chat.link.body".localized(with: url.host() ?? url.absoluteString))
        }
        .interactiveSwipeBackEnabled()
    }

    // MARK: Head

    private var head: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { dismiss() } label: { ChatRoundIcon(icon: "chevron.left") }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
                    .accessibilityLabel("Назад".localized)
                    .accessibilityIdentifier("chat.back")
                Button { isShowingProfile = true } label: {
                    HStack(spacing: 10) {
                        ChatAvatar(name: current.displayName, id: current.otherUserID, size: 44)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(current.displayName)
                                .font(.system(size: 19, weight: .heavy))
                                .foregroundStyle(JourneyVisual.primaryText)
                                .lineLimit(1)
                            status
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(CardPressStyle())
                .accessibilityIdentifier("chat.profile")
                menu
            }
            listingStrip
            if let date = ChatThread.nextMeeting(messages) {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.checkmark").font(.system(size: 15, weight: .bold))
                    Text("chat.meeting.next".localized(with: ChatText.meeting(date))).font(.system(size: 15, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(BusinessInk.ink)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("chat.next_meeting")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(JourneyVisual.pageBackground)
        .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.softBorder).frame(height: 1) }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: messages.count)
        .zIndex(1)
    }

    private var status: some View {
        HStack(spacing: 7) {
            if isTyping {
                ChatTypingDots(color: JourneyVisual.accentText, size: 5)
                Text("chat.status.typing".localized).foregroundStyle(JourneyVisual.accentText)
            } else {
                Text(store.isConnected ? (current.otherRole ?? "Sweezy") : "chat.status.connecting".localized).foregroundStyle(JourneyVisual.secondaryText)
            }
        }
        .font(.system(size: 14, weight: .medium))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.status")
    }

    @ViewBuilder
    private var listingStrip: some View {
        let strip = HStack(spacing: 12) {
            ChatListingPicture(conversation: current, size: 44, radius: 12)
            VStack(alignment: .leading, spacing: 2) {
                Text(current.listingTitle).font(.system(size: 15, weight: .bold)).foregroundStyle(JourneyVisual.primaryText).lineLimit(1)
                HStack(spacing: 8) {
                    if let price = current.listingPrice, !price.isEmpty { Text(price).foregroundStyle(JourneyVisual.accentText).lineLimit(1) }
                    if current.isListingUnavailable { Text("chat.listing.closed".localized).foregroundStyle(JourneyVisual.coral) }
                }
                .font(.system(size: 14, weight: .heavy))
            }
            Spacer(minLength: 0)
            if current.listingID != nil {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(JourneyVisual.secondaryText)
            }
        }
        .padding(8)
        .padding(.trailing, 6)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

        if current.listingID != nil {
            Button { if isListingBehind { dismiss() } else { isShowingListing = true } } label: { strip }
                .buttonStyle(CardPressStyle())
                .accessibilityIdentifier("chat.listing")
        } else {
            strip
        }
    }

    private var menu: some View {
        Menu {
            Button { Task { await store.setMuted(!current.muted, conversationID: conversation.id) } } label: {
                Label((current.muted ? "chat.action.unmute" : "chat.action.mute").localized, systemImage: current.muted ? "bell" : "bell.slash")
            }
            if current.archived {
                Button { Task { await store.setArchived(false, conversationID: conversation.id) } } label: {
                    Label("chat.action.restore".localized, systemImage: "tray.and.arrow.up")
                }
            } else {
                Button { Task { await store.setArchived(true, conversationID: conversation.id); dismiss() } } label: {
                    Label("chat.action.archive".localized, systemImage: "archivebox")
                }
            }
            if current.isSeller && !current.isClosed {
                Button { closeDeal() } label: { Label("chat.action.close_deal".localized, systemImage: "checkmark.seal") }
            }
            if current.isClosed {
                Button { isReviewing = true } label: { Label("chat.action.review".localized, systemImage: "star") }
            }
            Button(role: .destructive) { isBlocking = true } label: { Label("chat.action.block".localized, systemImage: "hand.raised") }
        } label: {
            ChatRoundIcon(icon: "ellipsis")
        }
        .accessibilityLabel("chat.menu".localized)
        .accessibilityIdentifier("chat.menu")
    }

    /// Quiet, because everything saved can still be read and written texts wait by themselves.
    private var offlineNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "wifi.slash").font(.footnote.weight(.bold)).accessibilityHidden(true)
            Text("chat.offline.note".localized)
                .font(.footnote.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(JourneyVisual.secondaryText)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(JourneyVisual.softSurface)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.offline")
    }

    /// Nothing of this conversation is saved on this phone, and it could not be loaded.
    private var notLoaded: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "wifi.slash").font(.title.weight(.bold)).foregroundStyle(JourneyVisual.secondaryText).accessibilityHidden(true)
                Text("chat.not_loaded".localized)
                    .font(.body)
                    .foregroundStyle(JourneyVisual.primaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                BusinessPrimaryButton(title: "common.retry".localized, isBusy: isLoadingAgain) {
                    store.reconnect()
                    Task {
                        isLoadingAgain = true
                        let isThere = await store.loadMessages(conversationID: conversation.id, force: true)
                        isLoadingAgain = false
                        if !isThere { dismiss() }
                    }
                }
                .frame(maxWidth: 280)
                .accessibilityIdentifier("chat.not_loaded.retry")
            }
            .padding(.horizontal, 28)
            .padding(.top, 72)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Foot

    /// Short answers that fit what the other side has just sent.
    @ViewBuilder
    private var replies: some View {
        let texts = quickReplies
        if !texts.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(texts, id: \.self) { text in
                        BusinessChip(title: text, isOn: false) { draft.suggest(text) }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .accessibilityIdentifier("chat.replies")
        }
    }

    private var quickReplies: [String] {
        guard !isNew, let last = messages.last(where: { $0.deletedAt == nil }), last.kind == "text", last.media == nil, last.senderID != store.userID else { return [] }
        switch ChatCard(last.body) {
        case .time: return []
        case .agreed: return ["chat.reply.see_you".localized, "chat.reply.thanks".localized]
        case .place: return ["chat.reply.on_my_way".localized, "chat.reply.thanks".localized]
        case .phone: return ["chat.reply.will_call".localized, "chat.reply.thanks".localized]
        case nil: return messages.filter { $0.senderID == store.userID }.count < 2 ? (1...3).map { "chat.reply.\($0)".localized } : []
        }
    }

    private var closedBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(JourneyVisual.accentStrong)
            Text("chat.deal.closed.title".localized).font(.system(size: 16, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText)
            Spacer(minLength: 8)
            Button { isReviewing = true } label: {
                Text("chat.action.review_short".localized)
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(BusinessInk.ink)
                    .padding(.horizontal, 18)
                    .frame(height: 46)
                    .background(JourneyVisual.lime, in: Capsule())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(JourneyVisual.softBorder).frame(height: 1) }
    }

    // MARK: Actions

    private func isPresented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func open(_ tool: ChatTool) {
        switch tool {
        case .photo:
            #if DEBUG
            if store.isSample { return prepare(after: .zero) { await $0.add(ChatSamples.pickedPhotos()) } }
            #endif
            isPicking = true
        case .camera:
            Task { if await ChatCamera.askForAccess() { isCameraOpen = true } else { refused = "camera" } }
        default: self.tool = tool
        }
    }

    /// The preview opens at once and fills up while the photos are made smaller.
    private func prepare(after pause: Duration = .milliseconds(600), _ fill: @escaping (ChatPhotoBatch) async -> Void) {
        draft.isToolsOpen = false
        let batch = ChatPhotoBatch()
        Task { await fill(batch) }
        Task {
            // The picker or the camera has to be gone before the next screen can come.
            try? await Task.sleep(for: pause)
            self.batch = batch
        }
    }

    private func sendTake() {
        let recorder = VoiceRecorder.shared
        // Straight from the locked recording, or after listening to it.
        let take = recorder.phase(in: conversation.id) == .recording(locked: true) ? recorder.finish() : recorder.take(in: conversation.id)
        recorder.notes[conversation.id] = nil
        if let take { send(take) }
    }

    private func send(_ take: VoiceTake) {
        if VoicePlayer.shared.track?.messageID == take.id { VoicePlayer.shared.stop() }
        store.outbox.add(voice: take, to: conversation.id)
    }

    private func send() {
        guard draft.canSend else { return }
        let text = draft.text
        draft.text = ""
        keepDraft()
        say(text)
    }

    private func keepDraft() {
        draftTask?.cancel()
        store.setDraft(draft.text, conversationID: conversation.id)
    }

    private func say(_ text: String) {
        draft.isToolsOpen = false
        store.setTyping(false, conversationID: conversation.id)
        Task { await store.send(text, in: conversation.id) }
    }

    private func act(_ action: ChatCardAction) {
        switch action {
        case .agree(let date): say(ChatCard.agreed(date).text)
        case .otherTime: tool = .time
        case .calendar(let date): addToCalendar(date)
        case .route(let address): ChatCardLink.route(to: address)
        case .call(let number): ChatCardLink.call(number)
        }
    }

    private func addToCalendar(_ date: Date) {
        let place = messages.last { if $0.media == nil, case .place = ChatCard($0.body) { true } else { false } }.flatMap { ChatCard($0.body) }
        var address = ""
        if case .place(let line) = place { address = line }
        Task {
            do {
                try await calendar.add(title: "\(current.displayName) · \(current.listingTitle)", startsAt: date, location: address)
                desk.note = "chat.meeting.saved".localized
            } catch { desk.note = error.localizedDescription }
        }
    }

    private func typingChanged(_ isTyping: Bool) {
        typingTask?.cancel()
        draftTask?.cancel()
        draftTask = Task {
            // Not with every letter: the list and this page follow the drafts.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { keepDraft() }
        }
        store.setTyping(isTyping, conversationID: conversation.id)
        guard isTyping else { return }
        typingTask = Task {
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            store.setTyping(false, conversationID: conversation.id)
        }
    }

    private func block() {
        Task {
            do {
                try await store.block(conversationID: conversation.id)
                dismiss()
            } catch { desk.note = error.localizedDescription }
        }
    }

    private func closeDeal() {
        Task {
            do {
                try await store.closeDeal(conversationID: conversation.id)
                desk.note = "chat.deal.closed.confirmation".localized
            } catch { desk.note = error.localizedDescription }
        }
    }
}

/// Says that the connection is gone once it is gone for a moment, and keeps the draft when the app is left.
private struct ChatConnectionWatch: ViewModifier {
    let isCutOff: Bool
    @Binding var isShown: Bool
    let leave: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .task(id: isCutOff) {
                guard isCutOff else { return isShown = false }
                // A short gap is not worth a word.
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { isShown = true }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isShown)
            .onChange(of: scenePhase) { _, phase in
                // The system may close the app while it is in the background.
                if phase != .active { leave() }
            }
    }
}

// MARK: - Messages

private struct ChatThreadView: View {
    @ObservedObject var store: ChatStore
    let conversationID: String
    let me: String
    let desk: ChatMediaDesk
    let act: (ChatCardAction) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAtEnd = true
    @State private var isDragging = false
    @State private var missed = 0
    @State private var position = ScrollPosition()

    private var isTyping: Bool { store.typingConversationIDs.contains(conversationID) }
    private var hasOlder: Bool { store.olderMessageConversationIDs.contains(conversationID) }

    var body: some View {
        ScrollViewReader { scroll in thread(scroll) }
    }

    private func thread(_ scroll: ScrollViewProxy) -> some View {
        let messages = store.messages[conversationID] ?? []
        let items = ChatThread.items(messages, me: me)
        let first = messages.first?.id
        return ScrollView {
            // Not lazy: a lazy stack guesses heights, and holding on to its lower edge never settles.
            VStack(spacing: 0) {
                if hasOlder {
                    ProgressView().tint(JourneyVisual.secondaryText).frame(height: 44)
                } else {
                    ChatSafetyNote()
                }
                ForEach(items) { item in row(item) }
                if isTyping {
                    ChatTypingDots()
                        .padding(.horizontal, 16)
                        .frame(height: 42)
                        .background(JourneyVisual.softSurface, in: UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 7, bottomTrailingRadius: 20, topTrailingRadius: 20, style: .continuous))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 10)
                        .transition(.scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
                }
                Color.clear.frame(height: 14).id(Self.end)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.78), value: items.last?.id)
            .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.78), value: isTyping)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .defaultScrollAnchor(.bottom)
        .scrollPosition($position)
        .onScrollPhaseChange { _, phase in isDragging = phase == .tracking || phase == .interacting }
        .onScrollGeometryChange(for: Measure.self) { view in
            Measure(
                top: view.contentOffset.y + view.contentInsets.top, below: view.contentSize.height + view.contentInsets.bottom - view.bounds.maxY,
                height: view.bounds.height - view.contentInsets.bottom, content: view.contentSize.height, first: first
            )
        } action: { old, new in
            // Older messages came in above: the words being read stay under the eyes.
            if !isAtEnd, old.first != nil, old.first != new.first, new.content > old.content {
                return position.scrollTo(y: new.top + new.content - old.content)
            }
            if hasOlder, new.top < 400, old.top > new.top { Task { await store.loadOlderMessages(conversationID: conversationID) } }
            // The keyboard, the cards or a new message took some room: whoever was at the end stays there.
            if isAtEnd, !isDragging, old.height != new.height || old.content != new.content { return toEnd(scroll) }
            let atEnd = new.below < 90
            if isAtEnd != atEnd { isAtEnd = atEnd }
            if atEnd, missed > 0 { missed = 0 }
        }
        .onChange(of: items.last) { old, new in
            // A photo can join the grid that stands there already.
            guard let new, old?.id != new.id || old?.bubbles.count != new.bubbles.count else { return }
            if let bubble = new.bubbles.last, !bubble.isMine, !isAtEnd { missed += 1 } else { toEnd(scroll) }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isAtEnd {
                Button { toEnd(scroll) } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .frame(width: 44, height: 44)
                        .background(JourneyVisual.pageBackground, in: Circle())
                        .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
                        .overlay(alignment: .top) {
                            if missed > 0 {
                                Text("\(missed)")
                                    .font(.system(size: 12, weight: .black)).monospacedDigit()
                                    .foregroundStyle(BusinessInk.ink)
                                    .padding(.horizontal, 6)
                                    .frame(minWidth: 21, minHeight: 21)
                                    .background(JourneyVisual.lime, in: Capsule())
                                    // Own messages are lime too, so the number needs an edge.
                                    .overlay(Capsule().inset(by: -1).stroke(JourneyVisual.pageBackground, lineWidth: 2))
                                    .offset(y: -11)
                            }
                        }
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .light))
                .padding(14)
                .transition(.scale.combined(with: .opacity))
                .accessibilityLabel("chat.to_end".localized)
                .accessibilityIdentifier("chat.to_end")
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isAtEnd)
    }

    private struct Measure: Equatable {
        var top: CGFloat
        var below: CGFloat
        var height: CGFloat
        var content: CGFloat
        var first: String?
    }

    private static let end = "chat.end"

    private func toEnd(_ scroll: ScrollViewProxy) {
        missed = 0
        Task {
            // The new row has to be laid out first, otherwise the list stops above it.
            try? await Task.sleep(for: .milliseconds(40))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) { scroll.scrollTo(Self.end, anchor: .bottom) }
        }
    }

    @ViewBuilder
    private func row(_ item: ChatThreadItem) -> some View {
        switch item.kind {
        case .day(let date):
            ChatDayLabel(date: date)
        case .notice:
            Text("chat.deal.closed.system".localized)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(JourneyVisual.accentText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(JourneyVisual.lime.opacity(0.14), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        case .bubble(let bubble):
            let row = ChatBubble(bubble: bubble) { Task { await store.retry(bubble.message) } } act: { act($0) }
            Group {
                // A photo or a voice message brings its own menu.
                if bubble.message.media != nil { row } else { row.contextMenu { ChatMessageMenu(message: bubble.message, desk: desk) } }
            }
            .transition(Self.transition(isMine: bubble.isMine))
        case .photos(let bubbles):
            ChatPhotosBubble(bubbles: bubbles).transition(Self.transition(isMine: bubbles.first?.isMine == true))
        }
    }

    private static func transition(isMine: Bool) -> AnyTransition {
        .scale(scale: 0.85, anchor: isMine ? .bottomTrailing : .bottomLeading).combined(with: .opacity)
    }
}

/// One line that opens on a tap, instead of a box in the way of every conversation.
private struct ChatSafetyNote: View {
    @State private var isOpen = false

    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.2)) { isOpen.toggle() } } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: "shield.lefthalf.filled").foregroundStyle(JourneyVisual.accentStrong)
                    Text("chat.safety.title".localized)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(JourneyVisual.secondaryText)
                if isOpen {
                    Text("chat.safety.body".localized)
                        .font(.system(size: 15))
                        .foregroundStyle(JourneyVisual.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.safety")
    }
}

/// A conversation without a word yet: who it is with, about what, and a few first sentences to choose from.
private struct ChatGreeting: View {
    let conversation: ChatConversation
    let choose: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    ChatListingPicture(conversation: conversation, size: 104, radius: 28)
                        .rotationEffect(.degrees(isShown ? 7 : 0))
                        .offset(x: isShown ? 42 : 0)
                    ChatAvatar(name: conversation.displayName, id: conversation.otherUserID, size: 104)
                        .overlay(Circle().stroke(JourneyVisual.pageBackground, lineWidth: 6))
                        .offset(x: isShown ? -36 : 0)
                    ChatMark(size: 50)
                        .overlay { ChatBubbleShape().stroke(JourneyVisual.pageBackground, lineWidth: 3) }
                        .offset(x: 2, y: 52)
                        .scaleEffect(isShown ? 1 : 0.3)
                        .opacity(isShown ? 1 : 0)
                }
                .frame(height: 150)
                .padding(.top, 22)
                VStack(spacing: 2) {
                    Text("chat.greeting.title.1".localized.uppercased())
                    LimeMark(text: "chat.greeting.title.2".localized.uppercased())
                }
                .font(Editorial.display(28))
                .tracking(-0.7)
                .foregroundStyle(JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.top, 14)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                VStack(alignment: .trailing, spacing: 10) {
                    ForEach(Array(conversation.openers.enumerated()), id: \.offset) { index, words in
                        Button { choose(words) } label: {
                            Text(words)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(JourneyVisual.primaryText)
                                .multilineTextAlignment(.leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background {
                                    UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 7, topTrailingRadius: 20, style: .continuous)
                                        .strokeBorder(JourneyVisual.lime, lineWidth: 2)
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
                        .offset(x: isShown ? 0 : 60)
                        .opacity(isShown ? 1 : 0)
                        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.75).delay(0.12 + Double(index) * 0.08), value: isShown)
                        .accessibilityIdentifier("chat.opener.\(index)")
                    }
                }
                .padding(.leading, 40)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 26)
                ChatSafetyNote().padding(.top, 22)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 18)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .scrollBounceBehavior(.basedOnSize)
        .onAppear { withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.7)) { isShown = true } }
    }
}

private struct ChatReviewSheet: View {
    let store: ChatStore
    let conversationID: String
    @Environment(\.dismiss) private var dismiss
    @State private var rating = 5
    @State private var comment = ""
    @State private var isSending = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("chat.review.title".localized)
                .font(Editorial.display(26))
                .textCase(.uppercase)
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { value in
                    Button { rating = value } label: {
                        Image(systemName: value <= rating ? "star.fill" : "star")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(value <= rating ? JourneyVisual.accentStrong : JourneyVisual.secondaryText)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.85, hapticStyle: .light))
                    .accessibilityLabel("\(value)")
                    .accessibilityAddTraits(value == rating ? .isSelected : [])
                }
            }
            TextField("chat.review.placeholder".localized, text: $comment, axis: .vertical)
                .lineLimit(3...5)
                .font(.system(size: 17))
                .padding(14)
                .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if let problem { Text(problem).font(.system(size: 14)).foregroundStyle(JourneyVisual.coral) }
            BusinessPrimaryButton(title: "chat.review.submit".localized, isBusy: isSending) { Task { await submit() } }
        }
        .foregroundStyle(JourneyVisual.primaryText)
        .padding(22)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }

    private func submit() async {
        isSending = true
        defer { isSending = false }
        do {
            try await store.review(conversationID: conversationID, rating: rating, comment: comment.trimmed.isEmpty ? nil : comment.trimmed)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}
