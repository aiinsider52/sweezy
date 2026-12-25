import PDFKit
import SwiftUI

/// The sheet of paper above the form. It shows the part being filled in, and every letter lands on it at once.
struct CVPaperWindow: View {
    let content: CVPageContent
    let section: CVSection
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var paper: Paper?

    private struct Paper: Equatable {
        let image: UIImage
        let page: Int
        let places: [CVSection: CVPageLayout.Place]
    }

    private struct Wish: Equatable {
        let content: CVPageContent
        let page: CVSection
    }

    private struct Camera: Equatable {
        var scale: CGFloat
        var offset: CGSize
        var spot: CGRect
    }

    var body: some View {
        Button(action: open) {
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    PaperworkStyle.ink
                    if let paper {
                        let camera = camera(for: paper, in: proxy.size)
                        Image(uiImage: paper.image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: CVPageLayout.size.width * camera.scale, height: CVPageLayout.size.height * camera.scale)
                            .overlay {
                                SpotlightShape(spot: camera.spot).fill(veil, style: FillStyle(eoFill: true))
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .offset(camera.offset)
                            .animation(reduceMotion ? nil : .spring(response: 0.62, dampingFraction: 0.86), value: camera)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) { badge.padding(8) }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(7)
            .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 29, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("cv.paper.open".localized)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("cv.paper")
        .task(id: Wish(content: content, page: section)) { await draw() }
    }

    /// White paper fades to white. On the black column that would look grey, so there it gets darker.
    private var veil: Color {
        let isOnBlack = content.design.template == .modern && (section == .skills || section == .languages)
        return isOnBlack ? Color.black.opacity(0.6) : Color.white.opacity(0.66)
    }

    private var badge: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 13, weight: .heavy))
            .foregroundColor(JourneyVisual.lime)
            .frame(width: 38, height: 38)
            .background(Color.black.opacity(0.88), in: Circle())
            .overlay { Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1) }
    }

    private func draw() async {
        if paper != nil {
            try? await Task.sleep(for: .milliseconds(70))
            if Task.isCancelled { return }
        }
        let content = content, section = section
        let fresh = await Task.detached(priority: .userInitiated) {
            let layout = CVPageDesigner.layout(content)
            let page = layout.places[section]?.page ?? 0
            return Paper(image: layout.image(page: page, scale: 3), page: page, places: layout.places)
        }.value
        if !Task.isCancelled { paper = fresh }
    }

    /// Brings the part close enough to read and keeps the paper covering the window.
    private func camera(for paper: Paper, in size: CGSize) -> Camera {
        let paperSize = CVPageLayout.size
        let place = paper.places[section]
        let target = (place?.page == paper.page ? place?.rect : nil)?.insetBy(dx: -9, dy: -9) ?? CGRect(x: 0, y: 0, width: paperSize.width, height: 200)
        let margin: CGFloat = 16
        let scale = min(1.3, max((size.width - margin * 2) / paperSize.width, (size.width - margin * 2) / target.width))
        let isTall = target.height * scale > size.height - margin * 2
        let y = isTall ? margin - target.minY * scale : size.height / 2 - target.midY * scale
        let x = size.width / 2 - target.midX * scale
        func hold(_ value: CGFloat, _ window: CGFloat, _ length: CGFloat) -> CGFloat { min(margin, max(window - length * scale - margin, value)) }
        return Camera(
            scale: scale,
            offset: CGSize(width: hold(x, size.width, paperSize.width), height: hold(y, size.height, paperSize.height)),
            spot: CGRect(x: target.minX * scale, y: target.minY * scale, width: target.width * scale, height: target.height * scale)
        )
    }
}

/// Everything but one bright spot.
private struct SpotlightShape: Shape {
    var spot: CGRect
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(spot.minX, spot.minY), .init(spot.width, spot.height)) }
        set { spot = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRoundedRect(in: spot.intersection(rect.insetBy(dx: -40, dy: -40)), cornerSize: CGSize(width: 10, height: 10))
        return path
    }
}

/// All pages of the finished CV on a desk in the colour of the CV, side by side.
struct CVPaperDesk: View {
    let content: CVPageContent
    let open: () -> Void
    @State private var pages: [UIImage] = []
    @State private var visible: Int?

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width - 56, (proxy.size.height - 52) * CVPageLayout.size.width / CVPageLayout.size.height)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, image in
                        Button(action: open) {
                            Image(uiImage: image)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: width, height: width * CVPageLayout.size.height / CVPageLayout.size.width)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .shadow(color: .black.opacity(0.32), radius: 16, y: 10)
                        }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                        .id(index)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal, (proxy.size.width - width) / 2)
                .frame(maxHeight: .infinity)
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $visible)
            .scrollDisabled(pages.count < 2)
        }
        .background(Color(uiColor: content.design.accent.color))
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 8) {
                if pages.count > 1 {
                    Text(verbatim: "\((visible ?? 0) + 1) / \(pages.count)").monospacedDigit()
                }
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 12, weight: .heavy)).foregroundColor(JourneyVisual.lime)
            }
            .font(.system(size: 14, weight: .heavy))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(Color.black.opacity(0.88), in: Capsule())
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1) }
            .padding(14)
            .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .festiveSnow(cornerRadius: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("cv.paper.open".localized)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .task(id: content) {
            let content = content
            let fresh = await Task.detached(priority: .userInitiated) {
                let layout = CVPageDesigner.layout(content)
                return layout.pages.indices.map { layout.image(page: $0, scale: 2) }
            }.value
            if !Task.isCancelled { pages = fresh }
        }
    }
}

/// A small picture of the first page in one of the templates.
struct CVTemplateThumbnail: View {
    let content: CVPageContent
    let title: String
    let isSelected: Bool
    let action: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                ZStack {
                    Color.white
                    if let image { Image(uiImage: image).resizable().interpolation(.high) }
                }
                .aspectRatio(CVPageLayout.size.width / CVPageLayout.size.height, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.black.opacity(0.12), lineWidth: 1) }
                .padding(6)
                .background(isSelected ? JourneyVisual.lime : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .black))
                            .foregroundColor(JourneyVisual.lime)
                            .frame(width: 28, height: 28)
                            .background(Color.black, in: Circle())
                            .padding(10)
                            .transition(.scale(scale: 0.2).combined(with: .opacity))
                    }
                }
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .heavy : .semibold))
                    .foregroundColor(isSelected ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .task(id: content) {
            let content = content
            let fresh = await Task.detached(priority: .utility) { CVPageDesigner.layout(content).image(page: 0, scale: 0.7) }.value
            if !Task.isCancelled { image = fresh }
        }
    }
}

/// The whole CV to read and to zoom into.
struct CVPaperReader: View {
    let content: CVPageContent
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PDFPages(document: PDFDocument(data: CVPageDesigner.layout(content).pdf(title: "CV")), desk: content.design.accent.color)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("cv.reader.title".localized)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)) }
                            .tint(JourneyVisual.primaryText)
                            .accessibilityLabel("common.close".localized)
                            .accessibilityIdentifier("cv.reader.close")
                    }
                }
        }
        .presentationDragIndicator(.visible)
    }

    private struct PDFPages: UIViewRepresentable {
        let document: PDFDocument?
        /// The same desk as on the last step. On black the black column of the CV would have no edge.
        let desk: UIColor

        func makeUIView(context: Context) -> PDFView {
            let view = PDFView()
            view.backgroundColor = desk
            view.pageBreakMargins = UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
            view.document = document
            view.autoScales = true
            return view
        }

        func updateUIView(_ view: PDFView, context: Context) {}
    }
}
