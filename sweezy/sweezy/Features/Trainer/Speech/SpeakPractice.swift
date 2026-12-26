import Combine
import Foundation

/// "Listen and repeat" for one sentence: play it, say it, see which words the phone heard.
@MainActor
final class SpeakPractice: ObservableObject {
    enum Phase: Equatable { case ready, playing, listening, result(SpokenMatch), silent }

    let sentence: String
    let language: String
    let country: ResidenceCountry
    let level: TrainerLevel
    let meter = VoiceMeter()
    @Published private(set) var phase = Phase.ready
    @Published private(set) var heard = ""
    @Published private(set) var listenerState: ListenerState

    private let listener: TrainerListening
    private let speaker: TrainerSpeaking
    private var step = 0

    init(sentence: String, language: String, level: TrainerLevel, country: ResidenceCountry, listener: TrainerListening, speaker: TrainerSpeaking) {
        self.sentence = sentence
        self.language = language
        self.level = level
        self.country = country
        self.listener = listener
        self.speaker = speaker
        listenerState = listener.state
    }

    var hasVoice: Bool { speaker.hasVoice(language: language) }

    /// `playsFirst` is false with VoiceOver, so that two voices never talk over each other.
    func open(playsFirst: Bool) {
        listener.onState = { [weak self] in self?.listenerState = $0 }
        listener.onText = { [weak self] settled, open in self?.heard = settled + open }
        listener.onLevel = { [weak self] in self?.meter.add($0) }
        listener.onInterruption = { [weak self] in self?.stop() }
        listenerState = listener.state
        Task { await listener.prepare(language: language, country: country) }
        if playsFirst { play() }
    }

    func play(slowly: Bool = false) {
        guard hasVoice, phase != .listening else { return }
        speaker.stop()
        step += 1
        let current = step, before = phase
        phase = .playing
        Task {
            await speaker.speak(sentence, language: language, country: country, pace: slowly ? .slow : .level(level))
            guard current == step else { return }
            if case .result = before { phase = before } else { phase = .ready }
        }
    }

    func mainButton() {
        if phase == .listening { finish() } else { listen() }
    }

    private func listen() {
        guard !listenerState.needsTyping else { return }
        speaker.stop()
        step += 1
        let current = step
        heard = ""
        meter.reset()
        phase = .listening
        Task {
            do {
                try await listener.start()
                guard current == step else { return listener.cancel() }
                // A sentence is short. Nobody should have to wait for a forgotten microphone.
                try await Task.sleep(nanoseconds: 20_000_000_000)
                if current == step { finish() }
            } catch {
                if current == step { phase = .ready }
            }
        }
    }

    private func finish() {
        step += 1
        let current = step
        Task {
            let answer = await listener.finish()
            guard current == step else { return }
            guard !answer.text.isEmpty else { return phase = .silent }
            heard = answer.text
            phase = .result(SpokenMatch.compare(target: sentence, heard: answer.text, language: language))
        }
    }

    func stop() {
        step += 1
        speaker.stop()
        listener.cancel()
        if phase == .listening || phase == .playing { phase = .ready }
    }
}
