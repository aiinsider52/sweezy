import SwiftUI
import UIKit

/// A picture that slowly grows, and shrinks again if asked to. Core Animation moves it on its own: the same zoom
/// as a SwiftUI animation would wake the app on every frame for as long as the picture is on screen, also in the
/// middle of a scroll.
struct SlowZoom<Content: View>: UIViewRepresentable {
    let scale: CGFloat
    let duration: Double
    var anchor = UnitPoint.center
    var repeats = false
    /// Starts the zoom from the beginning each time it turns true.
    let isMoving: Bool
    @ViewBuilder let content: () -> Content

    func makeUIView(context: Context) -> ZoomView {
        ZoomView(content: UIHostingConfiguration(content: content).margins(.all, 0).makeContentView())
    }

    func updateUIView(_ view: ZoomView, context: Context) {
        view.content.configuration = UIHostingConfiguration(content: content).margins(.all, 0)
        view.anchor = anchor
        view.zoom = isMoving ? .init(scale: scale, duration: duration, repeats: repeats) : nil
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ZoomView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    final class ZoomView: UIView {
        struct Zoom: Equatable {
            let scale: CGFloat
            let duration: Double
            let repeats: Bool
        }

        let content: any UIView & UIContentView
        var anchor = UnitPoint.center
        var zoom: Zoom? {
            didSet { if zoom != oldValue { play() } }
        }

        init(content: any UIView & UIContentView) {
            self.content = content
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            clipsToBounds = true
            addSubview(content)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            // The layer zooms around its own anchor, so the anchor moves and the position follows it.
            content.layer.anchorPoint = CGPoint(x: anchor.x, y: anchor.y)
            content.bounds = CGRect(origin: .zero, size: bounds.size)
            content.center = CGPoint(x: bounds.width * anchor.x, y: bounds.height * anchor.y)
        }

        private func play() {
            let reached = content.layer.presentation()?.value(forKeyPath: "transform.scale") as? CGFloat ?? 1
            content.layer.removeAnimation(forKey: "zoom")
            let grow = CABasicAnimation(keyPath: "transform.scale")
            guard let zoom else {
                // Settles back instead of jumping, for example while the next photo slides in.
                guard reached > 1.001 else { return }
                grow.fromValue = reached
                grow.toValue = 1
                grow.duration = 0.7
                grow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                content.layer.add(grow, forKey: "zoom")
                return
            }
            grow.fromValue = 1
            grow.toValue = zoom.scale
            grow.duration = zoom.duration
            grow.timingFunction = CAMediaTimingFunction(name: zoom.repeats ? .easeInEaseOut : .easeOut)
            grow.autoreverses = zoom.repeats
            grow.repeatCount = zoom.repeats ? .infinity : 1
            grow.fillMode = .forwards
            // Otherwise the picture would jump back after a visit to another app.
            grow.isRemovedOnCompletion = false
            content.layer.add(grow, forKey: "zoom")
        }
    }
}
