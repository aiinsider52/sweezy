import SwiftUI

/// Photos of a conversation on the full screen. A plain picture: no text in it can be tapped, no code can be opened.
struct ChatPhotoViewer: View {
    let desk: ChatMediaDesk
    @ObservedObject private var store: ChatStore

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: String?
    @State private var hidesControls = false
    @State private var drag: CGFloat = 0

    init(desk: ChatMediaDesk, start: String) {
        self.desk = desk
        store = desk.store
        _shown = State(initialValue: start)
    }

    private var photos: [ChatMessage] { desk.photos }
    private var current: ChatMessage? { photos.first { $0.clientMessageID == shown } }
    private var fade: Double { 1 - min(abs(drag) / 420, 0.75) }

    var body: some View {
        ZStack {
            Color.black.opacity(fade).ignoresSafeArea()
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(photos, id: \.clientMessageID) { message in
                        ChatPhotoPage(message: message, desk: desk, tap: { hidesControls.toggle() }, pull: pull, letGo: letGo)
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(message.clientMessageID)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $shown)
            .scrollIndicators(.hidden)
            .ignoresSafeArea()
            .offset(y: drag)
            if !hidesControls { controls.opacity(drag == 0 ? 1 : 0) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hidesControls)
        .presentationBackground(.clear)
        .statusBarHidden(hidesControls)
        .environment(\.colorScheme, .dark)
        // Deleted by the other person while it is open.
        .onChange(of: photos.map(\.clientMessageID)) { _, ids in
            if ids.isEmpty { dismiss() } else if let shown, !ids.contains(shown) { self.shown = ids.last }
        }
        .modifier(ChatMediaQuestions(desk: desk))
        .accessibilityAction(.escape) { dismiss() }
    }

    private func pull(_ distance: CGFloat) { drag = distance }

    private func letGo(_ distance: CGFloat, _ speed: CGFloat) {
        if distance > 130 || speed > 900 {
            dismiss()
        } else {
            withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.85)) { drag = 0 }
        }
    }

    private var controls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { dismiss() } label: { round("xmark") }
                    .accessibilityLabel("common.close".localized)
                    .accessibilityIdentifier("chat.viewer.close")
                Spacer()
                if photos.count > 1, let index = photos.firstIndex(where: { $0.clientMessageID == shown }) {
                    Text("chat.photo.position".localized(with: index + 1, photos.count))
                        .font(.system(size: 16, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(.black.opacity(0.45), in: Capsule())
                        .accessibilityIdentifier("chat.viewer.position")
                }
                Spacer()
                // As wide as the button on the left, so the number stands in the middle.
                Color.clear.frame(width: 46, height: 46)
            }
            Spacer()
            if let current {
                HStack(alignment: .bottom, spacing: 12) {
                    ScrollView {
                        Text(current.words)
                            .font(.body.weight(.medium))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 150)
                    .fixedSize(horizontal: false, vertical: true)
                    .defaultScrollAnchor(.top)
                    if !desk.isHidden(current) {
                        Button { desk.save(current) } label: { round("square.and.arrow.down") }
                            .accessibilityLabel("chat.photo.save".localized)
                            .accessibilityIdentifier("chat.viewer.save")
                    }
                    Menu { ChatMessageMenu(message: current, desk: desk) } label: { round("ellipsis") }
                        .accessibilityLabel("chat.photo.menu".localized)
                        .accessibilityIdentifier("chat.viewer.menu")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .transition(.opacity)
    }

    private func round(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 46, height: 46)
            .background(.black.opacity(0.45), in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1))
            .contentShape(Circle())
    }
}

private struct ChatPhotoPage: View {
    let message: ChatMessage
    let desk: ChatMediaDesk
    let tap: () -> Void
    let pull: (CGFloat) -> Void
    let letGo: (CGFloat, CGFloat) -> Void

    @State private var image: UIImage?
    @State private var hasFailed = false
    @State private var tries = 0

    var body: some View {
        ZStack {
            if desk.isHidden(message) {
                Button { desk.uncover(message) } label: {
                    VStack(spacing: 10) {
                        Image(systemName: "eye.slash.fill").font(.system(size: 34, weight: .bold))
                        Text("chat.photo.covered".localized).font(.title3.weight(.heavy))
                        Text("chat.photo.covered.sensitive".localized).font(.body).multilineTextAlignment(.center)
                        Text("chat.photo.show".localized).font(.body.weight(.heavy)).padding(.horizontal, 20).frame(minHeight: 44).background(.white.opacity(0.2), in: Capsule())
                    }
                    .foregroundStyle(.white)
                    .padding(30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if let image {
                ZoomablePhoto(image: image, tap: tap, pull: pull, letGo: letGo)
                    .accessibilityElement()
                    .accessibilityLabel(desk.isMine(message) ? "chat.photo.mine".localized : "chat.photo.from".localized(with: desk.name))
                    .accessibilityValue(message.words)
                    .accessibilityAddTraits(.isImage)
                    .accessibilityIdentifier("chat.viewer.photo")
            } else if hasFailed {
                Button { tries += 1 } label: {
                    Label("chat.photo.load".localized, systemImage: "arrow.down.circle.fill").font(.body.weight(.bold)).foregroundStyle(.white).padding(20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                ProgressView().tint(.white).controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: tries) { await load() }
    }

    private func load() async {
        hasFailed = false
        // The small one first, so there is something to look at. The full one takes its place.
        for variant in [ChatMediaVariant.thumb, .full] {
            guard let loaded = try? await desk.store.photo(of: message, variant, maxPixel: ChatMediaFiles.maximumSide) else { continue }
            if !desk.isMine(message) { await desk.photoGuard.check(loaded, of: message.id) }
            guard !Task.isCancelled else { return }
            image = loaded
        }
        if image == nil, !Task.isCancelled { hasFailed = true }
    }
}

/// Pinch, double tap and pan as everywhere on the phone, and a pull down that closes.
private struct ZoomablePhoto: UIViewRepresentable {
    let image: UIImage
    let tap: () -> Void
    let pull: (CGFloat) -> Void
    let letGo: (CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> ZoomView { ZoomView() }

    func updateUIView(_ view: ZoomView, context: Context) {
        view.show(image)
        view.onTap = tap
        view.onPull = pull
        view.onLetGo = letGo
    }
}

private final class ZoomView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    var onTap: () -> Void = {}
    var onPull: (CGFloat) -> Void = { _ in }
    var onLetGo: (CGFloat, CGFloat) -> Void = { _, _ in }

    private let picture = UIImageView()
    private lazy var pulling = UIPanGestureRecognizer(target: self, action: #selector(pulled))

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 5
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        backgroundColor = .clear
        picture.contentMode = .scaleAspectFit
        addSubview(picture)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped))
        single.require(toFail: double)
        pulling.delegate = self
        [double, single, pulling].forEach(addGestureRecognizer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ image: UIImage) {
        guard picture.image !== image else { return }
        let shape = picture.image.map { $0.size.width / max($0.size.height, 1) }
        picture.image = image
        // The full photo takes the place of the small one without a jump, also while it is enlarged.
        if let shape, abs(shape - image.size.width / max(image.size.height, 1)) < 0.02 { return }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard zoomScale == minimumZoomScale, let size = picture.image?.size, size.width > 0, size.height > 0, bounds.width > 0 else { return centre() }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        picture.frame = CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))
        contentSize = picture.frame.size
        centre()
    }

    private func centre() {
        let x = max((bounds.width - picture.frame.width) / 2, 0), y = max((bounds.height - picture.frame.height) / 2, 0)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
        if zoomScale == minimumZoomScale { contentOffset = CGPoint(x: -x, y: -y) }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

    @objc private func tapped() { onTap() }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale { return setZoomScale(minimumZoomScale, animated: true) }
        let point = tap.location(in: picture)
        let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }

    @objc private func pulled(_ pan: UIPanGestureRecognizer) {
        let distance = pan.translation(in: window).y
        switch pan.state {
        case .changed: onPull(max(distance, 0))
        case .ended: onLetGo(distance, pan.velocity(in: window).y)
        case .cancelled, .failed: onLetGo(0, 0)
        default: break
        }
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        if recognizer === pulling {
            let speed = pulling.velocity(in: self)
            return zoomScale == minimumZoomScale && speed.y > abs(speed.x)
        }
        // At its normal size there is nothing to move here: the finger belongs to the next photo.
        if recognizer === panGestureRecognizer { return zoomScale > minimumZoomScale }
        return super.gestureRecognizerShouldBegin(recognizer)
    }
}
