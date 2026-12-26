import SwiftUI
import UIKit

/// Which lights of the shop are on. A page that is still being filled in stands dark and wakes up part by part.
struct BusinessShopLights: Equatable {
    var sign = false
    var windows = false
    /// How many thirds of the garland glow, 0...3.
    var garland = 0

    static let off = BusinessShopLights()
    static let lit = BusinessShopLights(sign: true, windows: true, garland: 3)
}

/// What hangs on the shop door.
enum BusinessShopDoor {
    case plain, checking, open
}

/// How the building looks for a trade. All pictures share one grid, so the sign, the garland and the door
/// decorations sit in the same place on each of them.
enum BusinessShopLook: String, CaseIterable {
    case store, salon, cafe, workshop, office

    init(_ category: BusinessCategory) {
        switch category {
        case .beauty: self = .salon
        case .food: self = .cafe
        case .repair, .auto, .moving, .cleaning: self = .workshop
        case .health, .legal, .translation, .finance, .education, .it: self = .office
        case .retail, .events, .community, .other: self = .store
        }
    }

    private var asset: String { self == .store ? "business-shop" : "business-shop-\(rawValue)" }
    /// In the snow with the windows lit.
    var lit: String { "\(asset)-on" }
    /// In the snow with the windows dark.
    var dark: String { "\(asset)-off" }
    /// Without snow, for the rest of the year.
    var plain: String { "\(asset)-plain" }
}

/// The owner's business as a little shop: their name on the sign, their trade on the blade sign,
/// their house number by the door. Everything is drawn on the picture's own 900 × 619 grid.
struct BusinessShop: View {
    static let ratio: CGFloat = 619 / 900

    let name: String
    let category: BusinessCategory
    var address: String?
    var lights = BusinessShopLights.lit
    var door = BusinessShopDoor.plain
    var width: CGFloat = 297
    /// The lights flicker on when the shop appears.
    var ignites = false
    /// How long the lights take to come on, in seconds.
    var pace: Double = 1.6

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @State private var glow: Double = 1
    @State private var igniting: BusinessShopLights?

    private var isWinter: Bool { festiveDecor && FestiveSeason.isSeasonNow }
    private var look: BusinessShopLook { BusinessShopLook(category) }
    private var scale: CGFloat { width / 900 }
    private var shown: BusinessShopLights { igniting ?? lights }
    private var windowGlow: Double { shown.windows ? glow : 0 }

    private var signText: String { name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
    private var signSize: CGFloat { min(66, (600 / (CGFloat(max(signText.count, 6)) * 0.69)).rounded()) * scale }

    var body: some View {
        ZStack(alignment: .topLeading) {
            building
                .id(look)
                .transition(.opacity)
            Ellipse()
                .fill(RadialGradient(
                    colors: [Color(red: 1, green: 0.72, blue: 0.27).opacity(0.42), .clear],
                    center: .center, startRadius: 0, endRadius: 320 * scale
                ))
                .frame(width: 640 * scale, height: 90 * scale)
                .offset(x: 120 * scale, y: 560 * scale)
                .opacity(windowGlow)
            sign
            BusinessShopDecor(
                symbol: category.icon,
                swatch: category.swatch,
                garland: shown.garland,
                hasGarland: isWinter,
                door: door,
                hasWreath: isWinter,
                moves: !reduceMotion
            )
            if let number = Self.houseNumber(in: address) {
                Text(number)
                    .font(.system(size: 28 * scale, weight: .heavy))
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(.white)
                    .frame(width: 58 * scale, height: 50 * scale)
                    .background(Color(red: 0.12, green: 0.30, blue: 0.66), in: RoundedRectangle(cornerRadius: 10 * scale))
                    .overlay(RoundedRectangle(cornerRadius: 10 * scale).stroke(.white, lineWidth: 3 * scale))
                    .offset(x: 521 * scale, y: 336 * scale)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .frame(width: width, height: width * Self.ratio, alignment: .topLeading)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: lights)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: look)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.6), value: Self.houseNumber(in: address))
        .task(id: ignites) { if ignites { await ignite() } }
        .environment(\.colorScheme, .light)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var building: some View {
        ZStack {
            if isWinter {
                Image(look.dark).resizable()
                Image(look.lit).resizable().opacity(windowGlow)
            } else {
                Image(look.plain).resizable()
                    .saturation(shown.windows ? 1 : 0.25)
                    .brightness(shown.windows ? 0 : -0.08)
            }
        }
    }

    private var sign: some View {
        Text(signText)
            .font(.system(size: signSize, weight: .black))
            .tracking(-0.01 * signSize)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .foregroundStyle(shown.sign ? Color(red: 1, green: 0.965, blue: 0.86) : Color(red: 0.455, green: 0.47, blue: 0.435))
            .shadow(color: Color(red: 1, green: 0.82, blue: 0.43).opacity(shown.sign ? 0.8 : 0), radius: 13 * scale)
            .frame(width: 620 * scale, height: 82 * scale)
            .offset(x: 138 * scale, y: 92 * scale)
    }

    /// The windows catch first, then the sign, then the garland third by third.
    private func ignite() async {
        guard !reduceMotion else { return }
        glow = 0
        igniting = .off
        defer { igniting = nil; glow = 1 }
        let beat = pace / 1.6
        func wait(_ seconds: Double) async -> Bool {
            do { try await Task.sleep(for: .seconds(seconds * beat)); return true } catch { return false }
        }
        guard await wait(0.3) else { return }
        igniting = BusinessShopLights(windows: true)
        for (value, seconds) in [(0.8, 0.20), (0.1, 0.07), (0.95, 0.15)] {
            withAnimation(.linear(duration: seconds * beat)) { glow = value }
            guard await wait(seconds) else { return }
        }
        withAnimation(.linear(duration: 0.09 * beat)) { glow = 0.3; igniting?.sign = true }
        guard await wait(0.09) else { return }
        withAnimation(.linear(duration: 0.18 * beat)) { glow = 1; igniting?.sign = false }
        guard await wait(0.18) else { return }
        withAnimation(.easeOut(duration: 0.3 * beat)) { igniting?.sign = true }
        for third in 1...3 {
            guard await wait(0.15) else { return }
            igniting?.garland = third
        }
        _ = await wait(0.3)
    }

    /// "Langstrasse 14, 8004 Zürich" → "14".
    static func houseNumber(in address: String?) -> String? {
        guard let street = address?.split(separator: ",").first else { return nil }
        func isNumber(_ word: Substring) -> Bool {
            guard word.count <= 4, let first = word.first, first.isNumber else { return false }
            return word.allSatisfy { (letter: Character) -> Bool in letter.isNumber || letter.isLetter || letter == "/" }
        }
        return street.split(separator: " ").dropFirst().last(where: isNumber).map(String.init)
    }
}

// MARK: - What hangs on the shop

/// Garland, blade sign and the thing on the door as Core Animation layers: they swing and twinkle on their own
/// and cost the main thread nothing.
private struct BusinessShopDecor: UIViewRepresentable {
    let symbol: String
    let swatch: JourneyCategorySwatch
    let garland: Int
    let hasGarland: Bool
    let door: BusinessShopDoor
    let hasWreath: Bool
    let moves: Bool

    func makeUIView(context: Context) -> DecorView { DecorView() }

    func updateUIView(_ view: DecorView, context: Context) {
        view.setTrade(symbol: symbol, swatch: swatch, flips: moves)
        view.setGarland(hasGarland ? garland : nil, moves: moves)
        view.setDoor(door, hasWreath: hasWreath, moves: moves)
    }

    final class DecorView: UIView {
        /// 900 × 619, scaled to the view.
        private let stage = CALayer()
        private let garland = CALayer()
        private var bulbs: [CALayer] = []
        private let blade = CALayer()
        private let tile = CALayer()
        private let glyph = CALayer()
        private let clock = CALayer()
        private let wreath = CALayer()
        private var trade = ""
        private var lit: Int?
        private var twinkles = false

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            stage.anchorPoint = .zero
            stage.bounds = CGRect(x: 0, y: 0, width: 900, height: 619)
            layer.addSublayer(stage)
            drawGarland()
            drawBlade()
            drawClock()
            drawWreath()
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let scale = bounds.width / 900
            stage.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
            CATransaction.commit()
        }

        // MARK: Changing

        func setTrade(symbol: String, swatch: JourneyCategorySwatch, flips: Bool) {
            guard trade != symbol else { return }
            let isFirst = trade.isEmpty
            trade = symbol
            let traits = UITraitCollection(userInterfaceStyle: .light)
            let ink = UIColor(swatch.ink).resolvedColor(with: traits)
            let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 46, weight: .bold))?
                .withTintColor(ink, renderingMode: .alwaysOriginal)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tile.backgroundColor = UIColor(swatch.fill).resolvedColor(with: traits).cgColor
            if let image {
                glyph.contents = UIGraphicsImageRenderer(size: image.size).image { _ in image.draw(at: .zero) }.cgImage
                let side = max(image.size.width, image.size.height), fit = min(1, 62 / side)
                glyph.bounds = CGRect(x: 0, y: 0, width: image.size.width * fit, height: image.size.height * fit)
            }
            CATransaction.commit()
            guard flips, !isFirst else { return }
            let flip = CASpringAnimation(keyPath: "transform.rotation.y")
            flip.fromValue = CGFloat.pi / 2
            flip.toValue = 0
            flip.damping = 11
            flip.stiffness = 170
            flip.duration = flip.settlingDuration
            tile.add(flip, forKey: "flip")
        }

        func setGarland(_ count: Int?, moves: Bool) {
            garland.isHidden = count == nil
            guard count != lit || moves != twinkles else { return }
            if lit == nil || moves != twinkles {
                sway(blade, moves: moves)
                sway(clock, moves: moves)
            }
            lit = count
            twinkles = moves
            CATransaction.begin()
            CATransaction.setAnimationDuration(moves ? 0.5 : 0)
            for (index, group) in bulbs.enumerated() {
                let isOn = index < (count ?? 0)
                group.opacity = isOn ? 1 : 0.2
                group.removeAnimation(forKey: "twinkle")
            }
            CATransaction.commit()
            // Outside the transaction: with something endless in it, it would never be over.
            guard count == 3, moves else { return }
            for (index, group) in bulbs.enumerated() {
                let twinkle = CABasicAnimation(keyPath: "opacity")
                twinkle.fromValue = 1
                twinkle.toValue = 0.4
                twinkle.duration = 1.3
                twinkle.autoreverses = true
                twinkle.repeatCount = .infinity
                twinkle.beginTime = CACurrentMediaTime() + 0.6 + Double(index) * 0.45
                twinkle.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                twinkle.isRemovedOnCompletion = false
                group.add(twinkle, forKey: "twinkle")
            }
        }

        func setDoor(_ door: BusinessShopDoor, hasWreath: Bool, moves: Bool) {
            clock.isHidden = door != .checking
            wreath.isHidden = door != .open || !hasWreath
        }

        private func sway(_ layer: CALayer, moves: Bool) {
            layer.removeAnimation(forKey: "sway")
            guard moves else { return }
            let sway = CABasicAnimation(keyPath: "transform.rotation.z")
            sway.fromValue = -3 * CGFloat.pi / 180
            sway.toValue = 3 * CGFloat.pi / 180
            sway.duration = 3.2
            sway.autoreverses = true
            sway.repeatCount = .infinity
            sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            sway.isRemovedOnCompletion = false
            layer.add(sway, forKey: "sway")
        }

        // MARK: Drawing

        private func shape(_ path: CGPath, fill: UIColor? = nil, stroke: UIColor? = nil, width: CGFloat = 0, dash: [NSNumber]? = nil) -> CAShapeLayer {
            let layer = CAShapeLayer()
            layer.path = path
            layer.fillColor = fill?.cgColor
            layer.strokeColor = stroke?.cgColor
            layer.lineWidth = width
            layer.lineCap = .round
            layer.lineJoin = .round
            layer.lineDashPattern = dash
            if dash != nil { layer.lineCap = .butt }
            layer.contentsScale = 3
            return layer
        }

        private func drawGarland() {
            let width: CGFloat = 704, scallops = 5, sag: CGFloat = 20, bulb: CGFloat = 15
            let segment = width / CGFloat(scallops)
            garland.frame = CGRect(x: 96, y: 186, width: width, height: 62)
            stage.addSublayer(garland)
            let wire = CGMutablePath()
            wire.move(to: CGPoint(x: 0, y: 1))
            for index in 0..<scallops {
                let x = CGFloat(index) * segment
                wire.addQuadCurve(to: CGPoint(x: x + segment, y: 1), control: CGPoint(x: x + segment / 2, y: 1 + 2 * sag))
            }
            garland.addSublayer(shape(wire, stroke: UIColor(red: 0.043, green: 0.047, blue: 0.04, alpha: 0.85), width: 3))
            let lime = UIColor(JourneyVisual.lime), warm = UIColor(red: 1, green: 0.886, blue: 0.627, alpha: 1)
            for third in 0..<3 {
                let halo = CGMutablePath(), limes = CGMutablePath(), warms = CGMutablePath()
                for number in stride(from: third, to: scallops * 3, by: 3) {
                    let t = CGFloat(number % 3 + 1) * 0.25
                    let x = (CGFloat(number / 3) + t) * segment, y = 1 + 4 * sag * t * (1 - t)
                    let body = CGRect(x: x - bulb / 2, y: y + bulb * 0.35, width: bulb, height: bulb * 1.43)
                    if number.isMultiple(of: 2) {
                        limes.addRoundedRect(in: body, cornerWidth: bulb / 2, cornerHeight: bulb / 2)
                        halo.addEllipse(in: CGRect(x: x - bulb * 1.15, y: y + bulb * 1.05 - bulb * 1.15, width: bulb * 2.3, height: bulb * 2.3))
                    } else {
                        warms.addRoundedRect(in: body, cornerWidth: bulb / 2, cornerHeight: bulb / 2)
                    }
                }
                let group = CALayer()
                group.frame = garland.bounds
                group.addSublayer(shape(halo, fill: lime.withAlphaComponent(0.28)))
                group.addSublayer(shape(limes, fill: lime))
                group.addSublayer(shape(warms, fill: warm))
                group.opacity = 0.2
                garland.addSublayer(group)
                bulbs.append(group)
            }
        }

        private func drawBlade() {
            let iron = UIColor(red: 0.09, green: 0.094, blue: 0.10, alpha: 1)
            stage.addSublayer(shape(CGPath(roundedRect: CGRect(x: 806, y: 98, width: 92, height: 8), cornerWidth: 4, cornerHeight: 4, transform: nil), fill: iron))
            // Hangs from its top edge, so it swings like a real sign.
            blade.anchorPoint = CGPoint(x: 0.5, y: 0)
            blade.bounds = CGRect(x: 0, y: 0, width: 104, height: 124)
            blade.position = CGPoint(x: 806 + 52, y: 98)
            stage.addSublayer(blade)
            let hangers = CGMutablePath()
            hangers.addRect(CGRect(x: 26, y: 4, width: 5, height: 14))
            hangers.addRect(CGRect(x: 72, y: 4, width: 5, height: 14))
            blade.addSublayer(shape(hangers, fill: iron))
            tile.frame = CGRect(x: 0, y: 14, width: 104, height: 104)
            tile.cornerRadius = 30
            tile.cornerCurve = .continuous
            tile.borderWidth = 8
            tile.borderColor = iron.cgColor
            blade.addSublayer(tile)
            glyph.position = CGPoint(x: 52, y: 52)
            glyph.minificationFilter = .trilinear
            glyph.contentsGravity = .resizeAspect
            tile.addSublayer(glyph)
        }

        private func drawClock() {
            let ink = UIColor(red: 0.067, green: 0.067, blue: 0.063, alpha: 1)
            clock.anchorPoint = CGPoint(x: 0.5, y: 0)
            clock.bounds = CGRect(x: 0, y: 0, width: 92, height: 120)
            clock.position = CGPoint(x: 604 + 46, y: 312)
            clock.isHidden = true
            stage.addSublayer(clock)
            let strings = CGMutablePath()
            strings.addLines(between: [CGPoint(x: 20, y: 38), CGPoint(x: 46, y: 4), CGPoint(x: 72, y: 38)])
            clock.addSublayer(shape(strings, stroke: ink, width: 4))
            clock.addSublayer(shape(CGPath(roundedRect: CGRect(x: 6, y: 36, width: 80, height: 78), cornerWidth: 20, cornerHeight: 20, transform: nil), fill: UIColor(JourneyVisual.lime), stroke: ink, width: 7))
            let face = CGMutablePath()
            face.addEllipse(in: CGRect(x: 24, y: 53, width: 44, height: 44))
            face.addLines(between: [CGPoint(x: 46, y: 62), CGPoint(x: 46, y: 76), CGPoint(x: 55, y: 82)])
            clock.addSublayer(shape(face, stroke: ink, width: 7))
        }

        private func drawWreath() {
            wreath.frame = CGRect(x: 607, y: 316, width: 86, height: 96)
            wreath.isHidden = true
            stage.addSublayer(wreath)
            let ring = CGPath(ellipseIn: CGRect(x: 13, y: 12, width: 60, height: 60), transform: nil)
            wreath.addSublayer(shape(ring, stroke: UIColor(red: 0.17, green: 0.35, blue: 0.20, alpha: 1), width: 19, dash: [8, 3]))
            wreath.addSublayer(shape(ring, stroke: UIColor(red: 0.24, green: 0.48, blue: 0.28, alpha: 1), width: 10, dash: [5, 6]))
            let berries = CGMutablePath()
            for (x, y) in [(20, 24), (70, 34), (26, 64)] { berries.addEllipse(in: CGRect(x: x - 5, y: y - 5, width: 10, height: 10)) }
            wreath.addSublayer(shape(berries, fill: UIColor(red: 0.91, green: 0.31, blue: 0.23, alpha: 1)))
            let bow = CGMutablePath()
            bow.addLines(between: [CGPoint(x: 43, y: 70), CGPoint(x: 24, y: 60), CGPoint(x: 24, y: 80)])
            bow.closeSubpath()
            bow.addLines(between: [CGPoint(x: 43, y: 70), CGPoint(x: 62, y: 60), CGPoint(x: 62, y: 80)])
            bow.closeSubpath()
            let tails = CGMutablePath()
            tails.addLines(between: [CGPoint(x: 40, y: 72), CGPoint(x: 32, y: 94)])
            tails.addLines(between: [CGPoint(x: 46, y: 72), CGPoint(x: 54, y: 94)])
            let lime = UIColor(JourneyVisual.lime)
            wreath.addSublayer(shape(tails, stroke: lime, width: 6))
            wreath.addSublayer(shape(bow, fill: lime, stroke: lime, width: 6))
        }
    }
}
