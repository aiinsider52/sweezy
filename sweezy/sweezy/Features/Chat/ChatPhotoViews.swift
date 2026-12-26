import SwiftUI

extension Color {
    /// The average colour of a photo, "7A6F5B".
    init(tone: String?) {
        guard let tone, tone.count == 6, let value = Int(tone, radix: 16) else {
            self = JourneyVisual.softBorder
            return
        }
        self.init(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

enum ChatPhotoSize {
    static let width: CGFloat = 248
    static let gap: CGFloat = 4

    static func height(_ media: ChatMedia?) -> CGFloat { (width / (media?.aspect ?? 1)).rounded() }
}

/// One photo with its cover, its ring and everything that can go wrong. It has its size and colour before anything is loaded,
/// so the list never jumps.
struct ChatPhotoTile: View {
    let message: ChatMessage
    let size: CGSize

    @Environment(ChatMediaDesk.self) private var desk
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var isNear = false
    @State private var isSlow = false
    @State private var hasFailed = false
    @State private var tries = 0

    /// How far the photo is from what can be seen.
    private enum Distance { case near, between, far }

    private var isMine: Bool { desk.isMine(message) }
    private var isCovered: Bool { desk.isHidden(message) }
    private var isSmall: Bool { size.width < 160 }
    private var sizeInPixels: Int { Int(max(size.width, size.height) * 3) }
    private var isUnavailable: Bool { hasFailed && !desk.store.mediaIsOn(message.conversationID) && message.deliveryState != .sending }

    var body: some View {
        ZStack {
            Color(tone: message.media?.tone)
            if let image, !isCovered {
                Image(uiImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped().transition(.opacity)
            }
            if isCovered { cover } else if image == nil { waiting }
            if isMine, message.deliveryState == .sending { ChatSendingRing(outbox: desk.store.outbox, id: message.clientMessageID) { desk.remove(message) } }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onTapGesture(perform: tap)
        // Loaded within one screen of what can be seen, let go of beyond two: the list is not lazy.
        .onGeometryChange(for: Distance.self) { proxy in
            guard let view = proxy.bounds(of: .scrollView(axis: .vertical)), view.height > 0 else { return .near }
            let gap = max(view.minY - proxy.size.height, -view.maxY, 0)
            return gap <= view.height ? .near : (gap <= view.height * 2 ? .between : .far)
        } action: { distance in
            if distance == .near { isNear = true }
            if distance == .far {
                isNear = false
                image = nil
            }
        }
        .task(id: Attempt(isWanted: isNear && !desk.isCovered(message), number: tries)) { await load() }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: image != nil && !isCovered)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits([.isImage, .isButton])
        .accessibilityAction(.default, tap)
        .accessibilityIdentifier("chat.photo.\(message.clientMessageID)")
    }

    private struct Attempt: Equatable {
        let isWanted: Bool
        let number: Int
    }

    private var label: String {
        let who = isMine ? "chat.photo.mine".localized : "chat.photo.from".localized(with: desk.name)
        if isCovered { return "\(who). \("chat.photo.covered".localized). \("chat.photo.show".localized)" }
        return [who, message.words].filter { !$0.isEmpty }.joined(separator: ". ")
    }

    // MARK: Loading

    private func load() async {
        guard isNear, image == nil, !desk.isCovered(message) else { return }
        hasFailed = false
        let slow = Task {
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { isSlow = true }
        }
        defer {
            slow.cancel()
            isSlow = false
        }
        do {
            let loaded = try await desk.store.photo(of: message, .thumb, maxPixel: sizeInPixels)
            // Before anybody sees it.
            if !isMine { await desk.photoGuard.check(loaded, of: message.id) }
            guard !Task.isCancelled else { return }
            image = loaded
        } catch {
            if !Task.isCancelled { hasFailed = true }
        }
    }

    private func tap() {
        if isCovered { return desk.uncover(message) }
        if image != nil { return desk.open(message) }
        if hasFailed { tries += 1 }
    }

    // MARK: Without a picture

    private var cover: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.38))
            if isSmall {
                VStack(spacing: 6) {
                    Image(systemName: "eye.slash.fill").font(.system(size: 20, weight: .bold))
                    Text("chat.photo.show".localized).font(.system(size: 14, weight: .heavy))
                }
            } else {
                VStack(spacing: 7) {
                    Image(systemName: "eye.slash.fill").font(.system(size: 24, weight: .bold))
                    Text("chat.photo.covered".localized).font(.system(size: 17, weight: .heavy))
                    Text((desk.isCovered(message) ? "chat.photo.covered.stranger" : "chat.photo.covered.sensitive").localized)
                        .font(.system(size: 14, weight: .medium))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.8)
                    Text("chat.photo.show".localized)
                        .font(.system(size: 15, weight: .heavy))
                        .padding(.horizontal, 18)
                        .frame(height: 38)
                        .background(.white.opacity(0.22), in: Capsule())
                        .padding(.top, 3)
                }
                .padding(.horizontal, 16)
            }
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var waiting: some View {
        if hasFailed {
            VStack(spacing: 7) {
                Image(systemName: isUnavailable ? "photo.badge.exclamationmark" : "arrow.down.circle.fill").font(.system(size: isSmall ? 24 : 30, weight: .bold))
                if !isSmall {
                    Text((isUnavailable ? "api.error.code.chat_media_off" : "chat.photo.load").localized)
                        .font(.system(size: 14, weight: .bold))
                        .multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(.white)
            .padding(12)
            .background(.black.opacity(0.42), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding(12)
        } else if isSlow {
            ProgressView().tint(.white).controlSize(isSmall ? .regular : .large)
        }
    }
}

/// How far the file is on its way, with a cross to call it back. The only view that follows the progress.
struct ChatSendingRing: View {
    @ObservedObject var outbox: ChatOutbox
    let id: String
    let cancel: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let progress = outbox.progress[id]
        VStack(spacing: 8) {
            Button(action: cancel) {
                ZStack {
                    Circle().fill(.black.opacity(0.55))
                    Circle().stroke(.white.opacity(0.25), lineWidth: 3).padding(3)
                    Circle()
                        .trim(from: 0, to: max(progress ?? 0, 0.04))
                        .stroke(JourneyVisual.lime, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(3)
                    Image(systemName: progress == nil ? "clock" : "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                }
                .frame(width: 48, height: 48)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("chat.media.cancel".localized)
            if outbox.isWaitingForNetwork {
                Text("chat.media.waiting".localized)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(.black.opacity(0.55), in: Capsule())
                    .fixedSize()
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: progress)
    }
}

/// Two columns. An odd last photo takes the whole width.
struct ChatPhotoGrid: View {
    let bubbles: [ChatThreadItem.Bubble]

    private var side: CGFloat { (ChatPhotoSize.width - ChatPhotoSize.gap) / 2 }

    var body: some View {
        VStack(spacing: ChatPhotoSize.gap) {
            ForEach(Array(stride(from: 0, to: bubbles.count, by: 2)), id: \.self) { index in
                HStack(spacing: ChatPhotoSize.gap) {
                    if index + 1 < bubbles.count {
                        tile(bubbles[index], CGSize(width: side, height: side))
                        tile(bubbles[index + 1], CGSize(width: side, height: side))
                    } else {
                        tile(bubbles[index], CGSize(width: ChatPhotoSize.width, height: side * 1.2))
                    }
                }
            }
        }
    }

    private func tile(_ bubble: ChatThreadItem.Bubble, _ size: CGSize) -> some View {
        ChatPhotoTile(message: bubble.message, size: size)
            .modifier(ChatMediaMenu(message: bubble.message))
            .id(bubble.message.clientMessageID)
    }
}

/// The long press on one photo or voice message.
struct ChatMediaMenu: ViewModifier {
    let message: ChatMessage
    @Environment(ChatMediaDesk.self) private var desk

    func body(content: Content) -> some View {
        content.contextMenu { ChatMessageMenu(message: message, desk: desk) }
    }
}
