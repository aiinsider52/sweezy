#if DEBUG
import SwiftUI

/// Simple shapes in the places of the pictures that do not exist yet: a face, its patches, a room, a desk and an object.
/// Only for tests of the rig. The app never shows it.
@MainActor
enum TrainerDrawnArt {
    static let rig = TrainerRig()

    static func install(for scene: TrainerScene) {
        for (name, image) in images(for: scene) { TrainerArt.own[name] = image }
        TrainerArt.ownRigs = ["klara": rig]
    }

    static func images(for scene: TrainerScene) -> [String: UIImage] {
        let skin = UIColor(red: 0.95, green: 0.78, blue: 0.66, alpha: 1), lip = UIColor(red: 0.75, green: 0.30, blue: 0.30, alpha: 1)
        var images: [String: UIImage] = [:]
        images["trainer-klara-base"] = draw(540, 540) { s in
            fill(UIColor(red: 0.13, green: 0.36, blue: 0.28, alpha: 1), .init(roundedRect: CGRect(x: 0.16 * s.width, y: 0.58 * s.height, width: 0.68 * s.width, height: 0.6 * s.height), cornerRadius: 0.16 * s.width))
            fill(skin, .init(rect: CGRect(x: 0.44 * s.width, y: 0.44 * s.height, width: 0.12 * s.width, height: 0.16 * s.height)))
            fill(UIColor(red: 0.62, green: 0.45, blue: 0.24, alpha: 1), .init(ovalIn: CGRect(x: 0.31 * s.width, y: 0.05 * s.height, width: 0.38 * s.width, height: 0.4 * s.height)))
            fill(skin, .init(ovalIn: CGRect(x: 0.34 * s.width, y: 0.11 * s.height, width: 0.32 * s.width, height: 0.36 * s.height)))
            for x in [0.43, 0.57] as [CGFloat] {
                fill(.white, .init(ovalIn: CGRect(x: (x - 0.035) * s.width, y: 0.255 * s.height, width: 0.07 * s.width, height: 0.05 * s.height)))
                fill(.black, .init(ovalIn: CGRect(x: (x - 0.015) * s.width, y: 0.265 * s.height, width: 0.03 * s.width, height: 0.03 * s.height)))
            }
            fill(lip, .init(roundedRect: CGRect(x: 0.45 * s.width, y: 0.391 * s.height, width: 0.1 * s.width, height: 0.008 * s.height), cornerRadius: 2))
        }
        for eyes in [TrainerEyes.shut, .down, .smile] {
            images["trainer-klara-eyes-\(eyes.rawValue)"] = draw(270, 76) { s in
                for x in [0.22, 0.78] as [CGFloat] {
                    fill(skin, .init(ovalIn: CGRect(x: (x - 0.17) * s.width, y: 0, width: 0.34 * s.width, height: s.height)))
                    let y: CGFloat = eyes == .shut ? 0.55 : eyes == .down ? 0.7 : 0.45
                    fill(.black, .init(roundedRect: CGRect(x: (x - 0.12) * s.width, y: y * s.height, width: 0.24 * s.width, height: (eyes == .down ? 0.16 : 0.08) * s.height), cornerRadius: 3))
                }
            }
        }
        for mouth in TrainerMouthShape.allCases where mouth != .rest {
            images["trainer-klara-mouth-\(mouth.rawValue)"] = draw(194, 103) { s in
                fill(skin, .init(ovalIn: CGRect(origin: .zero, size: s)))
                let (w, h): (CGFloat, CGFloat) = mouth == .narrow ? (0.5, 0.16) : mouth == .open ? (0.42, 0.42) : mouth == .round ? (0.24, 0.36) : (0.6, 0.2)
                fill(lip, .init(ovalIn: CGRect(x: (0.5 - w / 2) * s.width, y: (0.5 - h / 2) * s.height, width: w * s.width, height: h * s.height)))
            }
        }
        images["trainer-room-\(scene.rawValue)"] = draw(1500, 1000) { s in
            fill(UIColor(red: 0.93, green: 0.88, blue: 0.78, alpha: 1), .init(rect: CGRect(origin: .zero, size: s)))
            fill(UIColor(red: 0.62, green: 0.82, blue: 0.95, alpha: 1), .init(roundedRect: CGRect(x: 120, y: 160, width: 420, height: 480), cornerRadius: 20))
        }
        for desk in ["oak", "white", "wood"] {
            images["trainer-desk-\(desk)"] = draw(1500, 360) { s in
                fill(UIColor(red: 0.80, green: 0.62, blue: 0.42, alpha: 1), .init(rect: CGRect(x: 0, y: 0.3 * s.height, width: s.width, height: 0.7 * s.height)))
                fill(.white, .init(roundedRect: CGRect(x: 0.2 * s.width, y: 0.05 * s.height, width: 0.06 * s.width, height: 0.4 * s.height), cornerRadius: 12))
            }
        }
        return images
    }

    private static func fill(_ color: UIColor, _ path: UIBezierPath) {
        color.setFill()
        path.fill()
    }

    private static func draw(_ width: CGFloat, _ height: CGFloat, _ body: @escaping (CGSize) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in body(CGSize(width: width, height: height)) }
    }
}
#endif
