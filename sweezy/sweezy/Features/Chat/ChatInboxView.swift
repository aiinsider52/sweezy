import SwiftUI

/// All conversations.
struct ChatInboxView: View {
    @EnvironmentObject private var appContainer: AppContainer
    var body: some View { ChatInboxPage(store: appContainer.chatStore) }
}

struct ChatInboxPage: View {
    @ObservedObject var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var opened: ChatConversation?
    @State private var filter = ChatFilter.all
    @State private var search = ""
    @State private var isOffline = false

    private var filters: [ChatFilter] { ChatFilter.useful(for: store.conversations) }
    /// A filter that has just lost its last conversation gives way to the whole list.
    private var chosen: ChatFilter { filters.contains(filter) ? filter : .all }
    private var visible: [ChatConversation] { ChatFilter.search(store.conversations.filter(chosen.keeps), for: search) }
    private var isWaiting: Bool { !store.hasLoaded && store.conversations.isEmpty && store.conversationLoadError == nil && !store.userID.isEmpty }

    var body: some View {
        NavigationStack {
            List {
                Group {
                    head
                    if isWaiting {
                        ForEach(0..<5, id: \.self) { _ in ChatRowPlaceholder() }
                    } else if store.conversations.isEmpty {
                        ChatStarters(browse: browse)
                    } else if visible.isEmpty {
                        Text((search.trimmed.isEmpty ? "chat.inbox.nothing_here" : "chat.inbox.nothing_found").localized)
                            .font(.system(size: 17))
                            .foregroundStyle(JourneyVisual.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                    } else {
                        ForEach(visible) { row($0) }
                        more
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 1)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.refresh() }
            .safeAreaInset(edge: .top, spacing: 0) {
                ChatPlayerBar { id in opened = store.conversations.first { $0.id == id } }
            }
            .background(JourneyPageBackground(garland: false, isCalm: true))
            .statusBarScrim()
            .overlay(alignment: .top) { FestiveStatusGarland() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $opened) { ChatConversationView(conversation: $0) }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: chosen)
        }
        .tint(JourneyVisual.accentText)
        .task { await store.start() }
        .task(id: store.isConnected) {
            // A short gap is not worth a word.
            guard !store.isConnected else { return isOffline = false }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { isOffline = true }
        }
        .alert("chat.inbox.title".localized, isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("common.ok".localized, role: .cancel) { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .interactiveSwipeBackEnabled()
        .accessibilityIdentifier("chat.inbox")
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Button { dismiss() } label: { ChatRoundIcon(icon: "xmark") }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
                    .accessibilityLabel("common.close".localized)
                    .accessibilityIdentifier("chat.inbox.close")
                Spacer()
                ChatMark(unread: store.unreadCount, size: 44)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("chat.inbox.headline.1".localized.uppercased())
                LimeMark(text: "chat.inbox.headline.2".localized.uppercased())
            }
            .font(Editorial.display(34))
            .tracking(-1)
            .foregroundStyle(JourneyVisual.primaryText)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.top, 18)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            if isOffline && store.hasLoaded || store.conversationLoadError != nil { troubleNote.padding(.top, 14) }
            if store.conversations.count > 5 || !search.isEmpty { searchField.padding(.top, 16) }
            if !filters.isEmpty { filterRow.padding(.top, 14) }
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var troubleNote: some View {
        HStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 16, weight: .bold)).foregroundStyle(JourneyVisual.coral)
            Text(isOffline ? "chat.connection.reconnecting".localized : store.conversationLoadError ?? "chat.connection.reconnecting".localized)
                .font(.system(size: 14))
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button("common.retry".localized) {
                store.reconnect()
                Task { await store.refresh() }
            }
            .font(.system(size: 14, weight: .heavy))
            .foregroundStyle(JourneyVisual.accentText)
            .buttonStyle(.plain)
            .frame(minHeight: 36)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(JourneyVisual.secondaryText)
            TextField("chat.inbox.search".localized, text: $search)
                .font(.system(size: 16))
                .foregroundStyle(JourneyVisual.primaryText)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("chat.inbox.search")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(JourneyVisual.secondaryText).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, -12)
                .accessibilityLabel("journey.marketplace.clear_search".localized)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(JourneyVisual.softSurface, in: Capsule())
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(filters) { item in
                    BusinessChip(title: title(item), isOn: item == chosen) { filter = item }
                        .accessibilityIdentifier("chat.filter.\(item.rawValue)")
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
    }

    private func title(_ filter: ChatFilter) -> String {
        let name = "chat.filter.\(filter.rawValue)".localized
        guard filter == .unread else { return name }
        return "\(name) \(store.conversations.filter(filter.keeps).count)"
    }

    private func row(_ conversation: ChatConversation) -> some View {
        Button { opened = conversation } label: {
            ChatRow(
                conversation: conversation,
                draft: store.drafts[conversation.id],
                isTyping: store.typingConversationIDs.contains(conversation.id),
                isMine: conversation.lastMessageSenderID == store.userID
            )
        }
        .buttonStyle(ChatRowPress())
        .overlay(alignment: .bottom) {
            if conversation.id != visible.last?.id { Rectangle().fill(JourneyVisual.softBorder).frame(height: 1).padding(.leading, 92) }
        }
        .swipeActions(edge: .trailing) {
            Button { Task { await store.setArchived(!conversation.archived, conversationID: conversation.id) } } label: {
                Label((conversation.archived ? "chat.action.restore" : "chat.action.archive").localized, systemImage: conversation.archived ? "tray.and.arrow.up.fill" : "archivebox.fill")
            }
            .tint(Color(red: 0.36, green: 0.58, blue: 0.02))
            Button { Task { await store.setMuted(!conversation.muted, conversationID: conversation.id) } } label: {
                Label((conversation.muted ? "chat.action.unmute.short" : "chat.action.mute.short").localized, systemImage: conversation.muted ? "bell.fill" : "bell.slash.fill")
            }
            .tint(.gray)
        }
        .contextMenu {
            Button { Task { await store.setMuted(!conversation.muted, conversationID: conversation.id) } } label: {
                Label((conversation.muted ? "chat.action.unmute" : "chat.action.mute").localized, systemImage: conversation.muted ? "bell" : "bell.slash")
            }
            Button { Task { await store.setArchived(!conversation.archived, conversationID: conversation.id) } } label: {
                Label((conversation.archived ? "chat.action.restore" : "chat.action.archive").localized, systemImage: conversation.archived ? "tray.and.arrow.up" : "archivebox")
            }
        }
        .accessibilityIdentifier("chat.row.\(conversation.id)")
    }

    /// The next page comes by itself once the end of the list is in sight.
    @ViewBuilder
    private var more: some View {
        let isArchive = chosen == .archive
        if isArchive ? store.hasMoreArchivedConversations : store.hasMoreActiveConversations {
            ProgressView()
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .id(store.conversations.count)
                .onAppear { Task { await store.loadMoreConversations(archived: isArchive) } }
        }
    }

    private func browse() {
        dismiss()
        NotificationCenter.default.post(name: .switchTab, object: 3)
    }
}

private struct ChatRowPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(JourneyVisual.softSurface.opacity(configuration.isPressed ? 1 : 0))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct ChatRow: View {
    let conversation: ChatConversation
    let draft: String?
    let isTyping: Bool
    let isMine: Bool

    private var isUnread: Bool { conversation.unreadCount > 0 }

    var body: some View {
        HStack(spacing: 14) {
            ChatAvatar(name: conversation.displayName, id: conversation.otherUserID, size: 58)
                .overlay(alignment: .bottomTrailing) {
                    ChatListingPicture(conversation: conversation, size: 28, radius: 9)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(JourneyVisual.pageBackground, lineWidth: 2.5))
                        .offset(x: 6, y: 4)
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(conversation.displayName).font(.system(size: 18, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText).lineLimit(1)
                    if conversation.muted { Image(systemName: "bell.slash.fill").font(.system(size: 11)).foregroundStyle(JourneyVisual.secondaryText) }
                    Spacer(minLength: 6)
                    Text(ChatText.listTime(conversation.lastMessageAt ?? conversation.createdAt))
                        .font(.system(size: 14, weight: isUnread ? .heavy : .regular))
                        .monospacedDigit()
                        .foregroundStyle(isUnread ? JourneyVisual.accentText : JourneyVisual.secondaryText)
                        .fixedSize()
                }
                Text(conversation.listingTitle).font(.system(size: 14, weight: .medium)).foregroundStyle(JourneyVisual.secondaryText).lineLimit(1)
                HStack(spacing: 8) {
                    preview
                    Spacer(minLength: 4)
                    if isUnread {
                        Text(conversation.unreadCount > 99 ? "99" : "\(conversation.unreadCount)")
                            .font(.system(size: 13, weight: .black)).monospacedDigit()
                            .foregroundStyle(BusinessInk.ink)
                            .padding(.horizontal, 7)
                            .frame(minWidth: 24, minHeight: 24)
                            .background(JourneyVisual.lime, in: Capsule())
                    }
                }
                .frame(minHeight: 24)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var preview: some View {
        if isTyping {
            HStack(spacing: 7) {
                ChatTypingDots(color: JourneyVisual.accentText, size: 6)
                Text("chat.status.typing".localized).font(.system(size: 16, weight: .semibold)).foregroundStyle(JourneyVisual.accentText)
            }
        } else if let draft {
            line("chat.draft".localized, JourneyVisual.coral, draft)
        } else if let media = conversation.lastMedia {
            line(isMine ? "chat.you".localized : nil, JourneyVisual.secondaryText, media)
        } else if let words = conversation.lastMessagePreview {
            line(isMine ? "chat.you".localized : nil, JourneyVisual.secondaryText, words)
        } else {
            line(nil, .clear, "chat.conversation.new".localized)
        }
    }

    /// A card in the list is one short line with its sign.
    private static func summary(_ words: String) -> (icon: String?, words: String) {
        switch ChatCard(words) {
        case .time(let date): ("calendar", ChatText.meeting(date))
        case .agreed(let date): ("checkmark.circle.fill", "chat.meeting.agreed".localized + ": " + ChatText.meeting(date))
        case .place(let address): ("mappin.and.ellipse", address)
        case .phone(let number): ("phone.fill", number)
        case nil: (nil, words)
        }
    }

    private func line(_ lead: String?, _ color: Color, _ words: String) -> some View {
        let (icon, plain) = Self.summary(words)
        return line(lead, color, icon: icon, plain)
    }

    /// In the language of the app, whatever words the server has.
    private func line(_ lead: String?, _ color: Color, _ media: ChatMedia) -> some View {
        line(lead, color, icon: media.removed ? nil : (media.kind == .photo ? "photo" : "mic.fill"), media.previewText)
    }

    private func line(_ lead: String?, _ color: Color, icon: String?, _ plain: String) -> some View {
        var text = AttributedString()
        if let lead {
            text = AttributedString("\(lead): ")
            text.foregroundColor = color
        }
        let mark = icon.map { Text("\(Image(systemName: $0)) ") } ?? Text(verbatim: "")
        return Text("\(Text(text))\(mark)\(Text(verbatim: plain))")
            .font(.system(size: 16, weight: isUnread ? .semibold : .regular))
            .foregroundStyle(isUnread ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
            .lineLimit(1)
    }
}

private struct ChatRowPlaceholder: View {
    var body: some View {
        HStack(spacing: 14) {
            Circle().fill(JourneyVisual.softSurface).frame(width: 58, height: 58)
            VStack(alignment: .leading, spacing: 9) {
                Capsule().fill(JourneyVisual.softSurface).frame(width: 130, height: 14)
                Capsule().fill(JourneyVisual.softSurface).frame(height: 12)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .accessibilityHidden(true)
    }
}

/// No conversations yet: real listings to start one with.
private struct ChatStarters: View {
    let browse: () -> Void
    @StateObject private var services = MarketTabData.current.services
    @StateObject private var items = MarketTabData.current.items
    @State private var opened: ServiceListing?

    private var listings: [ServiceListing] {
        let me = KeychainStore.get("user_id")
        func open(_ list: [ServiceListing]) -> [ServiceListing] { list.filter { $0.authorID != nil && $0.authorID != me } }
        let first = open(services.listings), second = open(items.listings)
        // One of each kind before the second of either.
        return Array((0..<3).flatMap { index in [first, second].compactMap { $0.indices.contains(index) ? $0[index] : nil } }.prefix(4))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StoryScene(name: "chat", height: 180)
            Text("chat.inbox.empty.title".localized)
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(JourneyVisual.primaryText)
                .padding(.top, 20)
            Text("chat.inbox.empty.body".localized)
                .font(.system(size: 16))
                .foregroundStyle(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            VStack(spacing: 0) {
                ForEach(listings) { listing in
                    Button { opened = listing } label: { row(listing) }
                        .buttonStyle(CardPressStyle())
                        .accessibilityIdentifier("chat.starter")
                    if listing.id != listings.last?.id { Rectangle().fill(JourneyVisual.softBorder).frame(height: 1).padding(.leading, 70) }
                }
            }
            .padding(.top, listings.isEmpty ? 0 : 14)
            BusinessPrimaryButton(title: "chat.inbox.empty.browse".localized, trailingIcon: "arrow.right", hasSnow: true, action: browse)
                .accessibilityIdentifier("chat.inbox.browse")
                .padding(.top, 20)
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 40)
        .task {
            if services.listings.isEmpty { await services.loadListings(refresh: true) }
            if items.listings.isEmpty { await items.loadListings(refresh: true) }
        }
        .fullScreenCover(item: $opened) { ListingDetailView(listingId: $0.id, initialListing: $0) }
    }

    private func row(_ listing: ServiceListing) -> some View {
        HStack(spacing: 14) {
            Group {
                if let raw = listing.imageURLs.first, let url = APIClient.resolveMediaURL(raw) {
                    CachedAsyncImage(url: url, size: .thumbnail) { JourneyVisual.softSurface }
                } else {
                    ZStack {
                        JourneyCategoryPalette.swatch(for: listing.rawCategory).fill
                        Image(systemName: listing.listingType == .item ? "shippingbox.fill" : "wrench.and.screwdriver.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(JourneyCategoryPalette.swatch(for: listing.rawCategory).ink)
                    }
                }
            }
            .frame(width: 56, height: 56)
            .cropped(to: RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(listing.title).font(.system(size: 16, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText).lineLimit(2)
                Text(listing.authorName).font(.system(size: 14)).foregroundStyle(JourneyVisual.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text("chat.starter.write".localized)
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(JourneyVisual.primaryText)
                .padding(.horizontal, 13)
                .frame(height: 36)
                .background(JourneyVisual.pageBackground, in: Capsule())
                .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1.5))
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}
