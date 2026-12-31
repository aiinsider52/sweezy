import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// An illustration that fills its frame. From December to the first week of January it turns wintry. A picture with
/// a painted winter version ("<name>-winter" in the asset catalog) shows that one; for the others frost is laid on
/// the green on the phone and a drift of snow is drawn in front. Flakes fall in front of both.
struct FestiveCityPicture: View {
    let name: String

    var body: some View {
        FestiveImage(name: name)
            .scaledToFill()
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .clipped()
            .overlay { FestiveForeground(name: name) }
            // The part cut off above and below still caught taps meant for the buttons around the picture.
            .allowsHitTesting(false)
    }
}

extension View {
    /// `clipShape` and `clipped` hide what sticks out of the frame but leave it touchable: a picture that fills a
    /// low frame then takes the taps of the buttons above and below it. These cut off both.
    func cropped(to shape: some Shape) -> some View {
        clipShape(shape).contentShape(shape)
    }

    func cropped() -> some View {
        clipped().contentShape(Rectangle())
    }
}

/// The resizable picture alone, in its winter colours during the season.
struct FestiveImage: View {
    let name: String
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @State private var winter: UIImage?

    private var isFestive: Bool { festiveDecor && FestiveSeason.isSeasonNow }

    var body: some View {
        Group {
            if isFestive, WinterRecolor.isPainted(name) {
                Image(name + "-winter").resizable()
            } else if isFestive, let winter = winter ?? WinterRecolor.ready(name) {
                Image(uiImage: winter).resizable()
            } else {
                Image(name).resizable()
            }
        }
        .task(id: isFestive ? name : "") {
            guard isFestive, !WinterRecolor.isPainted(name) else { return }
            winter = WinterRecolor.ready(name)
            if winter == nil { winter = await WinterRecolor.make(name) }
        }
    }
}

/// A small picture for covers and lists: the painted winter version during the season when there is one, else the
/// original. Nothing is computed, so a long list stays smooth.
struct SeasonalImage: View {
    let name: String
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    var body: some View {
        Image(Self.assetName(name, festiveDecor: festiveDecor))
            .resizable()
    }

    static func assetName(_ name: String, festiveDecor: Bool) -> String {
        festiveDecor && FestiveSeason.isSeasonNow && WinterRecolor.isPainted(name) ? name + "-winter" : name
    }
}

/// Snow in front of a picture. Empty outside the season.
struct FestiveForeground: View {
    let name: String
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if festiveDecor && FestiveSeason.isSeasonNow {
            ZStack(alignment: .bottom) {
                FestiveFlakes(moves: !reduceMotion)
                if !WinterRecolor.isPainted(name) {
                    SnowHill(phase: 0.6).fill(Color(red: 0.84, green: 0.885, blue: 0.925)).frame(height: 32)
                    // A little darker at the bottom, so the picture keeps its edge on a white page.
                    SnowHill(phase: 3.4)
                        .fill(LinearGradient(colors: [.white, Color(red: 0.89, green: 0.925, blue: 0.955)], startPoint: .top, endPoint: .bottom))
                        .frame(height: 23)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// The ground in front of the picture: two slow waves.
private struct SnowHill: Shape {
    let phase: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for x in stride(from: rect.minX, through: rect.maxX + 6, by: 6) {
            let wave = 0.5 + 0.34 * sin(x / 58 + phase) + 0.16 * sin(x / 21 + phase * 2)
            path.addLine(to: CGPoint(x: x, y: rect.minY + rect.height * 0.62 * (1 - wave)))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Turns the green of an illustration into frost with a colour table: every shade has one fixed winter shade.
enum WinterRecolor {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 6
        return cache
    }()
    private static let context = CIContext(options: [.cacheIntermediates: false])
    private static let side = 32

    /// Pictures that have a painted winter version of their own.
    static let painted: Set<String> = [
        "city-scene-business-at",
        "city-scene-business-ch",
        "city-scene-business-de",
        "city-scene-directory-at",
        "city-scene-directory-ch",
        "city-scene-directory-de",
        "city-scene-home-at",
        "city-scene-home-ch",
        "city-scene-home-de",
        "city-scene-map-at",
        "city-scene-map-ch",
        "city-scene-map-de",
        "city-scene-market-at",
        "city-scene-market-ch",
        "city-scene-market-de",
        "city-scene-people-at",
        "city-scene-people-ch",
        "city-scene-people-de",
        "journey-tool-documents",
        "story-chat",
        "story-documents",
        "story-events",
        "story-find-people",
        "story-housing",
        "story-jobs",
        "story-language",
        "story-login",
        "story-password",
        "story-plan-complete",
        "story-profile",
        "story-registration"
    ]

    static func isPainted(_ name: String) -> Bool { painted.contains(name) }

    static func ready(_ name: String) -> UIImage? { cache.object(forKey: name as NSString) }

    /// Works away from the main thread; a header picture is ready before the page has finished appearing.
    static func make(_ name: String) async -> UIImage? {
        if let image = ready(name) { return image }
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let original = UIImage(named: name), let source = CIImage(image: original) else { return nil }
            // 1290 pixels is the width of the largest iPhone.
            let scale = min(1, 1290 / source.extent.width)
            let filter = CIFilter.colorCubeWithColorSpace()
            filter.inputImage = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            filter.cubeDimension = Float(side)
            filter.cubeData = mascotScenes.contains(name) ? mascotTable : table
            filter.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            guard let output = filter.outputImage,
                  let picture = context.createCGImage(output, from: output.extent.integral) else { return nil }
            let image = UIImage(cgImage: picture)
            cache.setObject(image, forKey: name as NSString)
            return image
        }.value
    }

    /// Scenes where the mascot wears his lime collar, which has the colour of a sunlit leaf.
    private static let mascotScenes: Set<String> = ["story-login", "story-registration", "story-password", "story-plan-complete"]
    private static let table = makeTable(keepsLime: false)
    private static let mascotTable = makeTable(keepsLime: true)

    private static func makeTable(keepsLime: Bool) -> Data {
        var values: [Float] = []
        values.reserveCapacity(side * side * side * 4)
        let top = Float(side - 1)
        for blue in 0..<side {
            for green in 0..<side {
                for red in 0..<side {
                    let winter = winter(SIMD3(Float(red), Float(green), Float(blue)) / top, keepsLime: keepsLime)
                    values += [winter.x, winter.y, winter.z, 1]
                }
            }
        }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Leaves and grass become snow, dark firs and people keep their colours, and the light gets a little colder.
    static func winter(_ color: SIMD3<Float>, keepsLime: Bool = false) -> SIMD3<Float> {
        let high = color.max(), low = color.min(), spread = high - low + 1e-6
        var hue: Float
        if high == color.x {
            hue = (color.y - color.z) / spread
            if hue < 0 { hue += 6 }
        } else if high == color.y {
            hue = (color.z - color.x) / spread + 2
        } else {
            hue = (color.x - color.y) / spread + 4
        }
        hue *= 60
        let saturation = spread / (high + 1e-6)
        let green = smooth(hue, 46, 60) * (1 - smooth(hue, 165, 185)) * smooth(saturation, 0.12, 0.28)
        // Sunlit leaves are golden. Pale walls and strong yellows, a raincoat or a sunflower, stay as they are.
        let gold = smooth(hue, 38, 46) * (1 - smooth(hue, 60, 66)) * smooth(saturation, 0.36, 0.5) * (1 - smooth(saturation, 0.8, 0.92))
        var leaf = max(green, gold)
        if keepsLime {
            leaf *= 1 - smooth(hue, 56, 61) * (1 - smooth(hue, 88, 98)) * smooth(saturation, 0.24, 0.36) * smooth(high, 0.42, 0.6)
        }
        let isDark = 1 - smooth(high, 0.12, 0.34)
        let snow = min(high * 1.15 + 0.2, 1) * SIMD3<Float>(0.93, 0.965, 1)
        let amount = leaf * (1 - isDark * 0.8)
        var result = color * (1 - amount) + snow * amount
        let grey = SIMD3<Float>(repeating: result.sum() / 3)
        result = grey + (result - grey) * 0.86
        result = result * SIMD3(0.965, 0.99, 1.03) + SIMD3(0.012, 0.016, 0.028)
        return result.clamped(lowerBound: .zero, upperBound: .one)
    }

    private static func smooth(_ value: Float, _ from: Float, _ to: Float) -> Float {
        let part = min(max((value - from) / (to - from), 0), 1)
        return part * part * (3 - 2 * part)
    }
}
