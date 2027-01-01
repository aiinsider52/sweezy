import SwiftUI
import UIKit

/// Motion shared by the tax and health insurance screens.
///
/// One idea runs through it: the black button swells into the answer card, the card curls up into a roll,
/// and the roll unrolls the road. Everything moves with transforms and opacity only, plays once and then rests.
enum PaperworkMotion {
    static let arrive = Animation.spring(response: 0.46, dampingFraction: 0.76)
    static let morph = Animation.spring(response: 0.5, dampingFraction: 0.82)
    static let pop = Animation.spring(response: 0.38, dampingFraction: 0.55)
    /// The black shape that travels between the steps.
    static let ink = "paperwork.ink"

    /// The old page steps back quickly, so the new one never waits for it.
    static let page = AnyTransition.asymmetric(
        insertion: .identity,
        removal: .scale(scale: 0.94).combined(with: .opacity).animation(.easeIn(duration: 0.15))
    )
}

// MARK: - Arriving

/// Brings one element in after the ones before it.
private struct PaperworkArrival: ViewModifier {
    let offset: CGSize
    let tilt: Double
    let scale: CGFloat
    let delay: Double
    let animation: Animation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHere = false

    func body(content: Content) -> some View {
        let rests = isHere || reduceMotion
        content
            .scaleEffect(rests ? 1 : scale)
            .rotationEffect(.degrees(rests ? 0 : tilt))
            .offset(rests ? .zero : offset)
            .opacity(rests ? 1 : 0)
            .onAppear {
                guard !isHere else { return }
                withAnimation(animation.delay(delay)) { isHere = true }
            }
    }
}

extension View {
    /// Slides in from the side the person is heading to, one after another.
    func paperworkSlidesIn(_ order: Int, forward: Bool = true, after delay: Double = 0) -> some View {
        modifier(PaperworkArrival(offset: CGSize(width: forward ? 90 : -90, height: 0), tilt: forward ? 3 : -3, scale: 0.96,
                                  delay: 0.06 + delay + Double(order) * 0.05, animation: PaperworkMotion.arrive))
    }

    func paperworkRises(_ order: Int = 0, after delay: Double = 0) -> some View {
        modifier(PaperworkArrival(offset: CGSize(width: 0, height: 46), tilt: 0, scale: 0.97,
                                  delay: delay + Double(order) * 0.06, animation: PaperworkMotion.arrive))
    }

    /// Lands like a sheet of paper dealt onto the table.
    func paperworkDealt(_ order: Int) -> some View {
        modifier(PaperworkArrival(offset: CGSize(width: order.isMultiple(of: 2) ? -30 : 30, height: 120), tilt: order.isMultiple(of: 2) ? -9 : 9, scale: 0.9,
                                  delay: 0.08 + Double(order) * 0.045, animation: PaperworkMotion.arrive))
    }

    func paperworkPops(after delay: Double = 0, from offset: CGSize = .zero) -> some View {
        modifier(PaperworkArrival(offset: offset, tilt: 0, scale: 0.2, delay: delay, animation: PaperworkMotion.pop))
    }

    /// Lets the details grow out of the thing that was tapped. Older systems keep the usual push or sheet.
    @ViewBuilder
    func paperworkZoomSource(_ id: String, in namespace: Namespace.ID, cornerRadius: CGFloat = 32) -> some View {
        if #available(iOS 18.0, *) {
            matchedTransitionSource(id: id, in: namespace) { $0.clipShape(.rect(cornerRadius: cornerRadius)) }
        } else {
            self
        }
    }

    @ViewBuilder
    func paperworkZoom(from id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { navigationTransition(.zoom(sourceID: id, in: namespace)) } else { self }
    }
}

/// A calendar page that falls into place from its top edge.
private struct PaperworkFlip: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHere = false

    func body(content: Content) -> some View {
        let rests = isHere || reduceMotion
        content
            .rotation3DEffect(.degrees(rests ? 0 : -96), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.6)
            .opacity(rests ? 1 : 0)
            .onAppear {
                guard !isHere else { return }
                withAnimation(.spring(response: 0.55, dampingFraction: 0.52).delay(delay)) { isHere = true }
            }
    }
}

extension View {
    func paperworkFlips(after delay: Double) -> some View { modifier(PaperworkFlip(delay: delay)) }
}

/// A value that grows from zero once, for rings, bars and counters.
struct PaperworkGrowing<Content: View>: View {
    var after: Double = 0
    var animation: Animation = .easeOut(duration: 0.8)
    @ViewBuilder let content: (_ progress: Double) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = 0.0

    var body: some View {
        content(reduceMotion ? 1 : progress)
            .onAppear {
                guard progress == 0 else { return }
                withAnimation(animation.delay(after)) { progress = 1 }
            }
    }
}

/// Counts through whole numbers while its value is animated.
struct PaperworkCounter: View, Animatable {
    var value: Double
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View { Text(verbatim: "\(Int(value.rounded()))").monospacedDigit() }
}

/// The mascot, unpacked in the background and at the size it is shown in.
/// The originals are large, and unpacking one in the middle of a transition makes it stutter.
struct PaperworkMascot: View {
    let pose: SweezyCompanionPose
    let size: CGFloat

    private static let ready = NSCache<NSString, UIImage>()
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    var body: some View {
        Group {
            let name = festiveDecor && FestiveSeason.isSeasonNow ? pose.winterAssetName : pose.assetName
            if let image = Self.ready.object(forKey: name as NSString) {
                Image(uiImage: image).resizable()
            } else {
                Image(name).resizable()
            }
        }
        .scaledToFit()
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static func prepare(_ poses: [SweezyCompanionPose], size: CGFloat) async {
        let pixels = size * UITraitCollection.current.displayScale
        for name in poses.map({ FestiveSeason.isActiveNow ? $0.winterAssetName : $0.assetName }) where ready.object(forKey: name as NSString) == nil {
            guard let original = UIImage(named: name) else { continue }
            let side = pixels / original.scale
            guard let image = await original.byPreparingThumbnail(ofSize: CGSize(width: side, height: side)) else { continue }
            ready.setObject(image, forKey: name as NSString)
        }
    }
}

/// The black shape that is a button, a card and a roll in turn. The same radius suits all three.
struct PaperworkInk: View {
    var body: some View { RoundedRectangle(cornerRadius: 32, style: .circular).fill(PaperworkStyle.ink) }
}

// MARK: - The road

/// Where the road goes. The labels, the drawn road and the roll all read it, so they cannot drift apart.
struct RoadGeometry: Equatable {
    var count: Int
    var rowHeight: CGFloat
    var inset: CGFloat
    var size: CGSize

    /// One stretch of road as short straight pieces with the distance covered at each of them.
    struct Bend {
        let points: [CGPoint]
        let distances: [CGFloat]
        var length: CGFloat { distances.last ?? 0 }

        init(from start: CGPoint, _ control1: CGPoint, _ control2: CGPoint, to end: CGPoint) {
            var points: [CGPoint] = [], distances: [CGFloat] = []
            for step in 0...40 {
                let t = CGFloat(step) / 40, u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                let point = CGPoint(x: a * start.x + b * control1.x + c * control2.x + d * end.x, y: a * start.y + b * control1.y + c * control2.y + d * end.y)
                distances.append((distances.last ?? 0) + (points.last.map { hypot(point.x - $0.x, point.y - $0.y) } ?? 0))
                points.append(point)
            }
            self.points = points
            self.distances = distances
        }

        func point(at distance: CGFloat) -> CGPoint {
            guard let index = distances.firstIndex(where: { $0 >= distance }) else { return points[points.count - 1] }
            guard index > 0 else { return points[0] }
            let part = (distance - distances[index - 1]) / max(distances[index] - distances[index - 1], 0.0001)
            let a = points[index - 1], b = points[index]
            return CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part)
        }
    }

    func stop(_ index: Int) -> CGPoint {
        CGPoint(x: index.isMultiple(of: 2) ? inset : size.width - inset, y: rowHeight * (CGFloat(index) + 0.5))
    }

    /// One bend between two stops each, then the way out at the bottom.
    var bends: [Bend] {
        guard count > 0 else { return [] }
        var result: [Bend] = []
        for index in 1..<max(count, 1) {
            let from = stop(index - 1), to = stop(index), pull = rowHeight * 0.66
            result.append(Bend(from: from, CGPoint(x: from.x, y: from.y + pull), CGPoint(x: to.x, y: to.y - pull), to: to))
        }
        let last = stop(count - 1)
        let endX = (count - 1).isMultiple(of: 2) ? last.x + 46 : last.x - 46
        result.append(Bend(from: last, CGPoint(x: last.x, y: last.y + 80), CGPoint(x: endX, y: last.y + 90), to: CGPoint(x: endX, y: size.height + 30)))
        return result
    }

    /// Straight pieces instead of curves: Core Animation measures curves in its own way, and the roll would run ahead of the road.
    var path: CGPath {
        let path = CGMutablePath()
        path.addLines(between: bends.enumerated().flatMap { index, bend in index == 0 ? bend.points : Array(bend.points.dropFirst()) })
        return path
    }
}

/// When the road reaches each stop. It moves in hops: quick between two stops, a beat at each of them.
struct RoadTimeline {
    static let start = 0.36
    static let hop = 0.31
    static let exit = 0.4

    static func arrival(at stop: Int) -> Double { start + Double(stop) * hop }
    static func end(stops: Int) -> Double { arrival(at: max(stops - 1, 0)) + exit }

    struct Frame: Equatable {
        /// 0...1 of the whole run.
        let time: Double
        /// 0...1 of the road's length.
        let distance: Double
        let point: CGPoint
    }

    /// Matching time, length and position, so the roll always sits exactly at the end of the drawn road.
    static func frames(for geometry: RoadGeometry, steps: Int = 14) -> [Frame] {
        let bends = geometry.bends
        let total = bends.reduce(0) { $0 + $1.length }
        guard total > 0 else { return [] }
        let hops = Double(bends.count - 1)
        let duration = hops * hop + exit
        var frames: [Frame] = [], done: CGFloat = 0
        for (index, bend) in bends.enumerated() {
            let isExit = index == bends.count - 1
            for step in (index == 0 ? 0 : 1)...steps {
                let t = Double(step) / Double(steps)
                let eased = isExit ? 1 - pow(1 - t, 2) : 0.25 * t + 0.75 * t * t * (3 - 2 * t)
                let along = bend.length * CGFloat(eased)
                frames.append(Frame(
                    time: (Double(index) * hop + t * (isExit ? exit : hop)) / duration,
                    distance: Double((done + along) / total),
                    point: bend.point(at: along)
                ))
            }
            done += bend.length
        }
        return frames
    }
}

/// The road as Core Animation layers. The system draws the whole run by itself, so the app's main thread stays free.
struct UnrollingRoad: UIViewRepresentable {
    let count: Int
    let rowHeight: CGFloat
    let inset: CGFloat
    let plays: Bool
    var isSnowy = false

    func makeUIView(context: Context) -> RoadView { RoadView(plays: plays) }

    func updateUIView(_ view: RoadView, context: Context) {
        view.configure(count: count, rowHeight: rowHeight, inset: inset)
        view.isSnowy = isSnowy
    }

    final class RoadView: UIView {
        /// Cuts the road at the bottom edge. The rings stay outside of it, so they can spread over the margins.
        private let surface = CALayer()
        /// Snow swept to both sides of the road from December to the first week of January.
        private let bank = CAShapeLayer(), snow = CAShapeLayer()
        private let road = CAShapeLayer(), line = CAShapeLayer()
        private let roll = CAShapeLayer(), spiral = CAShapeLayer()
        private var rings: [CAShapeLayer] = []
        private var geometry: RoadGeometry?
        private var count = 0, rowHeight: CGFloat = 0, inset: CGFloat = 0
        private var shouldPlay: Bool
        var isSnowy = false {
            didSet { [bank, snow].forEach { $0.isHidden = !isSnowy } }
        }

        init(plays: Bool) {
            shouldPlay = plays
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            surface.masksToBounds = true
            layer.addSublayer(surface)
            // Round dashes that overlap make the lumpy edge of swept snow.
            bank.lineWidth = 58
            snow.lineWidth = 51
            [bank, snow].forEach { $0.lineCap = .round; $0.lineDashPattern = [0.1, 24] }
            road.lineWidth = 38
            line.lineWidth = 3
            line.lineDashPattern = [12, 12]
            [bank, snow, road, line].forEach { $0.fillColor = nil; $0.lineJoin = .round; surface.addSublayer($0) }
            [bank, snow].forEach { $0.isHidden = true }

            roll.path = CGPath(ellipseIn: CGRect(x: -32, y: -32, width: 64, height: 64), transform: nil)
            spiral.path = Self.spiralPath
            spiral.fillColor = nil
            spiral.lineWidth = 3
            spiral.lineCap = .round
            roll.addSublayer(spiral)
            roll.opacity = 0
            surface.addSublayer(roll)
            registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RoadView, _) in view.paint() }
            paint()
        }

        required init?(coder: NSCoder) { nil }

        func configure(count: Int, rowHeight: CGFloat, inset: CGFloat) {
            guard (count, rowHeight, inset) != (self.count, self.rowHeight, self.inset) else { return }
            (self.count, self.rowHeight, self.inset) = (count, rowHeight, inset)
            setNeedsLayout()
        }

        private func paint() {
            let ink = UIColor(PaperworkStyle.ink).resolvedColor(with: traitCollection).cgColor
            let lime = UIColor(JourneyVisual.lime).resolvedColor(with: traitCollection).cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // The step names overlap the banks, so at night the snow stays dark enough to read white text on it.
            let isNight = traitCollection.userInterfaceStyle == .dark
            bank.strokeColor = (isNight ? UIColor(red: 0.31, green: 0.36, blue: 0.38, alpha: 1) : UIColor(red: 0.865, green: 0.905, blue: 0.94, alpha: 1)).cgColor
            snow.strokeColor = (isNight ? UIColor(red: 0.19, green: 0.23, blue: 0.245, alpha: 1) : .white).cgColor
            road.strokeColor = ink
            roll.fillColor = ink
            line.strokeColor = lime
            spiral.strokeColor = lime
            rings.forEach { $0.strokeColor = lime }
            CATransaction.commit()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let next = RoadGeometry(count: count, rowHeight: rowHeight, inset: inset, size: bounds.size)
            guard next != geometry, count > 0, bounds.width > inset * 2 else { return }
            geometry = next
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let path = next.path
            surface.frame = bounds
            [bank, snow, road, line].forEach { $0.frame = bounds; $0.path = path }
            CATransaction.commit()
            if shouldPlay {
                shouldPlay = false
                play(next)
            }
        }

        private func play(_ geometry: RoadGeometry) {
            let frames = RoadTimeline.frames(for: geometry)
            let begin = CACurrentMediaTime() + RoadTimeline.start
            let duration = RoadTimeline.end(stops: count) - RoadTimeline.start
            let times = frames.map { NSNumber(value: $0.time) }

            func run(_ keyPath: String, _ values: [Any], on layer: CALayer, after delay: Double = 0) {
                let animation = CAKeyframeAnimation(keyPath: keyPath)
                animation.values = values
                animation.keyTimes = times
                animation.duration = duration
                animation.beginTime = begin + delay
                animation.fillMode = .backwards
                animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                layer.add(animation, forKey: keyPath)
            }

            [bank, snow, road].forEach { run("strokeEnd", frames.map(\.distance), on: $0) }
            // The markings are painted a moment after the asphalt.
            run("strokeEnd", frames.map(\.distance), on: line, after: 0.1)
            run("position", frames.map { NSValue(cgPoint: $0.point) }, on: roll)
            // The roll gets thinner as the road leaves it.
            run("transform.scale", frames.map { 1 - 0.38 * $0.distance }, on: roll)
            run("opacity", frames.map { _ in 1 }, on: roll)
            run("transform.rotation.z", frames.map { $0.distance * .pi * 9 }, on: spiral)

            for index in 0..<count { ring(at: geometry.stop(index), begin: begin + Double(index) * RoadTimeline.hop) }
        }

        /// A lime ring spreads from a stop when the road gets there.
        private func ring(at point: CGPoint, begin: Double) {
            let ring = CAShapeLayer()
            ring.path = CGPath(ellipseIn: CGRect(x: -32, y: -32, width: 64, height: 64), transform: nil)
            ring.position = point
            ring.fillColor = nil
            ring.strokeColor = line.strokeColor
            ring.lineWidth = 8
            ring.opacity = 0
            layer.addSublayer(ring)
            rings.append(ring)
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.9
            grow.toValue = 1.9
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            let group = CAAnimationGroup()
            group.animations = [grow, fade]
            group.duration = 0.5
            group.beginTime = begin
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ring.add(group, forKey: "ring")
        }

        private static let spiralPath: CGPath = {
            let path = CGMutablePath()
            for step in 0...60 {
                let part = CGFloat(step) / 60, angle = part * .pi * 4, radius = 5 + part * 19
                let point = CGPoint(x: cos(angle) * radius, y: sin(angle) * radius)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            return path
        }()
    }
}
