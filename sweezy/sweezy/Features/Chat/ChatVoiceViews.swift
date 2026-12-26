import SwiftUI

/// The bars of a voice message.
struct ChatWave: View {
    /// 0 to 15.
    let levels: [Int]
    /// The part that was played, 0 to 1.
    var progress: Double = 1
    let played: Color
    let rest: Color

    var body: some View {
        Canvas { context, size in
            guard !levels.isEmpty else { return }
            let step = size.width / CGFloat(levels.count)
            let width = min(max(step * 0.58, 1.5), 4)
            let edge = size.width * progress
            for (index, level) in levels.enumerated() {
                let height = max(size.height * CGFloat(level) / 15, width)
                let x = CGFloat(index) * step + (step - width) / 2
                let bar = Path(roundedRect: CGRect(x: x, y: (size.height - height) / 2, width: width, height: height), cornerRadius: width / 2)
                context.fill(bar, with: .color(x + width / 2 <= edge ? played : rest))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Bars that follow the player. The only part of a voice message that is drawn again ten times a second.
private struct ChatLiveWave: View {
    @ObservedObject var clock: VoiceClock
    let seconds: Double
    let levels: [Int]
    let played: Color
    let rest: Color

    var body: some View { ChatWave(levels: levels, progress: seconds > 0 ? clock.position / seconds : 0, played: played, rest: rest) }
}

private struct ChatLiveTime: View {
    @ObservedObject var clock: VoiceClock
    let seconds: Double
    var body: some View { Text(ChatMedia.clock((seconds - clock.position).rounded(.up))) }
}

/// Moves along the bars: a tap or a drag to the side. A drag up or down still scrolls the chat.
private struct ChatSeekGesture: UIGestureRecognizerRepresentable {
    let width: CGFloat
    let seek: (Double) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard [.began, .changed, .ended].contains(recognizer.state), width > 0 else { return }
        seek(min(max(context.converter.localLocation.x / width, 0), 1))
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }
}

/// Play button, bars, time, and the speed while it plays.
struct ChatVoiceContent: View {
    let message: ChatMessage
    let isMine: Bool
    @Environment(ChatMediaDesk.self) private var desk
    @ObservedObject private var player = VoicePlayer.shared
    @State private var waveWidth: CGFloat = 1

    private var media: ChatMedia { message.media ?? ChatMedia(kind: .voice) }
    private var isCurrent: Bool { player.track?.messageID == message.id }
    private var isPlaying: Bool { isCurrent && player.isPlaying }
    private var isUnheard: Bool { media.playedAt == nil && message.deliveryState != .sending && message.deliveryState != .failed }
    private var ink: Color { isMine ? BusinessInk.ink : JourneyVisual.primaryText }
    private var title: String { isMine ? "chat.you".localized : desk.name }

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            button
            VStack(alignment: .leading, spacing: 4) {
                wave
                HStack(spacing: 6) {
                    Group {
                        if isCurrent { ChatLiveTime(clock: player.clock, seconds: media.seconds) } else { Text(ChatMedia.clock(media.seconds.rounded())) }
                    }
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    if isUnheard { Circle().fill(isMine ? BusinessInk.ink : JourneyVisual.lime).frame(width: 8, height: 8) }
                    if isCurrent { ChatSpeedButton(player: player, ink: ink) }
                }
                .foregroundStyle(ink.opacity(0.75))
                .frame(height: 24)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isMine ? "chat.voice".localized : "\("chat.voice".localized), \(desk.name)")
        .accessibilityValue(value)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { player.toggle(message, title: title) }
        .accessibilityAdjustableAction { direction in if isCurrent { player.skip(direction == .increment ? 5 : -5) } }
        .accessibilityAction(named: "chat.voice.speed".localized(with: VoicePlayer.label(player.speed))) { player.nextSpeed() }
        .accessibilityIdentifier("chat.voice.\(message.clientMessageID)")
    }

    private var value: String {
        if player.failedID == message.id { return "chat.voice.unplayable".localized }
        return [ChatSpoken.duration(media.seconds), isPlaying ? "chat.voice.play".localized : "", (media.playedAt == nil ? "chat.voice.new" : "chat.voice.played").localized]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private var button: some View {
        Button { player.toggle(message, title: title) } label: {
            ZStack {
                Circle().fill(isMine ? BusinessInk.ink : JourneyVisual.lime)
                if isCurrent, player.isLoading {
                    ProgressView().tint(isMine ? JourneyVisual.lime : BusinessInk.ink)
                } else {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .black))
                        .offset(x: isPlaying ? 0 : 1.5)
                        .foregroundStyle(isMine ? JourneyVisual.lime : BusinessInk.ink)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .light))
        .overlay { if message.deliveryState == .sending { ChatVoiceSending(outbox: desk.store.outbox, id: message.clientMessageID) } }
    }

    private var wave: some View {
        let played = isMine ? BusinessInk.ink : JourneyVisual.accentStrong
        let rest = ink.opacity(isCurrent ? 0.26 : 0.5)
        return Group {
            if isCurrent {
                ChatLiveWave(clock: player.clock, seconds: media.seconds, levels: media.levels, played: played, rest: rest)
            } else {
                ChatWave(levels: media.levels, progress: isUnheard && !isMine ? 1 : 0, played: played, rest: rest)
            }
        }
        .frame(height: 30)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { waveWidth = $0 }
        .onTapGesture { point in player.play(message, title: title, from: min(max(point.x / waveWidth, 0), 1)) }
        .gesture(ChatSeekGesture(width: waveWidth) { player.play(message, title: title, from: $0) })
    }
}

/// The progress of sending runs around the play button.
private struct ChatVoiceSending: View {
    @ObservedObject var outbox: ChatOutbox
    let id: String
    var body: some View {
        Circle()
            .trim(from: 0, to: max(outbox.progress[id] ?? 0, 0.04))
            .stroke(BusinessInk.ink.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(-4)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A tap goes on to the next speed, a long press shows all four.
struct ChatSpeedButton: View {
    @ObservedObject var player: VoicePlayer
    var ink = JourneyVisual.primaryText

    var body: some View {
        Menu {
            Picker("", selection: Binding(get: { player.speed }, set: { player.set(speed: $0) })) {
                ForEach(VoicePlayer.speeds.sorted(), id: \.self) { Text(VoicePlayer.label($0)).tag($0) }
            }
        } label: {
            Text(VoicePlayer.label(player.speed))
                .font(.system(size: 13, weight: .black))
                .monospacedDigit()
                .foregroundStyle(ink)
                .frame(minWidth: 42)
                .frame(height: 24)
                .background(ink.opacity(0.14), in: Capsule())
                // A finger needs more room than the eye.
                .contentShape(Rectangle().inset(by: -9))
        } primaryAction: {
            player.nextSpeed()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("chat.voice.speed".localized(with: VoicePlayer.label(player.speed)))
        .accessibilityIdentifier("chat.voice.speed")
    }
}

enum ChatSpoken {
    /// "1 minute, 12 seconds" for VoiceOver.
    static func duration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = AppLanguage.current.locale
        formatter.calendar = calendar
        formatter.unitsStyle = .full
        formatter.allowedUnits = seconds < 60 ? [.second] : [.minute, .second]
        return formatter.string(from: seconds.rounded()) ?? ChatMedia.clock(seconds)
    }
}

// MARK: - Player bar

/// The voice message that goes on while something else is on the screen.
struct ChatPlayerBar: View {
    /// The conversation on the screen shows its own voice messages.
    var hiddenIn: String?
    let open: (String) -> Void
    @ObservedObject private var player = VoicePlayer.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var track: VoicePlayer.Track? {
        guard let track = player.track, !track.isTake, track.conversationID != hiddenIn else { return nil }
        return track
    }

    var body: some View {
        VStack(spacing: 0) {
            if let track { bar(track).transition(.move(edge: .top).combined(with: .opacity)) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: track?.conversationID)
    }

    private func bar(_ track: VoicePlayer.Track) -> some View {
        HStack(spacing: 4) {
            Button { player.toggleCurrent() } label: {
                Group {
                    if player.isLoading { ProgressView().tint(BusinessInk.ink) } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 17, weight: .black)).contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 46, height: 46)
                .contentShape(Rectangle())
            }
            .accessibilityLabel((player.isPlaying ? "chat.voice.pause" : "chat.voice.play").localized)
            .accessibilityIdentifier("player.toggle")
            Button { open(track.conversationID) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(track.title).font(.system(size: 15, weight: .heavy)).lineLimit(1)
                    HStack(spacing: 5) {
                        Image(systemName: "mic.fill").font(.system(size: 10, weight: .bold))
                        ChatLiveTime(clock: player.clock, seconds: track.seconds).monospacedDigit()
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .opacity(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 46)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(track.title). \("chat.voice.open_chat".localized)")
            .accessibilityIdentifier("player.open")
            ChatSpeedButton(player: player, ink: BusinessInk.ink)
            Button { player.stop() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .black)).frame(width: 44, height: 46).contentShape(Rectangle())
            }
            .accessibilityLabel("chat.voice.close".localized)
            .accessibilityIdentifier("player.close")
        }
        .buttonStyle(.plain)
        .foregroundStyle(BusinessInk.ink)
        .padding(.leading, 4)
        .frame(height: 48)
        .background(JourneyVisual.lime)
        .overlay(alignment: .bottomLeading) { ChatBarProgress(clock: player.clock, seconds: track.seconds) }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

private struct ChatBarProgress: View {
    @ObservedObject var clock: VoiceClock
    let seconds: Double
    var body: some View {
        GeometryReader { bar in
            Rectangle().fill(BusinessInk.ink).frame(width: bar.size.width * (seconds > 0 ? min(clock.position / seconds, 1) : 0))
        }
        .frame(height: 2.5)
        .accessibilityHidden(true)
    }
}

// MARK: - Recording

/// Hold, slide, let go. UIKit's own recogniser, because it says when iOS takes the finger away.
struct ChatHoldGesture: UIGestureRecognizerRepresentable {
    enum Event {
        case down
        case moved(CGSize)
        case up
        /// A call, an alert: nobody has let go on purpose.
        case lost
    }

    let act: (Event) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        return press
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Start { Start() }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        let point = context.converter.location(in: .global), start = context.coordinator.point
        let way = CGSize(width: point.x - start.x, height: point.y - start.y)
        switch press.state {
        case .began:
            context.coordinator.point = point
            act(.down)
        case .changed: act(.moved(way))
        case .ended:
            // After a quick flick this is the only place that knows how far the finger came. Without it a recording that
            // was thrown away would be sent.
            act(.moved(way))
            act(.up)
        case .cancelled, .failed: act(.lost)
        default: break
        }
    }

    final class Start { var point = CGPoint.zero }
}

/// What the row of the composer turns into while a voice message is recorded, and until it is sent.
struct ChatRecordingRow: View {
    @ObservedObject var recorder: VoiceRecorder
    let conversationID: String
    /// How far the finger has moved to the left, 0 to 110.
    let slide: CGFloat
    let send: () -> Void
    @ObservedObject private var player = VoicePlayer.shared
    @State private var waveWidth: CGFloat = 1

    var body: some View {
        switch recorder.phase(in: conversationID) {
        case .idle: EmptyView()
        case .recording(false): held
        case .recording(true): locked
        case .preview(let take): preview(take)
        }
    }

    private var time: some View {
        HStack(spacing: 8) {
            ChatRecordingDot()
            // 0:07,4
            Text("\(ChatMedia.clock(recorder.seconds))\(AppLanguage.current == .en ? "." : ",")\(Int(recorder.seconds * 10) % 10)")
                .font(.system(size: 16, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("chat.voice.recording".localized)
        .accessibilityValue(ChatSpoken.duration(recorder.seconds))
        .accessibilityIdentifier("chat.voice.time")
    }

    private var live: some View {
        // The newest on the right, empty places on the left while the recording is young.
        ChatWave(levels: Array((Array(repeating: 0, count: 34) + recorder.levels).suffix(34)), played: JourneyVisual.coral, rest: JourneyVisual.coral).frame(height: 24)
    }

    private var held: some View {
        HStack(spacing: 10) {
            time
            live.frame(width: 64)
            Spacer(minLength: 0)
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .black))
                Text("chat.voice.slide".localized).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(JourneyVisual.secondaryText)
            .offset(x: -slide * 0.6)
            .opacity(Double(1 - slide / 130))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .frame(maxWidth: .infinity)
        .background(JourneyVisual.softSurface, in: Capsule())
        .clipShape(Capsule())
    }

    private var locked: some View {
        HStack(spacing: 8) {
            round("trash.fill", key: "chat.voice.discard", id: "chat.voice.discard", ink: JourneyVisual.coral) { recorder.discard(in: conversationID) }
            HStack(spacing: 10) {
                time
                live
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(JourneyVisual.softSurface, in: Capsule())
            round("stop.fill", key: "chat.voice.stop", id: "chat.voice.stop", ink: JourneyVisual.primaryText) { recorder.stop() }
            sendButton
        }
    }

    private func preview(_ take: VoiceTake) -> some View {
        let isCurrent = player.track?.messageID == take.id
        let levels = ChatMedia(kind: .voice, waveform: take.waveform).levels
        return HStack(spacing: 8) {
            round("trash.fill", key: "chat.voice.discard", id: "chat.voice.discard", ink: JourneyVisual.coral) {
                if isCurrent { player.stop() }
                recorder.discard(in: conversationID)
            }
            HStack(spacing: 10) {
                Button { player.toggle(take, conversationID: conversationID) } label: {
                    Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .black))
                        .foregroundStyle(BusinessInk.ink)
                        .frame(width: 34, height: 34)
                        .background(JourneyVisual.lime, in: Circle())
                        .contentShape(Rectangle().inset(by: -6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel((isCurrent && player.isPlaying ? "chat.voice.pause" : "chat.voice.play").localized)
                .accessibilityIdentifier("chat.voice.listen")
                Group {
                    if isCurrent {
                        ChatLiveWave(clock: player.clock, seconds: take.seconds, levels: levels, played: JourneyVisual.accentStrong, rest: JourneyVisual.primaryText.opacity(0.26))
                    } else {
                        ChatWave(levels: levels, progress: 0, played: JourneyVisual.accentStrong, rest: JourneyVisual.primaryText.opacity(0.5))
                    }
                }
                .frame(height: 26)
                .contentShape(Rectangle())
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { waveWidth = $0 }
                .gesture(ChatSeekGesture(width: waveWidth) { fraction in
                    if !isCurrent { player.toggle(take, conversationID: conversationID) }
                    player.seek(to: fraction)
                })
                Group {
                    if isCurrent { ChatLiveTime(clock: player.clock, seconds: take.seconds) } else { Text(ChatMedia.clock(take.seconds.rounded())) }
                }
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(JourneyVisual.primaryText)
                .fixedSize()
                .accessibilityLabel(ChatSpoken.duration(take.seconds))
            }
            .padding(.leading, 6)
            .padding(.trailing, 14)
            .frame(height: 46)
            .background(JourneyVisual.softSurface, in: Capsule())
            sendButton
        }
    }

    private var sendButton: some View {
        Button(action: send) {
            Image(systemName: "arrow.up")
                .font(.system(size: 19, weight: .black))
                .foregroundStyle(BusinessInk.ink)
                .frame(width: 46, height: 46)
                .background(JourneyVisual.lime, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.88, hapticStyle: .medium))
        .accessibilityLabel("chat.voice.send".localized)
        .accessibilityIdentifier("chat.voice.send")
    }

    private func round(_ icon: String, key: String, id: String, ink: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(ink)
                .frame(width: 46, height: 46)
                .background(JourneyVisual.softSurface, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
        .accessibilityLabel(key.localized)
        .accessibilityIdentifier(id)
    }
}

private struct ChatRecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let dot = Circle().fill(JourneyVisual.coral).frame(width: 11, height: 11)
        if reduceMotion { dot } else {
            dot.phaseAnimator([1.0, 0.25]) { view, phase in view.opacity(phase) } animation: { _ in .easeInOut(duration: 0.6) }
        }
    }
}

/// The lock above the finger. It fills up on the way there.
struct ChatLockHint: View {
    /// 0 to 1.
    let progress: Double
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: progress >= 1 ? "lock.fill" : "lock.open.fill").font(.system(size: 17, weight: .bold))
            Image(systemName: "chevron.up").font(.system(size: 12, weight: .black)).opacity(0.6)
        }
        .foregroundStyle(JourneyVisual.primaryText)
        .frame(width: 46, height: 72)
        .background(JourneyVisual.pageBackground, in: Capsule())
        .overlay(alignment: .bottom) { Capsule().fill(JourneyVisual.lime.opacity(0.5)).frame(height: 72 * progress).clipShape(Capsule()) }
        .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}
