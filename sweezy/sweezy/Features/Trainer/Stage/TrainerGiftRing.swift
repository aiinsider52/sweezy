import SwiftUI

/// The object from the desk, or a symbol on a lime disc, inside ten segments. One segment lights up for every answer.
struct TrainerGift: View {
    let set: TrainerSet
    let size: CGFloat
    /// Segments that are lit.
    var lit = 0
    /// In the narrow strip the bars beside it already count.
    var showsRing = true

    var body: some View {
        ZStack {
            if showsRing {
                // A calm ground, so that the object does not mix with what stands behind it.
                Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark).padding(3)
                TrainerRing(lit: lit, size: size)
            }
            object.frame(width: size * inner, height: size * inner)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var inner: CGFloat { showsRing ? (set.gift == nil ? 0.72 : 0.9) : 1 }

    @ViewBuilder private var object: some View {
        if let gift = set.gift, let image = TrainerArt.image(gift) {
            Image(uiImage: image).resizable().scaledToFit().shadow(color: .black.opacity(0.25), radius: size * 0.05, y: size * 0.05)
        } else {
            Circle().fill(JourneyVisual.lime)
                .overlay { Image(systemName: set.symbol).font(.system(size: size * inner * 0.44, weight: .bold)).foregroundColor(.black) }
        }
    }
}

struct TrainerRing: View {
    let lit: Int
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var line: CGFloat { max(size * 0.085, 4) }

    var body: some View {
        ZStack {
            Circle().stroke(Color.black.opacity(0.55), lineWidth: line + 4)
            ForEach(0..<SavedConversation.answersTotal, id: \.self) { index in
                segment(index).stroke(Color.white.opacity(0.32), style: style)
                segment(index).stroke(JourneyVisual.lime, style: style)
                    .opacity(index < lit ? 1 : 0)
                    .animation(.easeOut(duration: reduceMotion ? 0.2 : 0.35), value: lit)
            }
        }
        .padding(line / 2 + 2)
        .frame(width: size, height: size)
    }

    private var style: StrokeStyle { StrokeStyle(lineWidth: line, lineCap: .butt) }

    private func segment(_ index: Int) -> some Shape {
        let part = 1 / CGFloat(SavedConversation.answersTotal), gap: CGFloat = 0.018
        return Circle().trim(from: CGFloat(index) * part + gap / 2, to: CGFloat(index + 1) * part - gap / 2).rotation(.degrees(-90))
    }
}

/// A lime spark with a short tail. It flies from the answer into the ring, once.
struct TrainerSpark: View {
    static let time = 0.15
    /// It is seen for a moment longer than it flies, otherwise the eye misses it.
    let from: CGPoint
    let to: CGPoint
    let landed: () -> Void
    @State private var progress: CGFloat = 0

    var body: some View {
        Flight(from: from, to: to, progress: progress)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.easeIn(duration: Self.time)) { progress = 1 } completion: { landed() }
            }
    }

    private struct Flight: View, Animatable {
        let from: CGPoint
        let to: CGPoint
        var progress: CGFloat

        var animatableData: CGFloat {
            get { progress }
            set { progress = newValue }
        }

        var body: some View {
            Canvas { context, _ in
                // The tail is where the spark was a moment ago.
                for step in 0..<9 {
                    let back = CGFloat(step) * 0.045
                    let point = Self.point(max(progress - back, 0), from: from, to: to)
                    let size = 13 - CGFloat(step) * 1.2
                    context.opacity = 1 - Double(step) / 9
                    context.fill(Path(ellipseIn: CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)), with: .color(JourneyVisual.lime))
                }
                let head = Self.point(progress, from: from, to: to)
                context.opacity = 1
                context.fill(Path(ellipseIn: CGRect(x: head.x - 3, y: head.y - 3, width: 6, height: 6)), with: .color(.white))
            }
        }

        /// A light curve, up and to the outside.
        static func point(_ part: CGFloat, from: CGPoint, to: CGPoint) -> CGPoint {
            let bend = CGPoint(x: max(from.x, to.x) + 24, y: (from.y + to.y) / 2)
            let rest = 1 - part
            return CGPoint(x: rest * rest * from.x + 2 * rest * part * bend.x + part * part * to.x,
                           y: rest * rest * from.y + 2 * rest * part * bend.y + part * part * to.y)
        }
    }
}
