import AVFoundation

enum SpeechPace {
    case level(TrainerLevel), slow

    /// Relative to the normal speed of the voice.
    var factor: Float {
        switch self {
        case .level(.a1): return 0.80
        case .level(.a2): return 0.88
        case .level(.b1): return 0.95
        case .level(.b2): return 1.0
        case .slow: return 0.70
        }
    }
}

/// The word that is being said right now, as a part of the whole text.
struct SpokenWord: Equatable {
    let text: String
    let range: Range<String.Index>

    var word: String { String(text[range]) }
}

/// Says a sentence with the voice of the phone.
@MainActor
protocol TrainerSpeaking: AnyObject {
    var isSpeaking: Bool { get }
    /// Called just before every word, and with `nil` when the sentence is over or was stopped.
    var onWord: ((SpokenWord?) -> Void)? { get set }
    /// Returns when the sentence is finished or was stopped.
    func speak(_ text: String, language: String, country: ResidenceCountry, pace: SpeechPace) async
    func stop()
    func hasVoice(language: String) -> Bool
    /// The best voice for this language is the simple one every iPhone has. A better one can be downloaded.
    func hasOnlyBasicVoice(language: String) -> Bool
    /// The partner on the stage has to fit the voice.
    func gender(language: String, country: ResidenceCountry) -> SpeechVoice.Gender
}

extension TrainerSpeaking {
    func gender(language: String, country: ResidenceCountry) -> SpeechVoice.Gender { .unspecified }
}

/// What the choice of a voice depends on. `AVSpeechSynthesisVoice` cannot be made up in a test.
struct SpeechVoice: Equatable {
    enum Gender { case unspecified, male, female }

    let id: String
    let language: String
    /// 1 basic, 2 enhanced, 3 premium.
    let quality: Int
    var gender = Gender.unspecified

    /// The best voice for a language: quality first, then the country, and the robotic Eloquence voices last.
    static func best(for language: String, country: ResidenceCountry, among voices: [SpeechVoice]) -> SpeechVoice? {
        let wanted = SpeechLocale.identifiers(language: language, country: country)
        func score(_ voice: SpeechVoice) -> (Int, Int, Int) {
            (voice.id.contains("eloquence") ? 0 : 1, voice.quality, -(wanted.firstIndex(of: voice.language) ?? wanted.count))
        }
        return voices
            .filter { $0.language.prefix(2) == language.prefix(2) }
            .max { score($0) < score($1) }
    }
}

enum SpeechLocale {
    /// Wanted locales, the best one first.
    static func identifiers(language: String, country: ResidenceCountry) -> [String] {
        switch (language, country) {
        case ("de", .switzerland): return ["de-CH", "de-DE"]
        case ("de", .austria): return ["de-AT", "de-DE"]
        case ("de", .germany): return ["de-DE"]
        case ("fr", .switzerland): return ["fr-CH", "fr-FR"]
        case ("fr", _): return ["fr-FR"]
        case ("it", .switzerland): return ["it-CH", "it-IT"]
        case ("it", _): return ["it-IT"]
        case ("en", _): return ["en-GB", "en-US"]
        case ("uk", _): return ["uk-UA"]
        default: return [language]
        }
    }
}

@MainActor
final class SystemTrainerSpeaker: NSObject, TrainerSpeaking, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var voices: [SpeechVoice] = []
    private var request = 0
    private var finished: (utterance: AVSpeechUtterance, continuation: CheckedContinuation<Void, Never>)?

    override init() {
        super.init()
        synthesizer.delegate = self
        // The conversation sets the audio session for speaking and listening together.
        synthesizer.usesApplicationAudioSession = true
    }

    var onWord: ((SpokenWord?) -> Void)?
    var isSpeaking: Bool { finished != nil }

    func hasVoice(language: String) -> Bool { voice(language, .switzerland) != nil }

    func hasOnlyBasicVoice(language: String) -> Bool { voice(language, .switzerland)?.quality == 1 }

    func gender(language: String, country: ResidenceCountry) -> SpeechVoice.Gender { voice(language, country)?.gender ?? .unspecified }

    func speak(_ text: String, language: String, country: ResidenceCountry, pace: SpeechPace) async {
        stop()
        guard !text.trimmed.isEmpty, let voice = voice(language, country) else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(identifier: voice.id)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * pace.factor
        utterance.postUtteranceDelay = 0
        let current = request
        let use = await TrainerAudioSession.begin { [weak self] in self?.stop() }
        defer { TrainerAudioSession.end(use) }
        // Stopped, or asked for another sentence, while the sound was being switched on.
        guard current == request, !Task.isCancelled else { return }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume() }
                finished = (utterance, continuation)
                synthesizer.speak(utterance)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.end(of: utterance, stops: true) }
        }
    }

    func stop() {
        request += 1
        guard let utterance = finished?.utterance else { return }
        end(of: utterance, stops: true)
    }

    private func end(of utterance: AVSpeechUtterance, stops: Bool = false) {
        guard let finished, finished.utterance === utterance else { return }
        self.finished = nil
        if stops { synthesizer.stopSpeaking(at: .immediate) }
        onWord?(nil)
        finished.continuation.resume()
    }

    private func voice(_ language: String, _ country: ResidenceCountry) -> SpeechVoice? {
        if voices.isEmpty {
            voices = AVSpeechSynthesisVoice.speechVoices().map {
                SpeechVoice(id: $0.identifier, language: $0.language, quality: $0.quality.rawValue,
                            gender: $0.gender == .male ? .male : $0.gender == .female ? .female : .unspecified)
            }
        }
        return SpeechVoice.best(for: language, country: country, among: voices)
    }

    private func say(_ range: NSRange, of utterance: AVSpeechUtterance) {
        // A word of a sentence that was stopped can still arrive.
        guard finished?.utterance === utterance, let range = Range(range, in: utterance.speechString) else { return }
        onWord?(SpokenWord(text: utterance.speechString, range: range))
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        Task { @MainActor in say(characterRange, of: utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in end(of: utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in end(of: utterance) }
    }
}
