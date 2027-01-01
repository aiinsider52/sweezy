import AVFoundation
import CoreTransferable
import PhotosUI
import SwiftUI

/// A photo from the picker, as a file. Never as a picture in memory: photos can have 48 megapixels and more.
struct ChatPickedPhoto: Transferable {
    let file: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            // The file of the picker is gone once this closure returns.
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return ChatPickedPhoto(file: copy)
        }
    }
}

/// The photos that are about to be sent.
@MainActor
@Observable
final class ChatPhotoBatch: Identifiable {
    static let limit = 10

    private(set) var photos: [ChatPhotoPreparer.Prepared] = []
    var chosen: UUID?
    var caption = ""
    private(set) var isPreparing = false
    /// One sentence about a photo that could not be opened.
    var note: String?
    /// A photo that a child should not send.
    var isRefused = false
    private let photoGuard: ChatPhotoGuard

    init(photoGuard: ChatPhotoGuard? = nil) { self.photoGuard = photoGuard ?? .shared }

    var room: Int { max(Self.limit - photos.count, 0) }
    var current: ChatPhotoPreparer.Prepared? { photos.first { $0.id == chosen } ?? photos.first }

    func add(_ items: [PhotosPickerItem]) async {
        await add(items.map { item in { try await item.loadTransferable(type: ChatPickedPhoto.self)?.file } })
    }

    func add(camera image: UIImage) async {
        await add([{
            try await Task.detached(priority: .userInitiated) {
                guard let data = image.jpegData(compressionQuality: 0.95) else { return nil }
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("camera-\(UUID().uuidString).jpg")
                try data.write(to: file)
                return file
            }.value
        }])
    }

    /// One after the other: ten large photos at once would not fit into memory.
    func add(_ sources: [() async throws -> URL?]) async {
        isPreparing = true
        note = nil
        defer { isPreparing = false }
        var unreadable = false
        for source in sources.prefix(room) {
            guard let file = try? await source() else {
                unreadable = true
                continue
            }
            defer { try? FileManager.default.removeItem(at: file) }
            guard let photo = try? await ChatPhotoPreparer.prepare(file) else {
                unreadable = true
                continue
            }
            if await photoGuard.refusesToSend(photo.preview) {
                try? FileManager.default.removeItem(at: photo.file)
                isRefused = true
                continue
            }
            photos.append(photo)
            if chosen == nil { chosen = photo.id }
        }
        if unreadable { note = "chat.photo.unreadable".localized }
    }

    func remove(_ photo: ChatPhotoPreparer.Prepared) {
        guard let index = photos.firstIndex(where: { $0.id == photo.id }) else { return }
        photos.remove(at: index)
        try? FileManager.default.removeItem(at: photo.file)
        if chosen == photo.id { chosen = photos.isEmpty ? nil : photos[min(index, photos.count - 1)].id }
    }

    func discard() { photos.forEach { try? FileManager.default.removeItem(at: $0.file) } }

    /// The caption belongs to the last photo.
    func send(with outbox: ChatOutbox, to conversationID: String) {
        for photo in photos { outbox.add(photo: photo, caption: photo.id == photos.last?.id ? String(caption.trimmed.prefix(1000)) : nil, to: conversationID) }
        photos = []
    }
}

/// Black and quiet: the photo, the others below it, a caption, and the button that sends.
struct ChatPhotoSheet: View {
    @Bindable var batch: ChatPhotoBatch
    /// Until the first photo of a conversation was sent.
    let isFirst: Bool
    let send: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPicking = false
    @State private var picked: [PhotosPickerItem] = []
    @FocusState private var isWriting: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { close() } label: { round("xmark") }
                    .accessibilityLabel("common.close".localized)
                    .accessibilityIdentifier("chat.sheet.close")
                Spacer()
                if let current = batch.current, batch.photos.count > 1 {
                    Button { batch.remove(current) } label: { round("trash") }
                        .accessibilityLabel("chat.photo.remove".localized)
                        .accessibilityIdentifier("chat.sheet.remove")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            large
            if let words = batch.note ?? (isFirst ? "chat.photo.warning".localized : nil) {
                Text(words)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.86))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("chat.sheet.note")
            }
            if !batch.photos.isEmpty { strip }
            foot
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .photosPicker(isPresented: $isPicking, selection: $picked, maxSelectionCount: max(batch.room, 1), matching: .images, preferredItemEncoding: .current)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await batch.add(items) }
        }
        .onChange(of: batch.isPreparing) { _, isPreparing in
            // Nothing could be opened, or nothing may be sent.
            if !isPreparing, batch.photos.isEmpty, batch.note == nil, !batch.isRefused { dismiss() }
        }
        .fullScreenCover(isPresented: $batch.isRefused, onDismiss: { if batch.photos.isEmpty, !batch.isPreparing { dismiss() } }) {
            ChatGuardView(purpose: .own)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: batch.photos.map(\.id))
    }

    private var large: some View {
        ZStack {
            if let current = batch.current {
                Image(uiImage: current.preview)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal, 12)
                    .transition(.opacity)
                    .id(current.id)
                    .accessibilityLabel("chat.photo.mine".localized)
                    .accessibilityIdentifier("chat.sheet.photo")
            } else if batch.isPreparing {
                ProgressView().tint(.white).controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onTapGesture { isWriting = false }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(batch.photos.enumerated()), id: \.element.id) { index, photo in
                    let isChosen = photo.id == batch.current?.id
                    Button { batch.chosen = photo.id } label: {
                        Image(uiImage: photo.preview)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 56, height: 56)
                            .cropped(to: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(isChosen ? JourneyVisual.lime : .white.opacity(0.2), lineWidth: isChosen ? 3 : 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("chat.photo.position".localized(with: index + 1, batch.photos.count))
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                    .accessibilityIdentifier("chat.sheet.small.\(index)")
                }
                if batch.isPreparing { ProgressView().tint(.white).frame(width: 56, height: 56) }
                Button { batch.room > 0 ? (isPicking = true) : (batch.note = "chat.photo.limit".localized) } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white.opacity(batch.room > 0 ? 1 : 0.4))
                        .frame(width: 56, height: 56)
                        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("chat.photo.add".localized)
                .accessibilityIdentifier("chat.sheet.add")
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.bottom, 12)
    }

    private var foot: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("chat.photo.caption".localized, text: $batch.caption, prompt: Text("chat.photo.caption".localized).foregroundStyle(.white.opacity(0.55)), axis: .vertical)
                .font(.system(size: 17))
                .foregroundStyle(.white)
                .tint(JourneyVisual.lime)
                .lineLimit(1...5)
                .focused($isWriting)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 48)
                .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .accessibilityIdentifier("chat.sheet.caption")
            Button {
                send()
                dismiss()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 20, weight: .black))
                    .foregroundStyle(BusinessInk.ink)
                    .frame(width: 48, height: 48)
                    .background(JourneyVisual.lime.opacity(canSend ? 1 : 0.4), in: Circle())
                    .overlay(alignment: .topTrailing) {
                        if batch.photos.count > 1 {
                            Text("\(batch.photos.count)")
                                .font(.system(size: 13, weight: .black)).monospacedDigit()
                                .foregroundStyle(BusinessInk.ink)
                                .frame(minWidth: 22, minHeight: 22)
                                .background(.white, in: Capsule())
                                .offset(x: 5, y: -7)
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .medium))
            .disabled(!canSend)
            .accessibilityLabel(batch.photos.count > 1 ? "chat.photo.send.count".localized(with: batch.photos.count) : "chat.photo.send".localized)
            .accessibilityIdentifier("chat.sheet.send")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    private var canSend: Bool { !batch.photos.isEmpty && !batch.isPreparing && batch.caption.count <= 1000 }

    private func close() {
        batch.discard()
        dismiss()
    }

    private func round(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
            .background(.white.opacity(0.14), in: Circle())
            .contentShape(Circle())
    }
}

/// The camera of the system, for one photo.
struct ChatCamera: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    /// `nil`: refused.
    static func askForAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
