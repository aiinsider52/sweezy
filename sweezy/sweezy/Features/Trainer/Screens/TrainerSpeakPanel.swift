import SwiftUI

/// "Listen and repeat" in the black panel: in the conversation for a corrected sentence, and as a task.
struct TrainerSpeakPanel: View {
    @StateObject var practice: SpeakPractice
    /// The conversation has no other place for the sentence. A task shows it on the page.
    var showsSentence = true
    let doneTitle: String
    /// The partner on the stage listens, too.
    var onPhase: (SpeakPractice.Phase) -> Void = { _ in }
    /// `nil` if nothing was said.
    let done: (SpokenMatch?) -> Void
    @State private var best: SpokenMatch?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isListening: Bool { practice.phase == .listening }

    var body: some View {
        VStack(spacing: 16) {
            TrainerPanelText(most: 220) { result }
            if practice.listenerState.needsTyping { TrainerListenerLine(state: practice.listenerState) }
            if isListening { TrainerWave(meter: practice.meter) }
            HStack(alignment: .top, spacing: 8) {
                TrainerSideButton(icon: "speaker.wave.2.fill", title: "trainer.talk.replay".trainer) { practice.play() }
                    .accessibilityIdentifier("trainer.speak.play")
                    .opacity(practice.hasVoice && !isListening ? 1 : 0.35)
                    .disabled(!practice.hasVoice || isListening)
                TrainerMainButton(icon: isListening ? "stop.fill" : "mic.fill", label: (isListening ? "trainer.talk.listening" : "trainer.task.speak").trainer,
                                  isListening: isListening, isActive: !practice.listenerState.needsTyping, action: practice.mainButton)
                    .padding(.horizontal, 10)
                    .padding(.top, 4)
                TrainerSideButton(icon: "tortoise.fill", title: "trainer.talk.slower".trainer) { practice.play(slowly: true) }
                    .opacity(practice.hasVoice && !isListening ? 1 : 0.35)
                    .disabled(!practice.hasVoice || isListening)
            }
            Button {
                practice.stop()
                done(best)
            } label: { TrainerButtonLabel(title: doneTitle, look: best == nil ? .onBlack : .lime) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .accessibilityIdentifier("trainer.speak.done")
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 10)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background { TrainerPanelBackground() }
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: practice.phase)
        .onAppear { practice.open(playsFirst: !UIAccessibility.isVoiceOverRunning) }
        .onDisappear { practice.stop() }
        .onChange(of: practice.phase) { _, phase in
            onPhase(phase)
            guard case .result(let match) = phase else { return }
            // The best of several tries counts.
            if best?.isGood != true || match.isPerfect { best = match }
            if match.isGood { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            UIAccessibility.post(notification: .announcement, argument: match.isPerfect ? "trainer.heard.all".trainer : "trainer.heard.title".trainer)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.speak.panel")
    }

    @ViewBuilder private var result: some View {
        VStack(spacing: 10) {
            switch practice.phase {
            case .result(let match):
                Text((match.isPerfect ? "trainer.heard.all" : "trainer.heard.some").trainer)
                    .trainerFont(16, .bold, most: 1.6).foregroundColor(.white)
                TrainerHeardWords(match: match).environment(\.colorScheme, .dark)
                Text("trainer.heard.note".trainer).trainerFont(13, most: 1.5).foregroundColor(PaperworkStyle.inkSecondary)
            case .silent:
                sentence
                Text("trainer.speech.nothing".trainer).trainerFont(15, .semibold, most: 1.6).foregroundColor(PaperworkStyle.inkSecondary)
            case .listening:
                sentence
                Text(practice.heard.isEmpty ? "trainer.talk.listening".trainer : practice.heard)
                    .trainerFont(16, .semibold, most: 1.6).foregroundColor(.white.opacity(showsSentence ? 0.6 : 0.9))
            default:
                sentence
                Text("trainer.task.speak".trainer).trainerFont(15, .semibold, most: 1.6).foregroundColor(PaperworkStyle.inkSecondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var sentence: some View {
        if showsSentence { Text(practice.sentence).trainerFont(20, .heavy, most: 1.6).foregroundColor(.white) }
    }
}
