import AVFoundation
import Speech

/// Listens with the recogniser of the phone. The sound goes from the microphone straight into it and is dropped.
@MainActor
final class SpeechAnalyzerListener: TrainerListening {
    enum Failure: Error { case microphone, notReady }

    private(set) var state = ListenerState.unknown { didSet { if state != oldValue { onState?(state) } } }
    var onState: ((ListenerState) -> Void)?
    var onText: ((String, String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onInterruption: (() -> Void)?

    private var locales: [String] = []
    /// Prepared while the partner speaks, so that listening starts at once.
    private var next: Task<SpeechSession?, Never>?
    private var session: SpeechSession?
    private var audio: AVAudioEngine?
    private var soundUse: Int?
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
                if began { MainActor.assumeIsolated { self?.interrupt() } }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
                guard reason == .oldDeviceUnavailable || reason == .newDeviceAvailable else { return }
                MainActor.assumeIsolated { self?.interrupt() }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.interrupt() }
            }
        ]
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func prepare(language: String, country: ResidenceCountry) async {
        let wanted = SpeechLocale.identifiers(language: language, country: country)
        if case .downloading = state, wanted == locales { return }
        if state == .ready, wanted == locales { return warmUp() }
        locales = wanted
        next = nil
        guard let engine = await SpeechEngine.make(locales: wanted) else { return state = .unsupported }
        do {
            try await download(engine)
        } catch {
            guard wanted == locales else { return }
            return state = .needsNetwork
        }
        guard wanted == locales else { return }
        state = AVAudioApplication.shared.recordPermission == .denied ? .microphoneDenied : .ready
        warmUp()
    }

    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            state = .microphoneDenied
            throw Failure.microphone
        }
        if state == .microphoneDenied { state = .ready }
        warmUp()
        guard state == .ready, let session = await next?.value else { throw Failure.notReady }
        next = nil
        self.session = session
        session.onText = { [weak self] settled, open in self?.onText?(settled, open) }
        try await session.start()
        // Somebody may have closed the page while the phone was asking for the microphone.
        guard self.session === session else { throw CancellationError() }
        // Before the microphone is asked for its format: without this session it has none.
        let use = await TrainerAudioSession.begin { [weak self] in
            if self?.audio != nil { self?.interrupt() }
        }
        guard self.session === session else {
            TrainerAudioSession.end(use)
            throw CancellationError()
        }
        soundUse = use

        let audio = AVAudioEngine()
        let format = audio.inputNode.outputFormat(forBus: 0)
        let level: @Sendable (Float) -> Void = { [weak self] value in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.onLevel?(value) } }
        }
        guard let feed = AudioFeed(from: format, to: session.format, send: session.add, level: level) else {
            stopAudio()
            throw Failure.microphone
        }
        Self.connect(audio.inputNode, format: format, to: feed)
        audio.prepare()
        do {
            try audio.start()
        } catch {
            audio.inputNode.removeTap(onBus: 0)
            cancel()
            throw error
        }
        self.audio = audio
    }

    func finish() async -> HeardAnswer {
        stopAudio()
        guard let session else { return HeardAnswer() }
        self.session = nil
        let answer = await session.finish(within: 1.5)
        warmUp()
        return answer
    }

    func cancel() {
        stopAudio()
        session?.cancel()
        session = nil
    }

    // MARK: Parts

    /// The closure runs on an audio thread, so it must not belong to the main actor.
    private nonisolated static func connect(_ node: AVAudioInputNode, format: AVAudioFormat, to feed: AudioFeed) {
        // 2,400 frames are 20 pictures of the wave a second at 48 kHz.
        node.installTap(onBus: 0, bufferSize: 2400, format: format) { buffer, _ in feed.take(buffer) }
    }

    private func stopAudio() {
        audio?.inputNode.removeTap(onBus: 0)
        audio?.stop()
        audio = nil
        if let soundUse { TrainerAudioSession.end(soundUse) }
        soundUse = nil
    }

    private func interrupt() {
        stopAudio()
        onInterruption?()
    }

    private func warmUp() {
        guard next == nil, state == .ready else { return }
        next = Task { [locales] in
            guard let engine = await SpeechEngine.make(locales: locales) else { return nil }
            return await SpeechSession(engine: engine)
        }
    }

    /// Loads the language once. iOS keeps it for all apps.
    private func download(_ engine: SpeechEngine) async throws {
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [engine.module]) else { return }
        // An app may keep only a few languages. The trainer needs the one that is spoken now.
        let reserved = await AssetInventory.reservedLocales
        if reserved.count >= AssetInventory.maximumReservedLocales {
            for locale in reserved where !locales.contains(locale.identifier(.bcp47)) { await AssetInventory.release(reservedLocale: locale) }
        }
        state = .downloading(0)
        let watching = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
                if case .downloading = self?.state { self?.state = .downloading(request.progress.fractionCompleted) }
            }
        }
        defer { watching.cancel() }
        try await request.downloadAndInstall()
    }
}
