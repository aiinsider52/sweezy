import CoreMotion
import Metal
import SwiftUI

/// The light in the room is the light outside: whoever practises in the evening sees the lamps of the town in the window.
enum TrainerDaylight: String, CaseIterable {
    case day, evening, night

    /// For the middle of Switzerland, close enough for Germany and Austria.
    static func at(_ date: Date, calendar: Calendar = .current) -> TrainerDaylight {
        let now = calendar.dateComponents([.hour, .minute], from: date)
        let hour = Double(now.hour ?? 12) + Double(now.minute ?? 0) / 60
        let day = Double(calendar.ordinality(of: .day, in: .year, for: date) ?? 172)
        let length = 12.2 + 3.7 * cos(2 * .pi * (day - 172) / 365)
        let noon = calendar.timeZone.isDaylightSavingTime(for: date) ? 13.45 : 12.45
        let sunrise = noon - length / 2, sunset = noon + length / 2
        if hour >= sunrise + 0.5, hour <= sunset - 0.7 { return .day }
        return hour >= sunrise - 0.6 && hour <= sunset + 0.6 ? .evening : .night
    }

    static var now: TrainerDaylight {
        #if DEBUG
        if let wanted = UserDefaults.standard.string(forKey: "trainerLight").flatMap(TrainerDaylight.init) { return wanted }
        #endif
        return at(Date())
    }

    func room(_ name: String) -> String { self == .day ? name : "\(name)-\(rawValue)" }

    /// What stands in the room has the colour of its light.
    var tint: Color {
        switch self {
        case .day: return .white
        case .evening: return Color(red: 1, green: 0.90, blue: 0.86)
        case .night: return Color(red: 0.86, green: 0.78, blue: 0.79)
        }
    }

    /// How strongly dust shines in the light.
    var dust: Double {
        switch self {
        case .day: return 0.75
        case .evening: return 0.45
        case .night: return 0.28
        }
    }
}

/// The room with its lake, wind and sun. Without the mask or the shader it is a still picture.
struct TrainerRoom: View {
    let name: String
    let light: TrainerDaylight
    let size: CGSize
    let isRunning: Bool

    private static let hasShader = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary()?.functionNames.contains("trainerRoom") ?? false

    var body: some View {
        if let image = TrainerArt.image(light.room(name)) ?? TrainerArt.image(name), size.width > 0, size.height > 0 {
            let filled = Self.filled(image.size, size)
            Group {
                if Self.hasShader, let mask = TrainerArt.image("\(name)-mask") {
                    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isRunning)) { moment in
                        picture(image, filled).layerEffect(
                            ShaderLibrary.trainerRoom(.float2(filled), .float(Self.seconds(moment.date)), .float(light == .night ? 1 : 0), .image(Image(uiImage: mask))),
                            maxSampleOffset: CGSize(width: 10, height: 10)
                        )
                    }
                } else {
                    picture(image, filled)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }

    private func picture(_ image: UIImage, _ size: CGSize) -> some View {
        Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
    }

    /// Small enough for the precision of the graphics chip.
    private static func seconds(_ date: Date) -> Double { date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600) }

    static func filled(_ picture: CGSize, _ room: CGSize) -> CGSize {
        guard picture.width > 0, picture.height > 0 else { return room }
        let scale = max(room.width / picture.width, room.height / picture.height)
        return CGSize(width: picture.width * scale, height: picture.height * scale)
    }
}

/// Fine dust that turns slowly in the light from the window.
struct TrainerDust: View {
    let light: TrainerDaylight
    let isRunning: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !isRunning)) { moment in
            let time = moment.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                context.blendMode = .plusLighter
                for index in 0..<26 {
                    let seed = Double(index) * 0.618_034, own = seed.truncatingRemainder(dividingBy: 1), other = (seed * 7.13).truncatingRemainder(dividingBy: 1)
                    let turn = (time * (0.010 + 0.014 * other) + own).truncatingRemainder(dividingBy: 1)
                    let x = size.width * (0.24 + 0.62 * other) + 16 * sin(time * 0.23 + seed * 5)
                    let y = size.height * (1.02 - 1.04 * turn)
                    let glow = sin(turn * .pi) * (0.55 + 0.45 * sin(time * 0.9 + seed * 9)) * light.dust
                    let side = 1.4 + 2.2 * own
                    context.opacity = max(glow, 0)
                    context.fill(Path(ellipseIn: CGRect(x: x - side, y: y - side, width: side * 2, height: side * 2)),
                                 with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.93, blue: 0.74), .clear]), center: CGPoint(x: x, y: y), startRadius: 0, endRadius: side))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// How the phone is held, compared with a moment ago. The room, the partner and the desk answer to it by different amounts, so the picture gets depth.
@MainActor
final class TrainerTilt: ObservableObject {
    /// -1 to 1 in both directions.
    @Published private(set) var value = CGSize.zero
    private let manager = CMMotionManager()
    private var rest: (x: Double, y: Double)?

    func run(_ isOn: Bool) {
        guard manager.isDeviceMotionAvailable, isOn != manager.isDeviceMotionActive else { return }
        guard isOn else {
            manager.stopDeviceMotionUpdates()
            rest = nil
            value = .zero
            return
        }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let gravity = motion?.gravity else { return }
            MainActor.assumeIsolated { self?.look(x: gravity.x, y: gravity.y) }
        }
    }

    private func look(x: Double, y: Double) {
        let before = rest ?? (x, y)
        // The new position becomes the normal one after a few seconds.
        rest = (before.x + (x - before.x) * 0.012, before.y + (y - before.y) * 0.012)
        func part(_ now: Double, _ then: Double) -> CGFloat { CGFloat(min(max((now - then) / 0.28, -1), 1)) }
        let wanted = CGSize(width: part(x, before.x), height: part(y, before.y))
        let next = CGSize(width: value.width + (wanted.width - value.width) * 0.18, height: value.height + (wanted.height - value.height) * 0.18)
        if abs(next.width - value.width) + abs(next.height - value.height) > 0.002 { value = next }
    }
}

extension View {
    /// Far things move with the phone, near things against it.
    func depth(_ points: CGFloat, _ tilt: TrainerTilt) -> some View { modifier(TrainerDepth(tilt: tilt, points: points)) }
}

private struct TrainerDepth: ViewModifier {
    @ObservedObject var tilt: TrainerTilt
    let points: CGFloat

    func body(content: Content) -> some View { content.offset(x: tilt.value.width * points, y: -tilt.value.height * points * 0.6) }
}
