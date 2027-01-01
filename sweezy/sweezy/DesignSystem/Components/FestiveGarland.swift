import SwiftUI
import UIKit

/// A string of lights hanging in shallow scallops: lime and ink bulbs on a thin wire, slowly twinkling.
/// Decorative only; stands still when Reduce Motion is on.
///
/// Core Animation does the twinkling, so the garland costs the app's main thread nothing while it hangs there.
struct FestiveGarland: UIViewRepresentable {
    var scallops = 4
    var sag: CGFloat = 20
    /// Whether it hangs lower than the status bar: on a sheet, or under a navigation bar, where it goes away.
    var isLow = false

    func makeUIView(context: Context) -> GarlandView { GarlandView(scallops: scallops, sag: sag) }

    func updateUIView(_ view: GarlandView, context: Context) {
        view.garland.twinkles = !context.environment.accessibilityReduceMotion
        view.isLow = isLow
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: GarlandView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: sag + 16)
    }

    final class GarlandView: UIView {
        let garland: FestiveGarlandLayer
        var isLow = false {
            didSet { if isLow != oldValue { DispatchQueue.main.async { [weak self] in self?.makeRoomForTitle() } } }
        }

        init(scallops: Int, sag: CGFloat) {
            garland = FestiveGarlandLayer(scallops: scallops, sag: sag)
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            layer.addSublayer(garland)
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: GarlandView, _) in view.garland.paint(for: view.traitCollection) }
            garland.paint(for: traitCollection)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            garland.hang(in: bounds)
            makeRoomForTitle()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            makeRoomForTitle()
        }

        private func makeRoomForTitle() {
            garland.isHidden = isLow && startsAtNavigationBar
        }
    }
}

extension UIView {
    /// Whether this view begins where a navigation bar ends. The page's title comes right there, so a garland
    /// would hang across it.
    var startsAtNavigationBar: Bool {
        guard let window else { return false }
        let start = convert(CGPoint.zero, to: window).y
        var responder: UIResponder? = self
        while let current = responder {
            if let navigation = current as? UINavigationController, !navigation.isNavigationBarHidden {
                let bar = navigation.navigationBar
                if abs(bar.convert(CGPoint(x: 0, y: bar.bounds.maxY), to: window).y - start) < 4 { return true }
            }
            responder = current.next
        }
        return false
    }
}

/// The garland itself, shared by `FestiveGarland` and the winter page background.
final class FestiveGarlandLayer: CALayer {
    private let scallops: Int
    private let sag: CGFloat
    private let wire = CAShapeLayer()
    private var bulbs: [(socket: CALayer, bulb: CALayer, isLime: Bool)] = []

    var twinkles = true {
        didSet { if twinkles != oldValue { light() } }
    }

    init(scallops: Int, sag: CGFloat) {
        self.scallops = scallops
        self.sag = sag
        super.init()
        wire.fillColor = nil
        wire.lineWidth = 1.2
        addSublayer(wire)
        for number in 0..<(scallops * 3) {
            let socket = CALayer(), bulb = CALayer()
            socket.bounds = CGRect(x: 0, y: 0, width: 4, height: 3)
            bulb.bounds = CGRect(x: 0, y: 0, width: 7, height: 10)
            bulb.cornerRadius = 3.5
            let isLime = number.isMultiple(of: 2)
            if isLime {
                bulb.shadowPath = CGPath(ellipseIn: bulb.bounds.insetBy(dx: -1, dy: -1), transform: nil)
                bulb.shadowOffset = .zero
                bulb.shadowRadius = 4
                bulb.shadowOpacity = 0.9
            }
            addSublayer(socket)
            addSublayer(bulb)
            bulbs.append((socket, bulb, isLime))
        }
        light()
    }

    override init(layer: Any) {
        scallops = 0
        sag = 0
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) { nil }

    /// Places the wire along the top edge of `rect`.
    func hang(in rect: CGRect) {
        guard frame != rect, rect.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = rect
        let segment = rect.width / CGFloat(scallops)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 1))
        for index in 0..<scallops {
            let x = CGFloat(index) * segment
            // A quadratic whose control sits at twice the sag peaks exactly at the sag.
            path.addQuadCurve(to: CGPoint(x: x + segment, y: 1), control: CGPoint(x: x + segment / 2, y: 1 + 2 * sag))
        }
        wire.path = path
        for (number, item) in bulbs.enumerated() {
            let t = CGFloat(number % 3 + 1) * 0.25
            let x = (CGFloat(number / 3) + t) * segment
            let y = 1 + 4 * sag * t * (1 - t)
            item.socket.position = CGPoint(x: x, y: y + 1.5)
            item.bulb.position = CGPoint(x: x, y: y + 7.5)
        }
        CATransaction.commit()
    }

    func paint(for traits: UITraitCollection) {
        let ink = UIColor(JourneyVisual.primaryText).resolvedColor(with: traits)
        let lime = UIColor(JourneyVisual.lime).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wire.strokeColor = ink.withAlphaComponent(0.3).cgColor
        for item in bulbs {
            item.socket.backgroundColor = ink.withAlphaComponent(0.8).cgColor
            item.bulb.backgroundColor = item.isLime ? lime : ink.cgColor
            item.bulb.shadowColor = lime
        }
        CATransaction.commit()
    }

    private func light() {
        for (number, item) in bulbs.enumerated() {
            item.bulb.removeAnimation(forKey: "twinkle")
            guard twinkles else { continue }
            let twinkle = CABasicAnimation(keyPath: "opacity")
            twinkle.fromValue = 1
            twinkle.toValue = item.isLime ? 0.35 : 0.55
            twinkle.duration = 1.2
            twinkle.autoreverses = true
            twinkle.repeatCount = .infinity
            twinkle.timeOffset = Double(number) * 0.37
            twinkle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // Otherwise the lights would stop after a visit to another app.
            twinkle.isRemovedOnCompletion = false
            // A slow fade looks the same at a low frame rate and lets the screen rest.
            twinkle.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
            item.bulb.add(twinkle, forKey: "twinkle")
        }
    }
}

/// A lumpy drift of snow sitting on top of a capsule (the selected tab in the season).
struct FestiveSnowCap: View {
    var body: some View {
        SnowCapShape()
            .fill(Color.white)
            .overlay(SnowCapShape().stroke(Color(red: 0.83, green: 0.85, blue: 0.87), lineWidth: 0.6))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// The drift outline on a 100 × 14 grid, stretched to the frame.
private struct SnowCapShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 100, sy = rect.height / 14
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy) }
        var path = Path()
        path.move(to: p(6, 9))
        path.addCurve(to: p(26, 5), control1: p(10, 3), control2: p(18, 2))
        path.addCurve(to: p(55, 4), control1: p(33, 1), control2: p(45, 0))
        path.addCurve(to: p(86, 4), control1: p(64, 0), control2: p(78, 1))
        path.addCurve(to: p(96, 9), control1: p(92, 3), control2: p(97, 6))
        path.addCurve(to: p(88, 11), control1: p(95, 12), control2: p(91, 12))
        path.addCurve(to: p(77, 11), control1: p(85, 14), control2: p(80, 13))
        path.addCurve(to: p(62, 11), control1: p(72, 14), control2: p(66, 13))
        path.addCurve(to: p(46, 10), control1: p(56, 13), control2: p(50, 12))
        path.addCurve(to: p(30, 11), control1: p(41, 13), control2: p(34, 13))
        path.addCurve(to: p(15, 11), control1: p(25, 13), control2: p(19, 13))
        path.addCurve(to: p(6, 9), control1: p(11, 13), control2: p(5, 12))
        path.closeSubpath()
        return path
    }
}
