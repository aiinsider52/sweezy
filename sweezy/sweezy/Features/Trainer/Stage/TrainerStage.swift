import SwiftUI

/// The upper part of the page, from the edge of the screen down: the place, the partner, the desk and the object with its ring.
/// Without pictures of the partner it shows the photo of the scene, and everything else works the same.
struct TrainerStage: View {
    let set: TrainerSet
    let layout: TrainerStageLayout
    let safeTop: CGFloat
    let actor: TrainerActor
    /// The partner moves.
    let isRunning: Bool
    /// The tea is hot.
    let steams: Bool
    let mood: TrainerStageMood
    let isFirstInScene: Bool
    let title: String
    let answersDone: Int
    /// Lit segments. The last one comes a moment after the answer, with the spark.
    let lit: Int
    let swells: Bool
    /// At the end the object comes towards the person.
    let isOffered: Bool
    let showsGift: Bool
    let showsFace: Bool
    let skip: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var hasArrived = false
    @State private var hour = TrainerDaylight.now
    @StateObject private var tilt = TrainerTilt()

    private var isStrip: Bool { layout.size == .strip }
    /// The still pictures show the day.
    private var light: TrainerDaylight { self.set.art?.isPhoto == true ? .day : hour }
    private var hasMoved: Bool { hasArrived || reduceMotion || !isFirstInScene }

    var body: some View {
        GeometryReader { page in
            ZStack(alignment: .topLeading) {
                scenery(page.size.width)
                    .frame(width: page.size.width, height: layout.height)
                    .overlay { if colorScheme == .dark, set.art == nil || light == .day { Color.black.opacity(0.13) } }
                    .clipped()
                    .overlay(alignment: .top) { clockShade }
                    .opacity(isStrip ? 0 : 1)
                    .animation(.easeInOut(duration: 0.2), value: isStrip)
                    .contentShape(Rectangle())
                    .onTapGesture { skip?() }
                    .accessibilityHidden(true)
                if isStrip { strip(page.size.width).transition(.opacity) }
                if isStrip, showsFace, let art = set.art { face(art).transition(.opacity) } else { gift }
            }
        }
        .frame(height: layout.height)
        .background(JourneyVisual.pageBackground)
        .overlay { progress }
        .onAppear {
            // The place comes to rest, then the partner looks up.
            withAnimation(.easeOut(duration: 0.8)) { hasArrived = true }
        }
        .onChange(of: steams && !isStrip, initial: true) { _, isAlive in tilt.run(isAlive) }
        .onDisappear { tilt.run(false) }
    }

    // MARK: The place

    @ViewBuilder private func scenery(_ width: CGFloat) -> some View {
        if let art = set.art { living(art, width) } else {
            FocusedSceneImage(name: set.scene.picture, focusY: 0.12).scaleEffect(hasMoved ? 1 : 1.06)
        }
    }

    private func living(_ art: TrainerSet.Art, _ width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Group {
                if art.isPhoto {
                    Image(art.room).resizable().scaledToFill().frame(width: width, height: layout.height, alignment: .top).cropped()
                } else {
                    TrainerRoom(name: art.room, light: light, size: CGSize(width: width, height: layout.height), isRunning: steams)
                }
            }
            .scaleEffect(hasMoved ? 1.06 : 1.12)
            .depth(7, tilt)
            if !isStrip { TrainerDust(light: light, isRunning: steams).frame(width: width, height: layout.height).opacity(steams ? 1 : 0) }
            if !isStrip {
                TrainerLivingPartner(actor: actor, art: art, size: layout.partner.width, isRunning: isRunning, mood: mood)
                    .colorMultiply(light.tint)
                    .scaleEffect(hasMoved ? 1 : 1.06, anchor: .bottom)
                    .depth(-1.5, tilt)
                    .place(layout.partner)
                if layout.showsDesk {
                    Group {
                        Ellipse().fill(Color.black.opacity(0.18)).blur(radius: 8)
                            .place(CGRect(x: layout.partner.minX + layout.partner.width * 0.12, y: layout.deskEdge - 7, width: layout.partner.width * 0.76, height: 16))
                        if let desk = TrainerArt.image(art.desk) { Image(uiImage: desk).resizable().colorMultiply(light.tint).place(layout.desk) }
                        if art.hasSteam {
                            TrainerSteam(isRunning: steams).place(layout.steam)
                                .opacity(steams ? 1 : 0)
                                .animation(.easeInOut(duration: 1), value: steams)
                        }
                    }
                    .depth(-5, tilt)
                    .offset(y: hasMoved ? 0 : 18)
                    .animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.85), value: hasMoved)
                }
            }
        }
        // The desk is wider than the screen. It must not move the rest to the left.
        .frame(width: width, height: layout.height, alignment: .topLeading)
    }

    /// The clock and the battery stay readable on every picture.
    private var clockShade: some View {
        LinearGradient(colors: [JourneyVisual.pageBackground.opacity(0.75), JourneyVisual.pageBackground.opacity(0)], startPoint: .top, endPoint: .bottom)
            .frame(height: safeTop + 8)
            .allowsHitTesting(false)
    }

    // MARK: The object

    private var gift: some View {
        TrainerGift(set: set, size: layout.gift.width, lit: lit, showsRing: !isStrip)
            .scaleEffect(swells ? 1.06 : isOffered ? 1.1 : hasMoved ? 1 : 0.5)
            .rotationEffect(.degrees(isOffered && !reduceMotion ? 8 : 0))
            .offset(y: isOffered && !isStrip && !reduceMotion ? -6 : 0)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6), value: swells)
            .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.7), value: isOffered)
            .background { if !isStrip { TrainerSparkBurst(trigger: swells ? lit : 0).frame(width: layout.gift.width * 2.6, height: layout.gift.width * 2.6) } }
            .place(layout.gift)
            .opacity(showsGift && (!isStrip || showsFace) ? 1 : 0)
            .allowsHitTesting(false)
    }

    // MARK: The strip

    /// The partner stays alive beside the keyboard.
    private func face(_ art: TrainerSet.Art) -> some View {
        let head = art.rig.head, side = layout.gift.width / head.width
        return TrainerLivingPartner(actor: actor, art: art, size: side, isRunning: isRunning, mood: mood)
            .offset(x: -head.x * side, y: -head.y * side)
            .frame(width: layout.gift.width, height: layout.gift.height, alignment: .topLeading)
            .background(JourneyVisual.lime)
            .clipShape(Circle())
            .scaleEffect(swells ? 1.06 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.6), value: swells)
            .place(layout.gift)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func strip(_ width: CGFloat) -> some View {
        let left = showsFace ? layout.gift.maxX + TrainerStageLayout.gap : layout.close.maxX + TrainerStageLayout.gap
        return VStack(spacing: 6) {
            Text(title)
                .trainerFont(14, .heavy, most: 1.4)
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            TrainerBars(done: lit, total: SavedConversation.answersTotal, current: lit)
        }
        .frame(width: max(layout.voice.minX - TrainerStageLayout.gap - left, 0), height: TrainerStageLayout.button)
        .offset(x: left, y: layout.close.minY)
        .accessibilityHidden(true)
    }

    /// Where the conversation is, in one element for the whole stage.
    private var progress: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityValue("trainer.talk.progress".trainer(answersDone, SavedConversation.answersTotal))
            .accessibilityIdentifier("trainer.stage")
    }
}

extension View {
    /// A place in the coordinates of the stage.
    func place(_ frame: CGRect) -> some View {
        self.frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
    }
}

/// The object on its way from the desk to the summary. One movement above both pages; the page changes beneath it.
struct TrainerGiftFlight: View {
    let set: TrainerSet
    let lit: Int
    let from: CGRect
    /// How far it was turned on the desk.
    let turn: Double
    /// Known as soon as the summary has its place.
    let to: CGRect?
    let landed: () -> Void
    @State private var hasLeft = false
    @State private var isOver = false

    var body: some View {
        let frame = hasLeft ? to ?? from : from
        // Drawn in its last size, so that it lands sharp.
        TrainerGift(set: set, size: TrainerSummaryHeader.circle, lit: lit)
            .scaleEffect(frame.width / TrainerSummaryHeader.circle)
            .rotationEffect(.degrees(hasLeft ? 0 : turn))
            .position(x: frame.midX, y: frame.midY)
            .shadow(color: .black.opacity(hasLeft ? 0 : 0.2), radius: 14, y: 8)
            .contentShape(Rectangle())
            // A tap ends the flight.
            .onTapGesture(perform: land)
            .accessibilityHidden(true)
            .onChange(of: to, initial: true) { _, to in
                guard to != nil, !hasLeft else { return }
                withAnimation(.spring(duration: 0.8, bounce: 0.2)) { hasLeft = true } completion: { land() }
            }
            .task {
                // Should the summary never report its place, nothing stays in the air.
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                if !Task.isCancelled { land() }
            }
    }

    private func land() {
        guard !isOver else { return }
        isOver = true
        landed()
    }
}

/// Heat, battery and Reduce Motion in one value.
@MainActor
final class TrainerStageCare: ObservableObject {
    @Published private(set) var isHot = false
    @Published private(set) var isLowPower = false
    private var watching: [NSObjectProtocol] = []

    init() {
        look()
        for name in [ProcessInfo.thermalStateDidChangeNotification, Notification.Name.NSProcessInfoPowerStateDidChange] {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            })
        }
    }

    deinit { watching.forEach(NotificationCenter.default.removeObserver) }

    private func look() {
        let process = ProcessInfo.processInfo
        isHot = process.thermalState == .serious || process.thermalState == .critical
        isLowPower = process.isLowPowerModeEnabled
    }

    func motion(reducesMotion: Bool) -> TrainerStageMotion { .of(reducesMotion: reducesMotion, isHot: isHot, isLowPower: isLowPower) }
}
