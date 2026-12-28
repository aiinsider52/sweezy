import SwiftUI

// MARK: Parts of the black panel

/// Loudness while the person speaks. The newest value is on the right.
struct TrainerWave: View {
    @ObservedObject var meter: VoiceMeter
    var isListening = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(Array(meter.levels.enumerated()), id: \.offset) { index, level in
                let level = CGFloat(min(max(level, 0), 1))
                Capsule()
                    .fill(JourneyVisual.lime.opacity(reduceMotion ? 0.3 + 0.7 * level : 0.45 + 0.55 * level))
                    // Smaller towards the edges, so that the wave seems to come out of the button.
                    .frame(maxWidth: 4)
                    .frame(height: reduceMotion ? 12 : 4 + 34 * level * edge(index))
            }
        }
        .frame(height: 40)
        .animation(reduceMotion ? nil : .linear(duration: 0.07), value: meter.levels)
        .opacity(isListening ? 1 : 0)
        .accessibilityHidden(true)
    }

    private func edge(_ index: Int) -> CGFloat {
        let middle = CGFloat(VoiceMeter.bars - 1) / 2
        return 0.35 + 0.65 * (1 - abs(CGFloat(index) - middle) / middle)
    }
}

/// A ring that fills up in the given time. A new `id` starts it again.
private struct TrainerTimerRing: View {
    let seconds: TimeInterval
    @State private var isFull = false

    var body: some View {
        Circle()
            .trim(from: 0, to: isFull ? 1 : 0)
            .stroke(JourneyVisual.lime, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .onAppear { withAnimation(.linear(duration: seconds)) { isFull = true } }
            .accessibilityHidden(true)
    }
}

/// The big lime button.
struct TrainerMainButton: View {
    let icon: String
    let label: String
    var ring: TimeInterval?
    /// Changes when the ring has to start again.
    var ringID = 0
    var isListening = false
    var isActive = true
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathes = false

    var body: some View {
        Button(action: action) {
            ZStack {
                if isListening, !reduceMotion {
                    Circle().fill(JourneyVisual.lime.opacity(0.18))
                        .scaleEffect(breathes ? 1.28 : 1.02)
                        .onAppear { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { breathes = true } }
                        .onDisappear { breathes = false }
                }
                if let ring {
                    Circle().stroke(Color.white.opacity(0.16), lineWidth: 4).padding(-9)
                    TrainerTimerRing(seconds: ring).padding(-9).id(ringID)
                }
                Circle().fill(isActive ? JourneyVisual.lime : PaperworkStyle.inkRaised)
                Image(systemName: icon)
                    .font(.system(size: 31, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundColor(isActive ? .black : JourneyVisual.lime)
                    .symbolEffect(.variableColor.iterative, options: .repeating, isActive: !isActive && !reduceMotion)
            }
            .frame(width: 84, height: 84)
            .contentShape(Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.93, hapticStyle: .medium))
        .disabled(!isActive)
        .accessibilityLabel(label)
        .accessibilityIdentifier("trainer.main")
    }
}

/// 52 points with its name below.
struct TrainerSideButton: View {
    let icon: String
    let title: String
    var isOn = false
    var nudge = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .bold))
                    .symbolEffect(.bounce, value: nudge)
                    .foregroundColor(isOn ? .black : .white)
                    .frame(width: 52, height: 52)
                    .background(isOn ? JourneyVisual.lime : PaperworkStyle.inkRaised, in: Circle())
                Text(title)
                    .trainerFont(12, .semibold, most: 1.35)
                    .foregroundColor(PaperworkStyle.inkSecondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// Text that scrolls when it is longer than the panel can be. The end stays in view.
struct TrainerPanelText<Content: View>: View {
    var most: CGFloat = 132
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView(showsIndicators: false) {
            content
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(height, 24), most))
    }
}

struct TrainerPanelBackground: View {
    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous)
            .fill(PaperworkStyle.ink)
            .overlay(alignment: .top) {
                UnevenRoundedRectangle(topLeadingRadius: 32, topTrailingRadius: 32, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
            }
            .ignoresSafeArea(edges: .bottom)
    }
}

/// A line about the microphone or the language, with a way out if there is one.
struct TrainerListenerLine: View {
    let state: ListenerState

    var body: some View {
        switch state {
        case .unknown, .ready:
            EmptyView()
        case .downloading(let part):
            VStack(alignment: .leading, spacing: 8) {
                text("trainer.speech.downloading".trainer(Int(part * 100)), "trainer.speech.downloading.text".trainer)
                Capsule().fill(PaperworkStyle.inkRaised).frame(height: 6)
                    .overlay { Capsule().fill(JourneyVisual.lime).scaleEffect(x: max(part, 0.02), anchor: .leading) }
                    .clipShape(Capsule())
                    .animation(.easeOut(duration: 0.3), value: part)
                    .accessibilityHidden(true)
            }
        case .needsNetwork:
            text("trainer.speech.network".trainer, nil)
        case .unsupported:
            text("trainer.speech.unsupported".trainer, nil)
        case .microphoneDenied:
            HStack(spacing: 12) {
                text("trainer.mic.denied.title".trainer, "trainer.mic.denied.text".trainer)
                Button {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(settings) }
                } label: {
                    Text("trainer.mic.settings".trainer)
                        .trainerFont(14, .heavy, most: 1.5)
                        .foregroundColor(.black)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .background(JourneyVisual.lime, in: Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
                .accessibilityIdentifier("trainer.settings")
            }
        }
    }

    private func text(_ title: String, _ more: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).trainerFont(15, .bold, most: 1.6).foregroundColor(.white)
            if let more { Text(more).trainerFont(14, most: 1.6).foregroundColor(PaperworkStyle.inkSecondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: The panel

/// The lower half of the conversation: what the phone hears, and one big button.
struct TrainerTalkPanel: View {
    @ObservedObject var conversation: TrainerConversation
    let finish: () -> Void
    let openTasks: () -> Void
    let openPlus: () -> Void
    @State private var showsHints = false
    @State private var nudge = 0
    @FocusState private var isWriting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private typealias Phase = TrainerConversation.Phase
    private var phase: TrainerConversation.Phase { conversation.phase }
    /// Whoever types keeps the field and the keyboard, also while the partner thinks and speaks.
    private var isTyping: Bool { phase == .typing || (conversation.answersByKeyboard && (phase == .sending || phase == .partnerSpeaking)) }
    /// The correction is read first. The button brings the next question at once.
    private var isHolding: Bool { conversation.heldID != nil }

    var body: some View {
        VStack(spacing: 14) {
            if conversation.listenerState.needsTyping, isTyping { TrainerListenerLine(state: conversation.listenerState) }
            if showsHints, !conversation.hints.isEmpty { hints }
            if isTyping { field } else {
                switch phase {
                case .failed(let error): failure(error)
                case .finished: end
                default: talk
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 10)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background { TrainerPanelBackground() }
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: phase)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: showsHints)
        .onChange(of: isTyping) { _, isTyping in isWriting = isTyping }
        .onChange(of: phase) { _, phase in
            if phase == .sending || phase == .listening { showsHints = false }
        }
        .task(id: phase) {
            // Whoever does not know what to say may not have seen the bulb.
            guard phase == .ready, !showsHints, !conversation.hints.isEmpty else { return }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { nudge += 1 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.panel")
    }

    // MARK: Talking

    private var talk: some View {
        VStack(spacing: 16) {
            TrainerPanelText { line }
            TrainerWave(meter: conversation.meter, isListening: phase == .listening)
                .frame(height: phase == .listening ? 40 : 0)
                .clipped()
            HStack(alignment: .top, spacing: 8) {
                left.frame(maxWidth: .infinity)
                main.padding(.horizontal, 10).padding(.top, 4)
                right.frame(maxWidth: .infinity)
            }
            .padding(.bottom, 4)
        }
    }

    @ViewBuilder private var line: some View {
        switch phase {
        case .listening where !(conversation.live.settled + conversation.live.open).isEmpty:
            VStack(spacing: 6) {
                (Text(conversation.live.settled).foregroundColor(.white) + Text(conversation.live.open).foregroundColor(.white.opacity(0.55)))
                    .trainerFont(18, .semibold, most: 1.7)
                    .multilineTextAlignment(.center)
                    .accessibilityHidden(true)
                if let left = conversation.secondsLeft { small("trainer.talk.seconds_left".trainer(left)) }
                if conversation.note == .noisy { small("trainer.speech.noise".trainer) }
            }
        case .listening:
            VStack(spacing: 6) {
                big("trainer.talk.listening".trainer)
                if let left = conversation.secondsLeft { small("trainer.talk.seconds_left".trainer(left)) }
                if conversation.note == .noisy { small("trainer.speech.noise".trainer) }
            }
        case .reviewing:
            Button(action: conversation.type) {
                VStack(spacing: 6) {
                    small("trainer.talk.check".trainer)
                    Text(conversation.draft)
                        .trainerFont(18, .semibold, most: 1.7)
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("trainer.talk.answer".trainer + ": " + conversation.draft)
            .accessibilityHint("trainer.talk.edit".trainer)
            .accessibilityIdentifier("trainer.heard")
        case .sending:
            big((conversation.isSlow ? "trainer.talk.slow" : "trainer.talk.thinking").trainer)
        case .partnerSpeaking:
            big((isHolding ? "trainer.fix.title" : "trainer.talk.speaking").trainer)
        default:
            VStack(spacing: 6) {
                if let note = conversation.note { big(text(note)) } else { big("trainer.talk.tap".trainer) }
                if !conversation.keptText.isEmpty { small(conversation.keptText) }
            }
        }
    }

    private func text(_ note: TrainerConversation.Note) -> String {
        switch note {
        case .nothingHeard: return "trainer.speech.nothing".trainer
        case .noisy: return "trainer.speech.noise".trainer
        case .paused: return "trainer.speech.paused".trainer
        }
    }

    private func big(_ text: String) -> some View {
        Text(text).trainerFont(17, .bold, most: 1.6).foregroundColor(.white).multilineTextAlignment(.center)
            .accessibilityIdentifier("trainer.line")
    }

    private func small(_ text: String) -> some View {
        Text(text).trainerFont(13, .semibold, most: 1.6).foregroundColor(PaperworkStyle.inkSecondary).multilineTextAlignment(.center)
    }

    private var main: some View {
        TrainerMainButton(
            icon: icon, label: label,
            ring: phase == .listening ? TimeInterval(TrainerConversation.longestListening) : conversation.reviewTime,
            ringID: phase == .listening ? 1 : 2,
            isListening: phase == .listening, isActive: phase != .sending, action: conversation.mainButton
        )
    }

    private var icon: String {
        switch phase {
        case .listening: return "stop.fill"
        case .reviewing: return "arrow.up"
        case .sending: return "ellipsis"
        default: return isHolding ? "arrow.right" : "mic.fill"
        }
    }

    private var label: String {
        switch phase {
        case .listening: return "trainer.talk.listening".trainer
        case .reviewing: return "trainer.talk.send".trainer
        case .sending: return "trainer.talk.thinking".trainer
        default: return isHolding ? "common.next".localized : "trainer.talk.tap".trainer
        }
    }

    @ViewBuilder private var left: some View {
        if phase == .reviewing {
            TrainerSideButton(icon: "arrow.counterclockwise", title: "trainer.talk.say_again".trainer, action: conversation.sayAgain)
                .accessibilityIdentifier("trainer.say_again")
        } else if phase != .sending, !isHolding, !conversation.hints.isEmpty {
            hintButton
        } else {
            Color.clear.frame(height: 1)
        }
    }

    @ViewBuilder private var right: some View {
        if phase == .reviewing {
            TrainerSideButton(icon: "pencil", title: "trainer.talk.edit".trainer, action: conversation.type).accessibilityIdentifier("trainer.edit")
        } else if phase != .sending {
            TrainerSideButton(icon: "keyboard", title: "trainer.talk.type".trainer, action: conversation.type).accessibilityIdentifier("trainer.type")
        } else {
            Color.clear.frame(height: 1)
        }
    }

    private var hintButton: some View {
        TrainerSideButton(icon: "lightbulb.fill", title: "trainer.talk.hint".trainer, isOn: showsHints, nudge: nudge) { showsHints.toggle() }
            .accessibilityIdentifier("trainer.hint")
    }

    // MARK: What can I say?

    private var hints: some View {
        VStack(spacing: 8) {
            ForEach(conversation.hints, id: \.self) { hint in
                HStack(spacing: 4) {
                    Button {
                        showsHints = false
                        conversation.use(hint: hint)
                    } label: {
                        Text(hint)
                            .trainerFont(16, .bold, most: 1.7)
                            .foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                    if conversation.hasVoice { TrainerSpeakerButton(sentence: hint) { conversation.read(hint) } }
                }
                .padding(.leading, 16)
                .padding(.trailing, 8)
                .padding(.vertical, 6)
                .background(PaperworkStyle.inkRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    // MARK: Typing

    private var field: some View {
        VStack(spacing: 12) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("trainer.talk.type_placeholder".trainer, text: $conversation.draft,
                          prompt: Text("trainer.talk.type_placeholder".trainer).foregroundColor(PaperworkStyle.inkSecondary.opacity(0.8)), axis: .vertical)
                    .trainerFont(17, .medium, most: 1.6)
                    .foregroundColor(.white)
                    .tint(JourneyVisual.lime)
                    .lineLimit(1...4)
                    .focused($isWriting)
                    // The keyboard must not put right what the person came to learn.
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.sentences)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .frame(minHeight: 52)
                    .background(PaperworkStyle.inkRaised, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .accessibilityIdentifier("trainer.field")
                let isWaiting = phase == .sending
                let isEmpty = isWaiting || (!isHolding && conversation.draft.trimmed.isEmpty)
                Button(action: conversation.mainButton) {
                    Image(systemName: isWaiting ? "ellipsis" : isHolding ? "arrow.right" : "arrow.up")
                        .contentTransition(.symbolEffect(.replace))
                        .font(.system(size: 21, weight: .heavy))
                        .foregroundColor(isEmpty ? PaperworkStyle.inkSecondary : .black)
                        .frame(width: 52, height: 52)
                        .background(isEmpty ? PaperworkStyle.inkRaised : JourneyVisual.lime, in: Circle())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .medium))
                .disabled(isEmpty)
                .accessibilityLabel(isWaiting ? "trainer.talk.thinking".trainer : isHolding ? "common.next".localized : "trainer.talk.send".trainer)
                .accessibilityIdentifier("trainer.send")
            }
            // The same height while the partner thinks, so that nothing jumps.
            HStack(spacing: 10) {
                if phase == .sending { Color.clear.frame(height: 44) }
                if !conversation.hints.isEmpty, !isHolding {
                    pill("lightbulb.fill", "trainer.talk.hint".trainer, isOn: showsHints) { showsHints.toggle() }.accessibilityIdentifier("trainer.hint")
                }
                if !conversation.listenerState.needsTyping, phase != .sending {
                    pill("mic.fill", "trainer.talk.speak".trainer, isOn: false, action: conversation.listen).accessibilityIdentifier("trainer.speak")
                }
            }
        }
        .padding(.bottom, 4)
        .onAppear { isWriting = true }
    }

    private func pill(_ icon: String, _ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                Text(title).lineLimit(2).minimumScaleFactor(0.8)
            }
            .trainerFont(14, .bold, most: 1.5)
            .foregroundColor(isOn ? .black : .white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isOn ? JourneyVisual.lime : PaperworkStyle.inkRaised, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
    }

    // MARK: When it did not work, and the end

    @ViewBuilder private func failure(_ error: TrainerError) -> some View {
        switch error {
        case .plusRequired:
            obstacle("trainer.quota.free_empty.title".trainer, TrainerObstacle.weekText(plusDaily: TrainerQuotaStore.shared.quota?.plusDaily ?? 3)) {
                button("trainer.quota.do_tasks".trainer, .lime, openTasks)
                if Sales.isOpen { button("trainer.quota.see_plus".trainer, .onBlack, openPlus) }
            }
        case .dayUsedUp:
            obstacle("trainer.quota.plus_empty.title".trainer, "trainer.quota.plus_empty.text".trainer) { button("trainer.quota.do_tasks".trainer, .lime, openTasks) }
        case .unavailable:
            obstacle("trainer.error.unavailable".trainer, nil) { button("trainer.quota.do_tasks".trainer, .lime, openTasks) }
        case .closed:
            obstacle("trainer.error.closed".trainer, nil) { summaryButton }
        case .offline:
            obstacle("trainer.error.offline.title".trainer, "trainer.error.failed".trainer) { again }
        case .failed:
            obstacle("trainer.error.failed".trainer, nil) { again }
        }
    }

    @ViewBuilder private var again: some View {
        button("trainer.error.retry".trainer, .lime, conversation.retry).accessibilityIdentifier("trainer.retry")
        button("trainer.talk.edit".trainer, .onBlack, conversation.type)
    }

    private func obstacle(_ title: String, _ text: String?, @ViewBuilder buttons: () -> some View) -> some View {
        VStack(spacing: 16) {
            TrainerPanelText {
                VStack(spacing: 6) {
                    big(title)
                    if let text { small(text) }
                }
            }
            VStack(spacing: 10) { buttons() }
        }
    }

    private func button(_ title: String, _ look: TrainerButtonLabel.Look, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { TrainerButtonLabel(title: title, look: look) }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
    }

    private var summaryButton: some View { button("trainer.leave.summary".trainer, .lime, finish).accessibilityIdentifier("trainer.summary.open") }

    private var end: some View {
        VStack(spacing: 14) {
            big("trainer.summary.title".trainer)
            summaryButton
        }
        .padding(.bottom, 4)
    }
}
