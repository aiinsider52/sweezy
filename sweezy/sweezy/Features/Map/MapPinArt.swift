import SwiftUI
import UIKit

/// How a pin looks. Equal styles share one drawn image.
struct MapPinStyle: Hashable {
    enum Kind: Hashable {
        /// A place whose address was checked against its own site or open data.
        case verified
        /// A page its owner runs in Sweezy: a little shop front instead of a drop.
        case business
        case highlight
        case market
    }

    var symbol: String
    var swatch: JourneyCategorySwatch
    var kind: Kind = .verified
    var isClosed = false
    var isUkrainian = false
}

/// Draws pins and group rings once and keeps the images, so panning the map never redraws them.
@MainActor
enum MapPinArt {
    private struct PinKey: Hashable {
        let style: MapPinStyle
        let chosen: Bool
        let snow: Bool
    }

    private struct RingKey: Hashable {
        let count: Int
        let slices: [JourneyCategorySwatch]
        let dark: Bool
    }

    private static var pins: [PinKey: UIImage] = [:]
    private static var rings: [RingKey: UIImage] = [:]

    static let ink = UIColor(red: 0.067, green: 0.067, blue: 0.063, alpha: 1)
    static let lime = UIColor(red: 0.78, green: 1, blue: 0.02, alpha: 1)
    private static let light = UITraitCollection(userInterfaceStyle: .light)
    /// Room for the shadow and the snow around the shape.
    static let margin: CGFloat = 6

    static func pin(_ style: MapPinStyle, chosen: Bool, snow: Bool) -> UIImage {
        let key = PinKey(style: style, chosen: chosen, snow: snow)
        if let ready = pins[key] { return ready }
        let image = style.kind == .business ? shopFront(style, chosen: chosen, snow: snow) : drop(style, chosen: chosen, snow: snow)
        pins[key] = image
        return image
    }

    // MARK: Drop

    private static func drop(_ style: MapPinStyle, chosen: Bool, snow: Bool) -> UIImage {
        let scale: CGFloat = chosen ? 1.3 : 1
        let size = CGSize(width: 36 * scale + margin * 2, height: 44 * scale + margin * 2)
        let market = style.kind == .market
        let paper: UIColor, glyph: UIColor
        switch (chosen, market) {
        case (true, true): (paper, glyph) = (lime, ink)
        case (true, false), (false, true): (paper, glyph) = (ink, lime)
        default:
            paper = style.isClosed ? .white : UIColor(style.swatch.fill).resolvedColor(with: light)
            glyph = style.isClosed ? UIColor(white: 0.42, alpha: 1) : UIColor(style.swatch.ink).resolvedColor(with: light)
        }
        return UIGraphicsImageRenderer(size: size).image { context in
            let canvas = context.cgContext
            canvas.translateBy(x: margin, y: margin)
            canvas.scaleBy(x: scale, y: scale)
            let shape = UIBezierPath()
            shape.move(to: CGPoint(x: 18, y: 42.5))
            shape.addLine(to: CGPoint(x: 12, y: 33.2))
            shape.addArc(withCenter: CGPoint(x: 18, y: 18.37), radius: 16,
                         startAngle: 112 * .pi / 180, endAngle: 68 * .pi / 180, clockwise: true)
            shape.close()
            shape.lineJoinStyle = .round

            canvas.saveGState()
            canvas.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.28).cgColor)
            UIColor.white.setFill()
            shape.fill()
            canvas.restoreGState()

            shape.lineWidth = 5
            UIColor.white.setStroke()
            shape.stroke()
            paper.setFill()
            shape.fill()
            if style.isClosed && !chosen {
                shape.lineWidth = 1.6
                shape.setLineDash([3, 2.6], count: 2, phase: 0)
                UIColor(white: 0.55, alpha: 1).setStroke()
                shape.stroke()
            }
            draw(symbol: style.symbol, color: glyph, in: CGRect(x: 8, y: 8.4, width: 20, height: 20), weight: market ? .bold : .semibold)
            if style.isUkrainian && !market { flag(at: CGPoint(x: 30, y: 6.5)) }
            if snow { cap(in: canvas, width: 36) }
        }
    }

    // MARK: Shop front

    private static func shopFront(_ style: MapPinStyle, chosen: Bool, snow: Bool) -> UIImage {
        let scale: CGFloat = chosen ? 1.25 : 1
        let size = CGSize(width: 42 * scale + margin * 2, height: 48 * scale + margin * 2)
        return UIGraphicsImageRenderer(size: size).image { context in
            let canvas = context.cgContext
            canvas.translateBy(x: margin, y: margin)
            canvas.scaleBy(x: scale, y: scale)
            let wall = UIBezierPath()
            wall.move(to: CGPoint(x: 5, y: 8))
            wall.addLine(to: CGPoint(x: 37, y: 8))
            wall.addLine(to: CGPoint(x: 37, y: 34))
            wall.addQuadCurve(to: CGPoint(x: 32, y: 39), controlPoint: CGPoint(x: 37, y: 39))
            wall.addLine(to: CGPoint(x: 25.5, y: 39))
            wall.addLine(to: CGPoint(x: 21, y: 46.5))
            wall.addLine(to: CGPoint(x: 16.5, y: 39))
            wall.addLine(to: CGPoint(x: 10, y: 39))
            wall.addQuadCurve(to: CGPoint(x: 5, y: 34), controlPoint: CGPoint(x: 5, y: 39))
            wall.close()
            canvas.saveGState()
            canvas.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.28).cgColor)
            (chosen ? lime : UIColor.white).setFill()
            wall.fill()
            canvas.restoreGState()
            wall.lineWidth = 2
            wall.lineJoinStyle = .round
            ink.setStroke()
            wall.stroke()
            for index in 0..<5 {
                let left = 3 + CGFloat(index) * 7.2
                let stripe = UIBezierPath(roundedRect: CGRect(x: left, y: 4, width: 7.2, height: 12.6),
                                          byRoundingCorners: [.bottomLeft, .bottomRight], cornerRadii: CGSize(width: 3.6, height: 3.6))
                (index.isMultiple(of: 2) ? ink : (chosen ? UIColor.white : lime)).setFill()
                stripe.fill()
            }
            draw(symbol: style.symbol, color: ink, in: CGRect(x: 12.5, y: 18.5, width: 17, height: 17), weight: .semibold)
            if snow { cap(in: canvas, width: 42) }
        }
    }

    // MARK: Group ring

    /// A ring in the colours of the places inside, with their number in the middle.
    static func ring(count: Int, slices: [JourneyCategorySwatch], dark: Bool) -> UIImage {
        let key = RingKey(count: count, slices: slices, dark: dark)
        if let ready = rings[key] { return ready }
        let diameter: CGFloat = count > 99 ? 58 : (count > 19 ? 52 : 46)
        let side = diameter + margin * 2
        let core = dark ? UIColor(red: 0.106, green: 0.114, blue: 0.102, alpha: 1) : UIColor.white
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let canvas = context.cgContext
            let center = CGPoint(x: side / 2, y: side / 2)
            let disc = UIBezierPath(arcCenter: center, radius: diameter / 2 + 2, startAngle: 0, endAngle: .pi * 2, clockwise: true)
            canvas.saveGState()
            canvas.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: UIColor.black.withAlphaComponent(0.28).cgColor)
            core.setFill()
            disc.fill()
            canvas.restoreGState()
            let step = CGFloat.pi * 2 / CGFloat(max(slices.count, 1))
            let gap: CGFloat = slices.count > 1 ? 0.09 : 0
            for (index, slice) in slices.enumerated() {
                let start = -CGFloat.pi / 2 + CGFloat(index) * step
                let arc = UIBezierPath(arcCenter: center, radius: diameter / 2 - 2, startAngle: start + gap / 2, endAngle: start + step - gap / 2, clockwise: true)
                arc.lineWidth = 4
                UIColor(dark ? slice.fill : slice.ink).resolvedColor(with: light).setStroke()
                arc.stroke()
            }
            let text = "\(count)" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: count > 99 ? 17 : 16, weight: .heavy),
                .foregroundColor: dark ? UIColor.white : ink
            ]
            let box = text.size(withAttributes: attributes)
            text.draw(at: CGPoint(x: center.x - box.width / 2, y: center.y - box.height / 2), withAttributes: attributes)
        }
        rings[key] = image
        return image
    }

    // MARK: Parts

    private static func draw(symbol: String, color: UIColor, in box: CGRect, weight: UIImage.SymbolWeight) {
        let configuration = UIImage.SymbolConfiguration(pointSize: box.height * 0.76, weight: weight)
        guard let glyph = UIImage(systemName: symbol, withConfiguration: configuration)?.withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        let fit = min(box.width / glyph.size.width, box.height / glyph.size.height, 1)
        let size = CGSize(width: glyph.size.width * fit, height: glyph.size.height * fit)
        glyph.draw(in: CGRect(x: box.midX - size.width / 2, y: box.midY - size.height / 2, width: size.width, height: size.height))
    }

    /// A small blue and yellow badge on places run by or for Ukrainians.
    private static func flag(at center: CGPoint) {
        let radius: CGFloat = 5
        UIColor.white.setFill()
        UIBezierPath(arcCenter: center, radius: radius + 1.6, startAngle: 0, endAngle: .pi * 2, clockwise: true).fill()
        UIColor(red: 0, green: 0.36, blue: 0.73, alpha: 1).setFill()
        UIBezierPath(arcCenter: center, radius: radius, startAngle: .pi, endAngle: 0, clockwise: true).fill()
        UIColor(red: 1, green: 0.84, blue: 0, alpha: 1).setFill()
        UIBezierPath(arcCenter: center, radius: radius, startAngle: 0, endAngle: .pi, clockwise: true).fill()
    }

    private static func cap(in canvas: CGContext, width: CGFloat) {
        canvas.saveGState()
        canvas.translateBy(x: (width - 36) / 2, y: width > 36 ? 0.4 : -1.4)
        canvas.scaleBy(x: 1, y: 0.8)
        let snow = UIBezierPath()
        snow.move(to: CGPoint(x: 6.5, y: 11.5))
        snow.addCurve(to: CGPoint(x: 18, y: 1.8), controlPoint1: CGPoint(x: 7, y: 5.5), controlPoint2: CGPoint(x: 12, y: 1.8))
        snow.addCurve(to: CGPoint(x: 29.5, y: 11.5), controlPoint1: CGPoint(x: 24, y: 1.8), controlPoint2: CGPoint(x: 29, y: 5.5))
        var x: CGFloat = 29.5
        for (index, width) in [CGFloat(4), 4.2, 4.6, 4.1, 6.1].enumerated() {
            let drop: CGFloat = index.isMultiple(of: 2) ? 14 : 12.9
            snow.addCurve(to: CGPoint(x: x - width, y: 11.5), controlPoint1: CGPoint(x: x - width * 0.25, y: drop), controlPoint2: CGPoint(x: x - width * 0.75, y: drop))
            x -= width
        }
        snow.close()
        UIColor.white.setFill()
        snow.fill()
        snow.lineWidth = 0.7
        UIColor(red: 0.79, green: 0.835, blue: 0.855, alpha: 1).setStroke()
        snow.stroke()
        canvas.restoreGState()
    }
}
