import SwiftUI
import UIKit

/// The finger on the microphone: a short tap records hands-free, holding records until it lets go,
/// sliding to the left throws the recording away, sliding up locks it.
@MainActor
@Observable
final class VoiceHold {
    /// Shorter than this is a tap.
    static let tapTime: Duration = .milliseconds(200)
    static let cancelDistance: CGFloat = 110
    static let lockDistance: CGFloat = 70
    static let hintTime: Duration = .seconds(2)

    enum Outcome { case take(VoiceTake), denied }

    private enum Finger { case up, waiting, recording, done }

    /// 0 to 110.
    private(set) var slide: CGFloat = 0
    /// 0 to 70.
    private(set) var lift: CGFloat = 0
    /// "Hold to record, or tap once."
    private(set) var isHintShown = false
    @ObservationIgnored private var finger = Finger.up
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private var hint: Task<Void, Never>?

    let recorder: VoiceRecorder
    let conversationID: String
    @ObservationIgnored var onOutcome: (Outcome) -> Void = { _ in }
    /// Haptics, replaced in tests.
    @ObservationIgnored var feel: (Touch) -> Void = Touch.play

    enum Touch {
        case start, lock, cancel, hint

        @MainActor static func play(_ touch: Touch) {
            switch touch {
            case .start, .hint: UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .lock: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .cancel: UINotificationFeedbackGenerator().notificationOccurred(.warning)
            }
        }
    }

    init(recorder: VoiceRecorder, conversationID: String) {
        self.recorder = recorder
        self.conversationID = conversationID
    }

    func act(_ event: ChatHoldGesture.Event) {
        switch event {
        case .down: down()
        case .moved(let distance): move(distance)
        case .up: up()
        case .lost: lost()
        }
    }

    /// A short tap, or a tap with VoiceOver: nobody has to hold anything.
    func tap() {
        isHintShown = false
        Task { await begin(locked: true) }
    }

    private func down() {
        finger = .waiting
        slide = 0
        lift = 0
        starting?.cancel()
        starting = Task { [weak self] in
            try? await Task.sleep(for: Self.tapTime)
            guard !Task.isCancelled, let self, self.finger == .waiting else { return }
            await self.hold()
        }
    }

    /// The finger has stayed long enough.
    func hold() async {
        guard finger == .waiting else { return }
        finger = .recording
        isHintShown = false
        await begin(locked: false)
        if recorder.phase(in: conversationID) == .idle { finger = .done }
    }

    private func begin(locked: Bool) async {
        switch await recorder.begin(in: conversationID, locked: locked) {
        case .started: feel(.start)
        case .denied: onOutcome(.denied)
        // The recorder has left a sentence, or it is busy.
        case .failed: break
        }
    }

    private var isHeld: Bool { recorder.phase(in: conversationID) == .recording(locked: false) }

    private func move(_ distance: CGSize) {
        guard finger == .recording, isHeld else { return }
        slide = min(max(-distance.width, 0), Self.cancelDistance)
        lift = min(max(-distance.height, 0), Self.lockDistance)
        // The longer way wins, so a crooked slide does not do two things.
        if slide >= Self.cancelDistance {
            recorder.discard(in: conversationID)
            feel(.cancel)
            rest()
        } else if lift >= Self.lockDistance, lift > slide {
            recorder.lock()
            feel(.lock)
            rest()
        }
    }

    private func up() {
        starting?.cancel()
        switch finger {
        case .waiting:
            finger = .up
            tap()
        case .recording where isHeld:
            rest()
            if let take = recorder.finish() {
                onOutcome(.take(take))
            } else if recorder.notes[conversationID] == nil {
                showHint()
            }
        default: rest()
        }
    }

    /// iOS took the finger away. What is there already is kept, but not sent.
    private func lost() {
        starting?.cancel()
        let wasHeld = finger == .recording && isHeld
        rest()
        if wasHeld { recorder.stop() }
    }

    private func rest() {
        finger = .done
        slide = 0
        lift = 0
    }

    private func showHint() {
        isHintShown = true
        feel(.hint)
        hint?.cancel()
        hint = Task { [weak self] in
            try? await Task.sleep(for: Self.hintTime)
            if !Task.isCancelled { self?.isHintShown = false }
        }
    }
}
