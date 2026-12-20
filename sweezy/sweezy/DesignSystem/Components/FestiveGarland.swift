import SwiftUI

/// A string of lights hanging in shallow scallops: lime and ink bulbs on a thin wire, slowly twinkling.
/// Decorative only; stands still when Reduce Motion is on.
struct FestiveGarland: View {
    var scallops = 4
    var sag: CGFloat = 20
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: reduceMotion)) { context in
            Canvas { canvas, size in
                draw(in: &canvas, size: size, time: reduceMotion ? nil : context.date.timeIntervalSinceReferenceDate)
            }
        }
        .frame(height: sag + 16)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func draw(in canvas: inout GraphicsContext, size: CGSize, time: TimeInterval?) {
        let segment = size.width / CGFloat(scallops)
        var wire = Path()
        wire.move(to: CGPoint(x: 0, y: 1))
        for index in 0..<scallops {
            let x0 = CGFloat(index) * segment
            // A quadratic whose control sits at twice the sag peaks exactly at the sag.
            wire.addQuadCurve(to: CGPoint(x: x0 + segment, y: 1), control: CGPoint(x: x0 + segment / 2, y: 1 + 2 * sag))
        }
        canvas.stroke(wire, with: .color(JourneyVisual.primaryText.opacity(0.3)), lineWidth: 1.2)

        for index in 0..<scallops {
            for (offset, t) in [0.25, 0.5, 0.75].enumerated() {
                let number = index * 3 + offset
                let x = CGFloat(index) * segment + segment * CGFloat(t)
                let y = 1 + 2 * sag * CGFloat(t * (1 - t))
                let brightness: Double
                if let time {
                    let phase = (time / 2.4 + Double(number) * 0.154).truncatingRemainder(dividingBy: 1)
                    brightness = 0.35 + 0.65 * (0.5 + 0.5 * cos(phase * 2 * .pi))
                } else {
                    brightness = 1
                }
                let isLime = number.isMultiple(of: 2)
                let color = isLime ? JourneyVisual.lime : JourneyVisual.primaryText
                canvas.fill(Path(CGRect(x: x - 2, y: y, width: 4, height: 3)), with: .color(JourneyVisual.primaryText.opacity(0.8)))
                let bulb = Path(ellipseIn: CGRect(x: x - 3.5, y: y + 2.5, width: 7, height: 10))
                if isLime {
                    canvas.drawLayer { glow in
                        glow.addFilter(.blur(radius: 4))
                        glow.fill(bulb, with: .color(JourneyVisual.lime.opacity(0.8 * brightness)))
                    }
                }
                canvas.fill(bulb, with: .color(color.opacity(isLime ? brightness : 0.55 + 0.45 * brightness)))
            }
        }
    }
}
