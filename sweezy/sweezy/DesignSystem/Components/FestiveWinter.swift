import SwiftUI
import UIKit

// The winter look every page shares from 1 December to 7 January. All of it sits behind the content or on the
// edge of a card, never takes a tap, and goes away with the season or with Settings → "Festive look".

// MARK: - Page background

/// The page colour, and in the season the winter behind it: a garland under the status bar, light snow and hills
/// with fir trees at the bottom.
struct JourneyPageBackground: View {
    /// Pages that hang a garland of their own leave this one out.
    var garland = true
    /// Pages for reading and writing keep still: nothing falls behind the text.
    var isCalm = false

    var body: some View {
        JourneyVisual.pageBackground
            .overlay { FestivePageLayer(garland: garland, isCalm: isCalm) }
            .ignoresSafeArea()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// The same winter without the page colour, for pages with a background of their own. Empty outside the season.
struct FestivePageLayer: View {
    var garland = true
    var isCalm = false
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var place = CGRect.zero

    var body: some View {
        if festiveDecor && FestiveSeason.isSeasonNow {
            FestiveScenery(garland: garland, snows: !isCalm, moves: !reduceMotion, place: place)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { place = $0 }
                .ignoresSafeArea()
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

/// The garland under the clock for pages that cover their status bar: it hangs in front of what scrolls past.
struct FestiveStatusGarland: View {
    static let scallops = 5
    static let sag: CGFloat = 7
    static let height: CGFloat = 24
    /// How far it reaches up into the status bar, so the page's own header stays clear.
    /// A phone with a home button has a status bar just high enough for its clock.
    static var rise: CGFloat { statusBar > 40 ? 14 : 2 }
    private static var statusBar: CGFloat {
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.top ?? 59
    }
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    /// Under a navigation bar the wire runs along the bar's lower edge instead.
    @State private var isBelowBar = false

    var body: some View {
        if festiveDecor && FestiveSeason.isSeasonNow {
            let statusBar = Self.statusBar
            FestiveGarland(scallops: Self.scallops, sag: Self.sag)
                .frame(height: Self.height)
                .onGeometryChange(for: Bool.self) { $0.frame(in: .global).minY > statusBar + 1 } action: { isBelowBar = $0 }
                .offset(y: isBelowBar ? 0 : -Self.rise)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }
}

/// Snow, hills and lights as Core Animation layers. The system moves them on its own, so a page full of snow
/// costs the main thread as much as a plain one.
private struct FestiveScenery: UIViewRepresentable {
    let garland: Bool
    let snows: Bool
    let moves: Bool
    /// Where the page is. A navigation bar that arrives late moves it without changing its size.
    let place: CGRect

    func makeUIView(context: Context) -> SceneryView { SceneryView(garland: garland, snows: snows) }
    func updateUIView(_ view: SceneryView, context: Context) {
        view.moves = moves
        view.place = place
    }

    final class SceneryView: UIView {
        private let backHill = CAShapeLayer(), firs = CAShapeLayer(), frontHill = CAShapeLayer()
        private let snow = CAEmitterLayer()
        private let garland: FestiveGarlandLayer?
        private let snows: Bool
        private var lights: [CALayer] = []
        private var laidOut = CGSize.zero

        var moves = true {
            didSet {
                garland?.twinkles = moves
                guard moves != oldValue else { return }
                letItSnow()
                // The lights on the firs are drawn again, still or glowing.
                laidOut = .zero
                setNeedsLayout()
            }
        }

        var place = CGRect.zero {
            didSet {
                guard place != oldValue else { return }
                DispatchQueue.main.async { [weak self] in self?.hangGarland() }
            }
        }

        init(garland hasGarland: Bool, snows: Bool) {
            self.snows = snows
            garland = hasGarland ? FestiveGarlandLayer(scallops: FestiveStatusGarland.scallops, sag: FestiveStatusGarland.sag) : nil
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            clipsToBounds = true
            [backHill, firs, frontHill].forEach { layer.addSublayer($0) }
            snow.emitterShape = .line
            snow.renderMode = .unordered
            layer.addSublayer(snow)
            if let garland { layer.addSublayer(garland) }
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: SceneryView, _) in view.paint() }
            NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
            paint()
        }

        required init?(coder: NSCoder) { nil }

        @objc private func powerChanged() { DispatchQueue.main.async { [weak self] in self?.letItSnow() } }

        override func layoutSubviews() {
            super.layoutSubviews()
            hangGarland()
            guard bounds.size != laidOut, bounds.width > 0 else { return }
            laidOut = bounds.size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            snow.frame = bounds
            snow.emitterPosition = CGPoint(x: bounds.midX, y: -12)
            snow.emitterSize = CGSize(width: bounds.width * 1.2, height: 1)
            drawHills()
            CATransaction.commit()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            hangGarland()
        }

        /// Right under the status bar, or at the top edge of a sheet, which starts below it.
        private func hangGarland() {
            guard let garland, let window, bounds.width > 0 else { return }
            let start = convert(CGPoint.zero, to: window).y
            // A page below a navigation bar has no status bar of its own: there the wire runs along its top edge.
            let y = start > window.safeAreaInsets.top ? 0 : window.safeAreaInsets.top - start - FestiveStatusGarland.rise
            garland.hang(in: CGRect(x: 0, y: y, width: bounds.width, height: FestiveStatusGarland.height))
        }

        private func drawHills() {
            let w = bounds.width, h = bounds.height
            func hill(_ points: [(CGFloat, CGFloat)]) -> CGPath {
                let path = CGMutablePath()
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
            backHill.path = hill([(0, 128), (0.3, 168), (0.66, 118), (1.02, 156)])
            frontHill.path = hill([(0, 124), (0.22, 104), (0.6, 132), (1.02, 96)])

            let trees: [(x: CGFloat, foot: CGFloat, size: CGFloat)] = [(0.07, 118, 58), (0.17, 112, 40), (0.79, 118, 50), (0.9, 110, 72)]
            let path = CGMutablePath()
            lights.forEach { $0.removeFromSuperlayer() }
            lights = []
            for (index, tree) in trees.enumerated() {
                let foot = CGPoint(x: tree.x * w, y: h - tree.foot)
                for tier in 0..<3 {
                    let part = CGFloat(tier), half = tree.size * (0.34 - part * 0.075), bottom = foot.y - tree.size * part * 0.27
                    path.move(to: CGPoint(x: foot.x - half, y: bottom))
                    path.addQuadCurve(to: CGPoint(x: foot.x, y: bottom - tree.size * 0.46), control: CGPoint(x: foot.x - half * 0.3, y: bottom - tree.size * 0.16))
                    path.addQuadCurve(to: CGPoint(x: foot.x + half, y: bottom), control: CGPoint(x: foot.x + half * 0.3, y: bottom - tree.size * 0.16))
                    path.addQuadCurve(to: CGPoint(x: foot.x - half, y: bottom), control: CGPoint(x: foot.x, y: bottom + tree.size * 0.07))
                    path.closeSubpath()
                }
                for (number, spot) in [(-0.17, 0.08), (0.12, 0.2), (-0.06, 0.4), (0.0, 1.0)].enumerated() {
                    let light = CALayer(), size: CGFloat = number == 3 ? 6 : 4
                    light.bounds = CGRect(x: 0, y: 0, width: size, height: size)
                    light.cornerRadius = size / 2
                    light.position = CGPoint(x: foot.x + tree.size * spot.0, y: foot.y - tree.size * spot.1)
                    let glow = CABasicAnimation(keyPath: "opacity")
                    glow.fromValue = 1
                    glow.toValue = 0.3
                    glow.duration = 1.4
                    glow.autoreverses = true
                    glow.repeatCount = .infinity
                    glow.timeOffset = Double(index) * 0.7 + Double(number) * 0.45
                    glow.isRemovedOnCompletion = false
                    if moves { light.add(glow, forKey: "glow") }
                    layer.insertSublayer(light, above: firs)
                    lights.append(light)
                }
            }
            firs.path = path
            paint()
        }

        private func paint() {
            let isDark = traitCollection.userInterfaceStyle == .dark
            func tone(_ light: UIColor, _ dark: UIColor) -> CGColor { (isDark ? dark : light).cgColor }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            backHill.fillColor = tone(UIColor(red: 0.955, green: 0.963, blue: 0.955, alpha: 1), UIColor(white: 1, alpha: 0.035))
            firs.fillColor = tone(UIColor(red: 0.875, green: 0.905, blue: 0.875, alpha: 1), UIColor(red: 0.12, green: 0.16, blue: 0.125, alpha: 1))
            frontHill.fillColor = tone(UIColor(red: 0.975, green: 0.98, blue: 0.975, alpha: 1), UIColor(red: 0.066, green: 0.075, blue: 0.066, alpha: 1))
            lights.forEach { $0.backgroundColor = UIColor(JourneyVisual.lime).cgColor }
            CATransaction.commit()
            garland?.paint(for: traitCollection)
            letItSnow()
        }

        private func letItSnow() {
            guard snows, moves, !ProcessInfo.processInfo.isLowPowerModeEnabled else {
                snow.emitterCells = nil
                return
            }
            // Snow has been falling for a while when the page opens.
            snow.beginTime = CACurrentMediaTime() - 14
            let isDark = traitCollection.userInterfaceStyle == .dark
            let flake = isDark ? UIColor(white: 1, alpha: 0.5) : UIColor(red: 0.80, green: 0.835, blue: 0.86, alpha: 0.85)
            func cell(_ image: UIImage, _ color: UIColor, rate: Float, scale: CGFloat) -> CAEmitterCell {
                let cell = CAEmitterCell()
                cell.contents = image.cgImage
                cell.contentsScale = image.scale
                cell.color = color.cgColor
                cell.birthRate = rate
                cell.lifetime = 22
                cell.velocity = 44
                cell.velocityRange = 18
                cell.emissionLongitude = .pi
                cell.emissionRange = 0.35
                cell.xAcceleration = 0.6
                cell.spin = 0.4
                cell.spinRange = 0.9
                cell.scale = scale
                cell.scaleRange = scale * 0.45
                return cell
            }
            snow.emitterCells = [
                cell(FestiveFlake.dot, flake, rate: 1.5, scale: 0.55),
                cell(FestiveFlake.star, flake, rate: 0.7, scale: 0.8),
                cell(FestiveFlake.dot, UIColor(JourneyVisual.lime), rate: 0.18, scale: 0.6)
            ]
        }

    }
}

private enum FestiveFlake {
    static let dot = UIGraphicsImageRenderer(size: CGSize(width: 9, height: 9)).image { context in
        UIColor.white.setFill()
        context.cgContext.fillEllipse(in: CGRect(x: 0.5, y: 0.5, width: 8, height: 8))
    }

    /// A six-armed snowflake.
    static let star = UIGraphicsImageRenderer(size: CGSize(width: 18, height: 18)).image { context in
        let canvas = context.cgContext
        canvas.translateBy(x: 9, y: 9)
        canvas.setStrokeColor(UIColor.white.cgColor)
        canvas.setLineWidth(1.4)
        canvas.setLineCap(.round)
        for _ in 0..<6 {
            canvas.move(to: .zero)
            canvas.addLine(to: CGPoint(x: 0, y: -8))
            canvas.move(to: CGPoint(x: -2.4, y: -7))
            canvas.addLine(to: CGPoint(x: 0, y: -4.6))
            canvas.addLine(to: CGPoint(x: 2.4, y: -7))
            canvas.rotate(by: .pi / 3)
        }
        canvas.strokePath()
    }
}

/// Falling flakes for a picture: whiter, faster and closer together than behind a page.
struct FestiveFlakes: UIViewRepresentable {
    let moves: Bool

    func makeUIView(context: Context) -> FlakesView { FlakesView() }
    func updateUIView(_ view: FlakesView, context: Context) { view.moves = moves }

    final class FlakesView: UIView {
        override class var layerClass: AnyClass { CAEmitterLayer.self }
        var moves = false {
            didSet { if moves != oldValue { letItSnow() } }
        }

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            clipsToBounds = true
            NotificationCenter.default.addObserver(self, selector: #selector(powerChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
        }

        required init?(coder: NSCoder) { nil }

        @objc private func powerChanged() { DispatchQueue.main.async { [weak self] in self?.letItSnow() } }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let snow = layer as? CAEmitterLayer else { return }
            snow.emitterShape = .line
            snow.emitterPosition = CGPoint(x: bounds.midX, y: -8)
            snow.emitterSize = CGSize(width: bounds.width * 1.1, height: 1)
        }

        private func letItSnow() {
            guard let snow = layer as? CAEmitterLayer else { return }
            guard moves, !ProcessInfo.processInfo.isLowPowerModeEnabled else {
                snow.emitterCells = nil
                return
            }
            let cell = CAEmitterCell()
            cell.contents = FestiveFlake.dot.cgImage
            cell.contentsScale = FestiveFlake.dot.scale
            cell.color = UIColor(white: 1, alpha: 0.95).cgColor
            cell.birthRate = 9
            cell.lifetime = 7
            cell.velocity = 30
            cell.velocityRange = 14
            cell.emissionLongitude = .pi
            cell.emissionRange = 0.4
            cell.xAcceleration = -1
            cell.scale = 0.42
            cell.scaleRange = 0.24
            snow.emitterCells = [cell]
            // The air is already full of snow when the picture appears.
            snow.beginTime = CACurrentMediaTime() - 7
        }
    }
}

// MARK: - Snow on cards and buttons

/// A drift lying along the top edge. The lumps keep their size on a small button and on a wide card.
struct FestiveSnowDrift: Shape {
    var cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let start = rect.minX + cornerRadius * 0.42, end = rect.maxX - cornerRadius * 0.42
        let count = max(3, Int((end - start) / 34)), step = (end - start) / CGFloat(count)
        // The same uneven heights every time, so nothing jumps when the card is drawn again.
        let tops: [CGFloat] = [5, 8, 6.5, 9, 6, 7.5, 5.5], drops: [CGFloat] = [6, 9.5, 5, 8, 11, 5.5, 7.5]
        let shoulder = min(cornerRadius * 0.16, 6)
        var path = Path()
        path.move(to: CGPoint(x: start, y: rect.minY + shoulder))
        for index in 0..<count {
            let x = start + CGFloat(index) * step
            let up = tops[index % tops.count], isLast = index == count - 1
            path.addCurve(
                to: CGPoint(x: x + step, y: rect.minY + (isLast ? shoulder : -3)),
                control1: CGPoint(x: x + step * 0.2, y: rect.minY - up),
                control2: CGPoint(x: x + step * 0.8, y: rect.minY - up)
            )
        }
        for index in (0..<count).reversed() {
            let x = start + CGFloat(index) * step, down = drops[index % drops.count]
            path.addCurve(
                to: CGPoint(x: x, y: rect.minY + (index == 0 ? shoulder : 3)),
                control1: CGPoint(x: x + step * 0.82, y: rect.minY + down),
                control2: CGPoint(x: x + step * 0.22, y: rect.minY + down)
            )
        }
        path.closeSubpath()
        return path
    }
}

private struct FestiveSnowOnTop: ViewModifier {
    let cornerRadius: CGFloat
    let isOn: Bool
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    func body(content: Content) -> some View {
        content.overlay {
            if isOn && festiveDecor && FestiveSeason.isSeasonNow {
                ZStack {
                    // The shaded underside gives the drift its thickness.
                    FestiveSnowDrift(cornerRadius: cornerRadius)
                        .fill(Color(red: 0.76, green: 0.82, blue: 0.87))
                        .offset(y: 1.8)
                    FestiveSnowDrift(cornerRadius: cornerRadius)
                        .fill(Color.white)
                        .overlay(FestiveSnowDrift(cornerRadius: cornerRadius).stroke(Color(red: 0.80, green: 0.84, blue: 0.88), lineWidth: 0.7))
                }
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    /// Snow along the top edge of a dark or lime card or button in the season.
    func festiveSnow(cornerRadius: CGFloat, when isOn: Bool = true) -> some View {
        modifier(FestiveSnowOnTop(cornerRadius: cornerRadius, isOn: isOn))
    }
}

// MARK: - The mascot's hat

extension SweezyCompanionPose {
    /// Where the hat sits, as parts of the picture: the middle of its brim, its width and its tilt.
    var hat: (x: CGFloat, y: CGFloat, width: CGFloat, tilt: Double) {
        switch self {
        case .celebrate: return (0.415, 0.118, 0.50, -9)
        case .documents: return (0.436, 0.108, 0.36, -9)
        case .guide: return (0.525, 0.128, 0.49, 11)
        case .help: return (0.535, 0.078, 0.50, 4)
        case .people: return (0.505, 0.083, 0.45, 4)
        case .plan: return (0.535, 0.090, 0.47, 9)
        case .welcome: return (0.608, 0.128, 0.54, 10)
        }
    }
}

private struct FestiveHat: ViewModifier {
    let pose: SweezyCompanionPose
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    func body(content: Content) -> some View {
        if festiveDecor && FestiveSeason.isSeasonNow {
            content
                .overlay {
                    GeometryReader { proxy in
                        let hat = pose.hat, width = proxy.size.width * hat.width, height = width * 0.752
                        Image("festive-hat")
                            .resizable()
                            .frame(width: width, height: height)
                            .rotationEffect(.degrees(hat.tilt))
                            // The brim lies a fifth above the bottom of the picture of the hat.
                            .position(x: proxy.size.width * hat.x, y: proxy.size.height * hat.y - height * 0.3)
                    }
                }
                // A little smaller, so the hat stays inside the frame the mascot had without it.
                .scaleEffect(0.86, anchor: .bottom)
        } else {
            content
        }
    }
}

extension View {
    /// Put this on the fitted picture itself, before it gets a frame.
    func festiveHat(_ pose: SweezyCompanionPose) -> some View { modifier(FestiveHat(pose: pose)) }
}
