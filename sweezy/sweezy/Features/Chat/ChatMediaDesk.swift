import Combine
import Photos
import SwiftUI

/// What can be done with the photos and voice messages of one conversation. The bubbles ask it, the page shows the answer:
/// the full screen, the questions and the notes. The chat and the inbox of a business share it.
@MainActor
@Observable
final class ChatMediaDesk {
    let store: ChatStore
    let conversationID: String
    let name: String
    let photoGuard: ChatPhotoGuard

    var opened: Opened?
    var asked: ChatMessage?
    var deleting: ChatMessage?
    var reported: ChatMessage?
    var note: String?
    /// A copy that the bubbles can watch: they do not look at the whole store.
    private var covers: ChatPhotoCovers
    @ObservationIgnored private var watching: AnyCancellable?

    struct Opened: Identifiable { let id: String }

    init(store: ChatStore, conversationID: String, name: String, photoGuard: ChatPhotoGuard? = nil) {
        self.store = store
        self.conversationID = conversationID
        self.name = name
        self.photoGuard = photoGuard ?? .shared
        covers = store.covers
        watching = store.$covers.dropFirst().sink { [weak self] covers in
            MainActor.assumeIsolated { self?.covers = covers }
        }
    }

    func isMine(_ message: ChatMessage) -> Bool { message.senderID == store.userID }

    /// The full screen for a photo that can be seen.
    func open(_ message: ChatMessage) { opened = Opened(id: message.clientMessageID) }

    /// The button on a covered photo. A photo that Apple's check has found takes another question from a child.
    func uncover(_ message: ChatMessage) {
        if isCovered(message) { return store.reveal(message) }
        guard photoGuard.hides(message.id) else { return }
        if photoGuard.strictness == .descriptive { asked = message } else { photoGuard.allow(message.id) }
    }

    /// From somebody this person does not know yet.
    func isCovered(_ message: ChatMessage) -> Bool {
        covers.covers(message, in: store.conversations.first { $0.id == conversationID }, me: store.userID)
    }

    func isHidden(_ message: ChatMessage) -> Bool {
        !isMine(message) && (isCovered(message) || photoGuard.hides(message.id))
    }

    /// Everything the full screen can swipe through.
    var photos: [ChatMessage] {
        store.messages[conversationID, default: []].filter { $0.has(.photo) && !isCovered($0) }
    }

    func save(_ message: ChatMessage) {
        Task {
            guard let image = try? await store.photo(of: message, .full, maxPixel: ChatMediaFiles.maximumSide) else { return note = "chat.photo.saving.failed".localized }
            guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else { return note = "chat.photo.save.denied".localized }
            do {
                try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAsset(from: image) }
                note = "chat.photo.saved".localized
            } catch { note = "chat.photo.saving.failed".localized }
        }
    }

    func remove(_ message: ChatMessage) {
        Task {
            do { try await store.removeMedia(message) } catch { note = error.localizedDescription }
        }
    }

    func report(_ message: ChatMessage, reason: String) {
        Task {
            do {
                try await store.report(messageID: message.id, reason: reason)
                note = "chat.report.sent".localized
            } catch { note = error.localizedDescription }
        }
    }
}

/// The long press on a message.
struct ChatMessageMenu: View {
    let message: ChatMessage
    let desk: ChatMediaDesk

    private var isMine: Bool { desk.isMine(message) }

    var body: some View {
        if message.has(.photo), desk.isHidden(message) {
            Button { desk.uncover(message) } label: { Label("chat.photo.show".localized, systemImage: "eye") }
            Button { desk.store.alwaysReveal(conversationID: message.conversationID) } label: {
                Label("chat.photo.always".localized(with: desk.name), systemImage: "eye.circle")
            }
        } else if message.has(.photo), message.deliveryState != .sending {
            Button { desk.save(message) } label: { Label("chat.photo.save".localized, systemImage: "square.and.arrow.down") }
        }
        if !message.words.isEmpty {
            Button { UIPasteboard.general.string = message.words } label: { Label("chat.action.copy".localized, systemImage: "doc.on.doc") }
        }
        if !isMine {
            Button(role: .destructive) { desk.reported = message } label: { Label("chat.action.report".localized, systemImage: "exclamationmark.bubble") }
        } else if message.media == nil, message.deliveryState == .waiting || message.deliveryState == .failed {
            let isWaiting = message.deliveryState == .waiting
            Button(role: .destructive) { desk.store.removeUnsentText(message) } label: {
                Label((isWaiting ? "chat.media.cancel" : "common.delete").localized, systemImage: isWaiting ? "xmark" : "trash")
            }
        } else if let media = message.media, !media.removed {
            switch message.deliveryState {
            case .sending:
                Button(role: .destructive) { desk.remove(message) } label: { Label("chat.media.cancel".localized, systemImage: "xmark") }
            case .failed:
                Button(role: .destructive) { desk.remove(message) } label: { Label("common.delete".localized, systemImage: "trash") }
            default:
                Button(role: .destructive) { desk.deleting = message } label: { Label("chat.media.delete".localized, systemImage: "trash") }
            }
        }
    }
}

private struct ChatMediaPresentation: ViewModifier {
    @Bindable var desk: ChatMediaDesk

    func body(content: Content) -> some View {
        content
            .environment(desk)
            .fullScreenCover(item: $desk.opened) { ChatPhotoViewer(desk: desk, start: $0.id) }
            .fullScreenCover(item: $desk.asked) { message in
                ChatGuardView(purpose: .received) { desk.photoGuard.allow(message.id) }
            }
            .modifier(ChatMediaQuestions(desk: desk, isActive: desk.opened == nil))
    }
}

/// The questions. The full screen covers the page, so it needs its own.
struct ChatMediaQuestions: ViewModifier {
    @Bindable var desk: ChatMediaDesk
    var isActive = true

    func body(content: Content) -> some View {
        content
            .confirmationDialog("chat.report.title".localized, isPresented: isOpen(\.reported), titleVisibility: .visible, presenting: desk.reported) { message in
                // Servers that know photos know this reason as well.
                ForEach((message.media == nil ? [] : ["sexual"]) + ["fraud", "harassment", "spam", "unsafe"], id: \.self) { reason in
                    Button("chat.report.\(reason)".localized) { desk.report(message, reason: reason) }
                }
                Button("common.cancel".localized, role: .cancel) {}
            }
            .confirmationDialog("chat.media.delete.title".localized, isPresented: isOpen(\.deleting), titleVisibility: .visible, presenting: desk.deleting) { message in
                Button("chat.media.delete".localized, role: .destructive) { desk.remove(message) }
                Button("common.cancel".localized, role: .cancel) {}
            } message: { _ in
                Text("chat.media.delete.body".localized)
            }
            .alert("Sweezy", isPresented: isOpen(\.note), presenting: desk.note) { _ in
                Button("common.ok".localized, role: .cancel) {}
            } message: { Text($0) }
    }

    private func isOpen<Value>(_ path: ReferenceWritableKeyPath<ChatMediaDesk, Value?>) -> Binding<Bool> {
        Binding(get: { isActive && desk[keyPath: path] != nil }, set: { if !$0 { desk[keyPath: path] = nil } })
    }
}

extension View {
    func chatMedia(_ desk: ChatMediaDesk) -> some View { modifier(ChatMediaPresentation(desk: desk)) }
}
