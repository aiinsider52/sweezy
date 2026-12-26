import AVFoundation
import Speech

/// The recogniser of this phone for one language. New phones have `SpeechTranscriber`, older ones the one of the keyboard.
enum SpeechEngine {
    case transcriber(SpeechTranscriber)
    case dictation(DictationTranscriber)

    var module: any SpeechModule {
        switch self {
        case .transcriber(let module): return module
        case .dictation(let module): return module
        }
    }

    /// `nil` when the phone does not know the language at all.
    static func make(locales: [String]) async -> SpeechEngine? {
        if SpeechTranscriber.isAvailable {
            for identifier in locales {
                guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)) else { continue }
                // `.fastResults` shows the first words almost a second earlier and changed no more sentences in a test with 20.
                return .transcriber(SpeechTranscriber(
                    locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                    attributeOptions: [.transcriptionConfidence]
                ))
            }
        }
        for identifier in locales {
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)) else { continue }
            return .dictation(DictationTranscriber(
                locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [.volatileResults],
                attributeOptions: [.transcriptionConfidence]
            ))
        }
        return nil
    }
}

/// One answer: sound in, text out. A new one is needed for every answer, and it can be prepared before the person speaks.
///
/// The recogniser gets no hints about the expected sentence. Otherwise "listen and repeat" would praise what nobody said.
@MainActor
final class SpeechSession {
    /// Below this the phone was guessing.
    static let certain = 0.6

    let format: AVAudioFormat
    var onText: ((_ settled: String, _ open: String) -> Void)?
    private(set) var settled = "" { didSet { onText?(settled, open) } }
    private(set) var open = "" { didSet { onText?(settled, open) } }
    private(set) var uncertain: [String] = []

    private let analyzer: SpeechAnalyzer
    private let engine: SpeechEngine
    private var reading: Task<Void, Never>?
    private let input: AsyncStream<AnalyzerInput>
    private nonisolated let inputEnd: AsyncStream<AnalyzerInput>.Continuation

    init?(engine: SpeechEngine) async {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine.module]) else { return nil }
        self.format = format
        self.engine = engine
        analyzer = SpeechAnalyzer(modules: [engine.module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        (input, inputEnd) = AsyncStream.makeStream()
        try? await analyzer.prepareToAnalyze(in: format)
    }

    func start() async throws {
        switch engine {
        case .transcriber(let module):
            reading = Task { [weak self] in
                do { for try await result in module.results { self?.take(result.text, isFinal: result.isFinal) } } catch {}
            }
        case .dictation(let module):
            reading = Task { [weak self] in
                do { for try await result in module.results { self?.take(result.text, isFinal: result.isFinal) } } catch {}
            }
        }
        try await analyzer.start(inputSequence: input)
    }

    /// Sound in the wanted format, from any thread.
    nonisolated func add(_ buffer: AVAudioPCMBuffer) { inputEnd.yield(AnalyzerInput(buffer: buffer)) }

    /// Waits for the last words, but not longer than `limit` seconds: then what is there has to do.
    func finish(within limit: TimeInterval) async -> HeardAnswer {
        inputEnd.finish()
        let ending = Task { [analyzer, reading] in
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            await reading?.value
        }
        if await !ending.isDone(within: limit) { Task { [analyzer] in await analyzer.cancelAndFinishNow() } }
        let text = (settled + open).trimmed
        return HeardAnswer(text: text, uncertain: text.isEmpty ? [] : uncertain)
    }

    func cancel() {
        inputEnd.finish()
        reading?.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }

    private func take(_ text: AttributedString, isFinal: Bool) {
        let words = String(text.characters)
        guard isFinal else { return open = words }
        for run in text.runs {
            guard let confidence = run[AttributeScopes.SpeechAttributes.ConfidenceAttribute.self], confidence < Self.certain else { continue }
            uncertain += String(text[run.range].characters).split(whereSeparator: \.isWhitespace)
                .map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        }
        settled += words
        open = ""
    }
}

extension Task where Success == Void, Failure == Never {
    /// True when the task ended in time. It is not cancelled when it did not.
    @MainActor
    func isDone(within seconds: TimeInterval) async -> Bool {
        await withCheckedContinuation { continuation in
            var isAnswered = false
            func answer(_ result: Bool) {
                guard !isAnswered else { return }
                isAnswered = true
                continuation.resume(returning: result)
            }
            Task<Void, Never> { @MainActor in await value; answer(true) }
            Task<Void, Never> { @MainActor in
                try? await Task<Never, Never>.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                answer(false)
            }
        }
    }
}

/// Changes the sound of the microphone into the format of the recogniser. Without this there is no text and no error.
/// Used by one audio thread only.
final class AudioFeed: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let output: AVAudioFormat
    private let send: (AVAudioPCMBuffer) -> Void
    private let level: (Float) -> Void

    init?(from source: AVAudioFormat, to output: AVAudioFormat, send: @escaping (AVAudioPCMBuffer) -> Void, level: @escaping (Float) -> Void) {
        guard source.sampleRate > 0, source.channelCount > 0, let converter = AVAudioConverter(from: source, to: output) else { return nil }
        // Otherwise the first milliseconds of every buffer are lost.
        converter.primeMethod = .none
        self.converter = converter
        self.output = output
        self.send = send
        self.level = level
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        level(Self.loudness(of: buffer))
        let room = AVAudioFrameCount((Double(buffer.frameLength) * output.sampleRate / buffer.format.sampleRate).rounded(.up)) + 32
        guard let converted = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: room) else { return }
        var isGiven = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            guard !isGiven else { status.pointee = .noDataNow; return nil }
            isGiven = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, converted.frameLength > 0 { send(converted) }
    }

    /// 0 for silence, 1 for a loud voice close to the phone.
    static func loudness(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in stride(from: 0, to: Int(buffer.frameLength), by: 4) { sum += samples[index] * samples[index] }
        let decibels = 10 * log10(max(sum / (Float(buffer.frameLength) / 4), 1e-9))
        return min(max((decibels + 52) / 42, 0), 1)
    }
}
