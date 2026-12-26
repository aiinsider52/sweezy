import Metal
import SwiftUI

/// The person: one whole picture, a patch for the eyes, a patch for the mouth, and one gentle bend over the result.
struct TrainerPartnerView: View {
    let art: TrainerSet.Art
    let pose: TrainerPose
    let size: CGFloat
    /// The shown mouth and eyes of the frame before, for one blended frame.
    var before: TrainerPose?
    var canBend = Self.hasShader

    static let hasShader = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary()?.functionNames.contains("trainerBend") ?? false

    var body: some View {
        let now = art.rig.shown(pose), old = before.map(art.rig.shown)
        let scale = size / 267
        let angle = pose.angle + now.extraTilt
        ZStack(alignment: .topLeading) {
            picture(art.base, TrainerRig.Box(x: 0, y: 0, width: 1, height: 1))
            eyes(old?.eyes, now.eyes)
            mouth(old?.mouth, now.mouth)
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .compositingGroup()
        .modifier(Bend(rig: art.rig, size: size, shift: pose.shift.height * scale, angle: angle, breath: pose.breath * scale, isOn: canBend))
        .scaleEffect(pose.lean, anchor: .bottom)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func eyes(_ old: TrainerEyes?, _ now: TrainerEyes) -> some View {
        if let old, old != now, old != .open { picture(art.patch("eyes-\(old.rawValue)"), art.rig.eyes) }
        if now != .open { picture(art.patch("eyes-\(now.rawValue)"), art.rig.eyes).opacity(old == nil || old == now ? 1 : 0.5) }
    }

    @ViewBuilder private func mouth(_ old: TrainerMouthShape?, _ now: TrainerMouthShape) -> some View {
        if let old, old != now, old != .rest { picture(art.patch("mouth-\(old.rawValue)"), box(old)) }
        if now != .rest { picture(art.patch("mouth-\(now.rawValue)"), box(now)).opacity(old == nil || old == now ? 1 : 0.5) }
    }

    private func box(_ mouth: TrainerMouthShape) -> TrainerRig.Box { mouth == .smile ? art.rig.smile : art.rig.mouth }

    @ViewBuilder private func picture(_ name: String, _ box: TrainerRig.Box) -> some View {
        if let image = TrainerArt.image(name) {
            Image(uiImage: image).resizable()
                .frame(width: box.width * size, height: box.height * size)
                .offset(x: box.x * size, y: box.y * size)
        }
    }

    private struct Bend: ViewModifier {
        let rig: TrainerRig
        let size: CGFloat
        let shift: CGFloat
        let angle: Double
        let breath: CGFloat
        let isOn: Bool

        func body(content: Content) -> some View {
            if isOn {
                content.distortionEffect(
                    ShaderLibrary.trainerBend(.float2(size, size), .float2(rig.pivot.x, rig.pivot.y), .float2(rig.bendTop, rig.bendBottom),
                                              .float2(0, shift), .float(angle * .pi / 180), .float(breath)),
                    maxSampleOffset: CGSize(width: 12, height: 12)
                )
            } else {
                // Without the shader the whole person moves, and much less.
                content
                    .rotationEffect(.degrees(min(max(angle * 0.3, -0.6), 0.6)), anchor: .bottom)
                    .offset(y: min(max(shift * 0.5, -2), 2))
            }
        }
    }
}

/// Draws the actor 30 times a second. Nothing else on the page is drawn again with it.
struct TrainerLivingPartner: View {
    let actor: TrainerActor
    let art: TrainerSet.Art
    let size: CGFloat
    let isRunning: Bool
    /// Only so that a still picture is drawn again when the partner changes the look.
    let mood: TrainerStageMood

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isRunning)) { moment in
            let time = (isRunning ? moment.date : Date()).timeIntervalSinceReferenceDate
            let pose = actor.pose(at: time)
            TrainerPartnerView(art: art, pose: pose, size: size, before: isRunning ? actor.previous : nil)
                .animation(isRunning ? nil : .easeInOut(duration: 0.2), value: pose)
        }
    }
}
