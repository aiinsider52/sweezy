import SwiftUI
import UIKit

// The street the shop stands on: hills and fir trees behind it, a night sky for the dark screens,
// and the people waiting at the door.

/// Hills with fir trees between them. Hidden outside the season, like every other winter part.
struct BusinessHills: UIViewRepresentable {
    struct Tree { let x: CGFloat, foot: CGFloat, size: CGFloat }
    struct Landscape {
        let back: [(CGFloat, CGFloat)]
        let front: [(CGFloat, CGFloat)]
        let trees: [Tree]
        /// Back hill, fir trees, front hill.
        let light: (UIColor, UIColor, UIColor)
        let dark: (UIColor, UIColor, UIColor)
    }

    let landscape: Landscape
    let moves: Bool

    /// Behind the shop on the home page.
    static let hero = Landscape(
        back: [(0, 92), (0.34, 150), (0.7, 96), (1.02, 138)],
        front: [(0, 34), (0.4, 52), (0.75, 26), (1.02, 44)],
        trees: [Tree(x: 0.86, foot: 46, size: 74), Tree(x: 0.965, foot: 40, size: 96), Tree(x: 0.045, foot: 44, size: 56)],
        light: (rgb(0xF0F4F0), rgb(0xDCE5DC), rgb(0xF8FAF8)),
        dark: (rgb(0x161815), rgb(0x1F2920), rgb(0x121411))
    )
    /// The bright card on top of the registration.
    static let card = Landscape(
        back: [(0, 60), (0.35, 104), (0.7, 64), (1.02, 96)],
        front: [(0, 22), (0.4, 30), (0.75, 16), (1.02, 26)],
        trees: [Tree(x: 0.06, foot: 22, size: 64), Tree(x: 0.16, foot: 20, size: 44), Tree(x: 0.95, foot: 20, size: 70)],
        light: (rgb(0xE6F0F5), rgb(0xB9CDBE), rgb(0xFFFFFF)),
        dark: (rgb(0x1A2128), rgb(0x22302A), rgb(0x262E36))
    )
    static let night = Landscape(
        back: [(0, 92), (0.3, 138), (0.7, 86), (1.02, 124)],
        front: [(0, 16), (0.4, 24), (0.75, 12), (1.02, 22)],
        trees: [Tree(x: 0.06, foot: 20, size: 70), Tree(x: 0.93, foot: 22, size: 92)],
        light: (rgb(0x15181A), rgb(0x1E2A20), rgb(0x1A1E21)),
        dark: (rgb(0x15181A), rgb(0x1E2A20), rgb(0x1A1E21))
    )

    private static func rgb(_ hex: Int) -> UIColor {
        UIColor(red: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    func makeUIView(context: Context) -> HillsView { HillsView(landscape) }
    func updateUIView(_ view: HillsView, context: Context) { view.moves = moves }

    final class HillsView: UIView {
        private let landscape: Landscape
        private let back = CAShapeLayer(), firs = CAShapeLayer(), lights = CAShapeLayer(), front = CAShapeLayer()
        var moves = false {
            didSet { if moves != oldValue { twinkle() } }
        }

        init(_ landscape: Landscape) {
            self.landscape = landscape
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            for part in [back, firs, lights, front] { layer.addSublayer(part) }
            lights.fillColor = UIColor(JourneyVisual.lime).cgColor
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: HillsView, _) in view.paint() }
            paint()
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.width > 0 else { return }
            back.path = hill(landscape.back)
            front.path = hill(landscape.front)
            let trees = CGMutablePath(), dots = CGMutablePath()
            for tree in landscape.trees {
                let foot = CGPoint(x: tree.x * bounds.width, y: bounds.height - tree.foot), size = tree.size
                for tier in 0..<3 {
                    let part = CGFloat(tier), half = size * (0.34 - part * 0.075), bottom = foot.y - size * part * 0.27
                    trees.move(to: CGPoint(x: foot.x - half, y: bottom))
                    trees.addQuadCurve(to: CGPoint(x: foot.x, y: bottom - size * 0.46), control: CGPoint(x: foot.x - half * 0.3, y: bottom - size * 0.16))
                    trees.addQuadCurve(to: CGPoint(x: foot.x + half, y: bottom), control: CGPoint(x: foot.x + half * 0.3, y: bottom - size * 0.16))
                    trees.addQuadCurve(to: CGPoint(x: foot.x - half, y: bottom), control: CGPoint(x: foot.x, y: bottom + size * 0.07))
                    trees.closeSubpath()
                }
                for (number, spot) in [(-0.17, 0.08), (0.12, 0.2), (-0.06, 0.4), (0.0, 1.0)].enumerated() {
                    let radius: CGFloat = number == 3 ? 3 : 2
                    let centre = CGPoint(x: foot.x + size * spot.0, y: foot.y - size * spot.1)
                    dots.addEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
                }
            }
            firs.path = trees
            lights.path = dots
        }

        private func hill(_ points: [(CGFloat, CGFloat)]) -> CGPath {
            let w = bounds.width, h = bounds.height, path = CGMutablePath()
            path.move(to: CGPoint(x: -4, y: h + 4))
            var last = CGPoint(x: -4, y: h - points[0].1)
            path.addLine(to: last)
            for (x, up) in points.dropFirst() {
                let next = CGPoint(x: x * w, y: h - up), middle = (last.x + next.x) / 2
                path.addCurve(to: next, control1: CGPoint(x: middle, y: last.y), control2: CGPoint(x: middle, y: next.y))
                last = next
            }
            path.addLine(to: CGPoint(x: w + 4, y: h + 4))
            path.closeSubpath()
            return path
        }

        private func paint() {
            let colors = traitCollection.userInterfaceStyle == .dark ? landscape.dark : landscape.light
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            back.fillColor = colors.0.cgColor
            firs.fillColor = colors.1.cgColor
            front.fillColor = colors.2.cgColor
            CATransaction.commit()
        }

        private func twinkle() {
            lights.removeAnimation(forKey: "twinkle")
            guard moves else { return }
            let glow = CABasicAnimation(keyPath: "opacity")
            glow.fromValue = 1
            glow.toValue = 0.4
            glow.duration = 1.4
            glow.autoreverses = true
            glow.repeatCount = .infinity
            glow.isRemovedOnCompletion = false
            lights.add(glow, forKey: "twinkle")
        }
    }
}

/// Night with stars, a warm light around the shop, hills and falling snow. `ground` is where the shop stands.
struct BusinessNight: View {
    let ground: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    var body: some View {
        ZStack(alignment: .top) {
            Canvas { context, size in
                // The same sky every time.
                var seed: UInt64 = 7
                func next(_ limit: CGFloat) -> CGFloat {
                    seed = seed &* 6364136223846793005 &+ 1442695040888963407
                    return CGFloat(seed >> 33) / CGFloat(UInt64(1) << 31) * limit
                }
                for index in 0..<26 {
                    let radius: CGFloat = [0.7, 0.9, 1.2][index % 3]
                    let star = CGRect(x: next(size.width), y: next(ground * 0.6), width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: star), with: .color(.white.opacity(0.55)))
                }
            }
            RadialGradient(
                colors: [Color(red: 1, green: 0.745, blue: 0.353).opacity(0.22), .clear],
                center: .center, startRadius: 0, endRadius: 200
            )
            .frame(height: 400)
            .scaleEffect(x: 1.1, y: 0.75)
            .offset(y: ground - 270)
            if festiveDecor && FestiveSeason.isSeasonNow {
                BusinessHills(landscape: BusinessHills.night, moves: !reduceMotion)
                    .frame(height: 160)
                    .offset(y: ground - 150)
                FestiveFlakes(moves: !reduceMotion)
                    .frame(height: ground + 20)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

// MARK: - People at the door

/// Someone waiting: their initial on a coloured tile, in a knitted hat while it snows.
struct BusinessGuest: View {
    let name: String
    /// Position in the queue; it also picks the colours, so the same person looks the same everywhere on a page.
    let index: Int
    var size: CGFloat = 38
    var hatSize: CGFloat = 34
    var bobs = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    static let swatches = [JourneyCategoryPalette.coral, JourneyCategoryPalette.sky, JourneyCategoryPalette.sand, JourneyCategoryPalette.teal, JourneyCategoryPalette.lilac]
    static let hats = [JourneyVisual.lime, Color(red: 0.91, green: 0.31, blue: 0.23), Color(red: 0.18, green: 0.42, blue: 1)]

    private var swatch: JourneyCategorySwatch { Self.swatches[index % Self.swatches.count] }

    var body: some View {
        let tile = Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
            .font(.system(size: size * 0.42, weight: .black))
            .foregroundStyle(swatch.ink)
            .frame(width: size, height: size)
            .background(swatch.fill, in: RoundedRectangle(cornerRadius: size * 0.36, style: .continuous))
            .overlay(alignment: .top) {
                if festiveDecor && FestiveSeason.isSeasonNow {
                    BusinessHat(color: Self.hats[index % Self.hats.count])
                        .frame(width: hatSize, height: hatSize * 0.72)
                        .offset(y: -hatSize * 0.5)
                }
            }
        Group {
            if bobs && !reduceMotion {
                tile.phaseAnimator([0, -2.5]) { content, y in content.offset(y: y) } animation: { _ in
                    .easeInOut(duration: 1.5 + Double(index % 3) * 0.2)
                }
            } else {
                tile
            }
        }
        .accessibilityHidden(true)
    }
}

struct BusinessHat: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            let k = size.width / 50
            let snowLine = Color(red: 0.8, green: 0.84, blue: 0.88)
            var dome = Path()
            dome.move(to: CGPoint(x: 7 * k, y: 27 * k))
            dome.addCurve(to: CGPoint(x: 25 * k, y: 7 * k), control1: CGPoint(x: 7 * k, y: 13 * k), control2: CGPoint(x: 15 * k, y: 7 * k))
            dome.addCurve(to: CGPoint(x: 43 * k, y: 27 * k), control1: CGPoint(x: 35 * k, y: 7 * k), control2: CGPoint(x: 43 * k, y: 13 * k))
            dome.closeSubpath()
            context.fill(dome, with: .color(color))
            var knit = Path()
            let stitches: [(CGPoint, CGPoint)] = [
                (CGPoint(x: 15, y: 11.5), CGPoint(x: 18, y: 26.5)), (CGPoint(x: 25, y: 7), CGPoint(x: 25, y: 27)), (CGPoint(x: 35, y: 11.5), CGPoint(x: 32, y: 26.5))
            ]
            for (top, bottom) in stitches {
                knit.move(to: CGPoint(x: top.x * k, y: top.y * k))
                knit.addLine(to: CGPoint(x: bottom.x * k, y: bottom.y * k))
            }
            context.stroke(knit, with: .color(.black.opacity(0.22)), lineWidth: 2 * k)
            let brim = Path(roundedRect: CGRect(x: 4 * k, y: 24 * k, width: 42 * k, height: 10 * k), cornerRadius: 5 * k)
            context.fill(brim, with: .color(.white))
            context.stroke(brim, with: .color(snowLine), lineWidth: 0.8 * k)
            let pompom = Path(ellipseIn: CGRect(x: 19 * k, y: 0.2 * k, width: 12 * k, height: 12 * k))
            context.fill(pompom, with: .color(.white))
            context.stroke(pompom, with: .color(snowLine), lineWidth: 0.8 * k)
        }
    }
}

/// Moves along fixed stops as `progress` runs from 0 to 1: used for hopping into the queue and into the shop.
struct BusinessWalk: ViewModifier, Animatable {
    struct Stop { let at: Double, x: Double, y: Double, scale: Double, opacity: Double }

    var progress: Double
    let stops: [Stop]

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    /// Hops in from the right edge and stops at the end of the queue.
    static let joinQueue = [
        Stop(at: 0, x: 150, y: 0, scale: 1, opacity: 0), Stop(at: 0.15, x: 128, y: -8, scale: 1, opacity: 1),
        Stop(at: 0.25, x: 105, y: -13, scale: 1, opacity: 1), Stop(at: 0.45, x: 66, y: 0, scale: 1, opacity: 1),
        Stop(at: 0.65, x: 28, y: -10, scale: 1, opacity: 1), Stop(at: 0.85, x: 0, y: 0, scale: 1, opacity: 1),
        Stop(at: 1, x: 0, y: 0, scale: 1, opacity: 1)
    ]
    /// Steps up to the door and disappears inside.
    static let enterShop = [
        Stop(at: 0, x: 0, y: 0, scale: 1, opacity: 1), Stop(at: 0.3, x: -18, y: -10, scale: 1, opacity: 1),
        Stop(at: 0.55, x: -40, y: -6, scale: 1, opacity: 1), Stop(at: 0.75, x: -46, y: -14, scale: 0.8, opacity: 1),
        Stop(at: 1, x: -46, y: -18, scale: 0.6, opacity: 0)
    ]

    func body(content: Content) -> some View {
        let next = stops.first { $0.at >= progress } ?? stops[stops.count - 1]
        let last = stops.last { $0.at <= progress } ?? stops[0]
        let span = next.at - last.at, t = span > 0 ? (progress - last.at) / span : 0
        func mix(_ value: KeyPath<Stop, Double>) -> Double { last[keyPath: value] + (next[keyPath: value] - last[keyPath: value]) * t }
        return content
            .scaleEffect(mix(\.scale))
            .offset(x: mix(\.x), y: mix(\.y))
            .opacity(mix(\.opacity))
    }
}
