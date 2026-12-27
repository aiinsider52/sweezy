import SwiftUI

/// Klara in her room above an exercise. She says the sentences herself and is glad about a right answer.
struct TrainerCoachCard: View {
    static let art = TrainerSet(scene: .interview).art

    let voice: TrainerVoice
    let mood: TrainerStageMood
    /// German on purpose: a few words of praise are learned without noticing.
    let says: String?
    let streak: Int
    /// Grows with every right answer.
    let sparks: Int
    var height: CGFloat = 172
    @StateObject private var care = TrainerStageCare()
    @StateObject private var tilt = TrainerTilt()
    @State private var actor = TrainerActor(scene: .interview, pace: Double(SpeechPace.level(.a2).factor), isFirstInScene: false)
    @State private var light = TrainerDaylight.now
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private var motion: TrainerStageMotion { care.motion(reducesMotion: reduceMotion) }
    private var isAlive: Bool { motion == .full && scenePhase == .active }
    private var now: TimeInterval { Date().timeIntervalSinceReferenceDate }

    var body: some View {
        if let art = Self.art {
            GeometryReader { card in picture(art, card.size.width) }
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(alignment: .topTrailing) { bubble.padding(14) }
                .overlay(alignment: .bottomTrailing) { row.padding(12) }
                .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.62), value: says)
                .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.36, dampingFraction: 0.62), value: streak)
                .accessibilityHidden(true)
                .onChange(of: motion, initial: true) { _, motion in actor.motion = motion }
                .onChange(of: isAlive, initial: true) { _, isAlive in tilt.run(isAlive) }
                .onDisappear { tilt.run(false) }
                .onChange(of: mood, initial: true) { _, mood in actor.set(mood, at: now) }
                .onChange(of: sparks) { _, _ in actor.send(.nod, at: now) }
                .onReceive(voice.$word) { word in
                    if let word { actor.send(.word(word), at: now) } else { actor.send(.silence, at: now) }
                }
                .onReceive(voice.$isDeaf) { if $0 { actor.send(.deafVoice, at: now) } }
        }
    }

    private func picture(_ art: TrainerSet.Art, _ width: CGFloat) -> some View {
        let side = height * 1.22, left = width * 0.40 - side / 2
        return ZStack(alignment: .topLeading) {
            TrainerRoom(name: art.room, light: light, size: CGSize(width: width, height: height), isRunning: isAlive)
                .scaleEffect(1.08)
                .depth(5, tilt)
            TrainerDust(light: light, isRunning: isAlive).opacity(isAlive ? 1 : 0)
            TrainerLivingPartner(actor: actor, art: art, size: side, isRunning: motion.runs(isActive: scenePhase == .active, isCovered: false, mood: mood, isSpeaking: false, isBusy: true), mood: mood)
                .colorMultiply(light.tint)
                .depth(-1.5, tilt)
                .place(CGRect(x: left, y: height * 0.06, width: side, height: side))
            TrainerSparkBurst(trigger: sparks).place(CGRect(x: left, y: 0, width: side, height: height))
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    @ViewBuilder private var bubble: some View {
        if let says {
            Text(says)
                .trainerFont(19, .heavy, most: 1.2)
                .foregroundColor(.black)
                .padding(.horizontal, 15)
                .padding(.vertical, 9)
                .background(.white, in: UnevenRoundedRectangle(topLeadingRadius: 19, bottomLeadingRadius: 5, bottomTrailingRadius: 19, topTrailingRadius: 19, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                .id(says)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.4, anchor: .bottomLeading).combined(with: .opacity))
        }
    }

    @ViewBuilder private var row: some View {
        if streak >= 2 {
            HStack(spacing: 6) {
                Image(systemName: "flame.fill").symbolEffect(.bounce, value: streak)
                Text("trainer.task.streak".trainer(streak)).contentTransition(.numericText(value: Double(streak)))
            }
            .trainerFont(15, .heavy, most: 1.2)
            .foregroundColor(.black)
            .padding(.horizontal, 13)
            .frame(minHeight: 34)
            .background(JourneyVisual.lime, in: Capsule())
            .transition(reduceMotion ? .opacity : .scale(scale: 0.5).combined(with: .opacity))
        }
    }

    static func praise(_ index: Int, isRight: Bool) -> String {
        let words = isRight ? ["Super!", "Genau!", "Perfekt!", "Sehr gut!", "Klasse!", "Toll gemacht!"] : ["Fast!", "Kein Problem.", "Gleich noch mal."]
        return words[index % words.count]
    }
}

/// A handful of sparks that fly out once and fall.
struct TrainerSparkBurst: View {
    let trigger: Int
    @State private var start: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let length = 0.95

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: start == nil)) { moment in
            Canvas { context, size in
                guard let start else { return }
                let time = moment.date.timeIntervalSince(start), part = time / Self.length
                guard part >= 0, part < 1 else { return }
                let middle = CGPoint(x: size.width / 2, y: size.height * 0.45)
                for index in 0..<30 {
                    let seed = (Double(index) * 0.618_034 + Double(trigger) * 0.37).truncatingRemainder(dividingBy: 1)
                    let angle = Double(index) / 30 * 2 * .pi + seed, speed = Double(size.width) * (0.42 + 0.5 * seed)
                    let out = speed * (1 - pow(1 - part, 2.4))
                    let point = CGPoint(x: middle.x + cos(angle) * out, y: middle.y + sin(angle) * out * 0.8 + 70 * part * part)
                    let side = (2.2 + 3.2 * seed) * (1 - part * 0.6)
                    context.opacity = 1 - pow(part, 2)
                    let color: Color = index % 3 == 0 ? .white : index % 3 == 1 ? JourneyVisual.lime : Color(red: 1, green: 0.82, blue: 0.35)
                    if index % 2 == 0 {
                        context.fill(Self.star(point, side * 1.9, angle + part * 3), with: .color(color))
                    } else {
                        context.fill(Path(ellipseIn: CGRect(x: point.x - side, y: point.y - side, width: side * 2, height: side * 2)), with: .color(color))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { _, trigger in if !reduceMotion, trigger > 0 { start = Date() } }
        .task(id: start) {
            guard start != nil else { return }
            try? await Task.sleep(for: .seconds(Self.length + 0.1))
            if !Task.isCancelled { start = nil }
        }
    }

    private static func star(_ middle: CGPoint, _ size: Double, _ turn: Double) -> Path {
        Path { path in
            for corner in 0..<8 {
                let radius = corner % 2 == 0 ? size : size * 0.36, angle = turn + Double(corner) * .pi / 4
                let point = CGPoint(x: middle.x + cos(angle) * radius, y: middle.y + sin(angle) * radius)
                if corner == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }
}
