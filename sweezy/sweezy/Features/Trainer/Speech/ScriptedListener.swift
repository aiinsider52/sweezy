#if DEBUG
import Foundation

/// Plays fixed sentences instead of listening: for tests, previews and the Simulator, which has no speech recognition.
@MainActor
final class ScriptedListener: TrainerListening {
    private(set) var state: ListenerState
    var onState: ((ListenerState) -> Void)?
    var onText: ((String, String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onInterruption: (() -> Void)?

    var answers: [HeardAnswer]
    /// What `start()` changes the state to: the person refuses the microphone.
    var refusesMicrophone = false
    /// Without this the whole text comes with `finish()` only.
    var showsLiveText: Bool
    private(set) var starts = 0
    private(set) var preparedLanguages: [String] = []
    private var current: HeardAnswer?
    private var playing: Task<Void, Never>?

    init(_ answers: [HeardAnswer], state: ListenerState = .ready, showsLiveText: Bool = false) {
        self.answers = answers
        self.state = state
        self.showsLiveText = showsLiveText
    }

    convenience init(_ sentences: String...) { self.init(sentences.map { HeardAnswer(text: $0) }) }

    func set(_ state: ListenerState) {
        self.state = state
        onState?(state)
    }

    func prepare(language: String, country: ResidenceCountry) async { preparedLanguages.append(language) }

    func start() async throws {
        starts += 1
        if refusesMicrophone {
            set(.microphoneDenied)
            throw CancellationError()
        }
        let answer = answers.isEmpty ? HeardAnswer() : answers.removeFirst()
        current = answer
        guard showsLiveText else { return }
        let words = answer.text.split(separator: " ")
        playing = Task { [weak self] in
            for step in 0..<400 {
                guard !Task.isCancelled else { return }
                let heard = min(step / 5, words.count)
                self?.onLevel?(heard < words.count ? 0.35 + 0.5 * abs(sin(Float(step) * 0.7)) : 0.06)
                let settled = words.prefix(max(heard - 2, 0)), open = words.prefix(heard).dropFirst(settled.count)
                self?.onText?(settled.joined(separator: " "), (settled.isEmpty ? "" : " ") + open.joined(separator: " "))
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }

    func finish() async -> HeardAnswer {
        playing?.cancel()
        defer { current = nil }
        return current ?? HeardAnswer()
    }

    func cancel() {
        playing?.cancel()
        current = nil
    }
}

/// Says nothing, remembers what it was asked to say, and reports the words evenly over the time.
@MainActor
final class ScriptedSpeaker: TrainerSpeaking {
    var onWord: ((SpokenWord?) -> Void)?
    private(set) var isSpeaking = false
    private(set) var spoken: [(text: String, language: String)] = []
    private(set) var stops = 0
    /// How long a sentence takes. Zero ends it at once.
    var seconds: TimeInterval = 0
    /// Some voices say a sentence without telling its words.
    var tellsWords = true
    var voices: Set<String> = ["de", "fr", "it", "en", "uk"]
    private var speaking: Task<Void, Never>?

    func speak(_ text: String, language: String, country: ResidenceCountry, pace: SpeechPace) async {
        spoken.append((text, language))
        isSpeaking = true
        let words = text.split(whereSeparator: \.isWhitespace)
        let pause = UInt64(seconds / Double(max(words.count, 1)) * 1_000_000_000)
        let task = Task { [weak self] in
            for word in words {
                guard !Task.isCancelled else { return }
                if self?.tellsWords == true { self?.onWord?(SpokenWord(text: text, range: word.startIndex..<word.endIndex)) }
                if pause > 0 { try? await Task.sleep(nanoseconds: pause) }
            }
        }
        speaking = task
        await task.value
        // A new sentence has taken over.
        guard speaking == task else { return }
        isSpeaking = false
        onWord?(nil)
    }

    func stop() {
        stops += 1
        speaking?.cancel()
    }

    func hasVoice(language: String) -> Bool { voices.contains(language) }
    func hasOnlyBasicVoice(language: String) -> Bool { true }
}
#endif
