import AVFoundation
import Combine

/// Time from outside, so that tests need not wait.
struct TrainerClock {
    var now: () -> Date = Date.init
    var sleep: (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64(max($0, 0) * 1_000_000_000)) }
}

/// The last loudness values for the wave. An object of its own, because it changes 20 times a second and the page does not.
@MainActor
final class VoiceMeter: ObservableObject {
    static let bars = 32
    @Published private(set) var levels = [Float](repeating: 0, count: bars)

    func add(_ level: Float) { levels = levels.dropFirst() + [level] }
    func reset() { levels = [Float](repeating: 0, count: Self.bars) }
}

/// The word the partner is saying. An object of its own for the same reason: only a moving mouth has to follow it.
@MainActor
final class TrainerVoice: ObservableObject {
    @Published private(set) var word: SpokenWord?
    /// Bluetooth headphones play the sound later than the phone sends it. Lips and marked word wait for it together.
    private let latency: () -> TimeInterval
    private var delay: TimeInterval = 0
    private var isInSentence = false
    private var hasHeardWord = false
    private var waiting: [Task<Void, Never>] = []
    /// This voice has read a whole sentence without telling a single word.
    @Published private(set) var isDeaf = false

    init(latency: @escaping () -> TimeInterval = { AVAudioSession.sharedInstance().outputLatency }) { self.latency = latency }

    func hear(_ word: SpokenWord?) {
        guard let word else {
            waiting.forEach { $0.cancel() }
            waiting = []
            isInSentence = false
            self.word = nil
            return
        }
        if !isInSentence {
            isInSentence = true
            delay = latency()
        }
        hasHeardWord = true
        guard delay > 0.05 else { return self.word = word }
        waiting.append(Task { [weak self, delay] in
            guard (try? await Task.sleep(nanoseconds: UInt64(min(delay, 1) * 1_000_000_000))) != nil, !Task.isCancelled else { return }
            self?.word = word
        })
    }

    fileprivate func begins() { hasHeardWord = false }

    /// Only for a sentence that nobody stopped.
    fileprivate func ends(_ text: String) {
        if hasHeardWord { isDeaf = false } else if text.split(whereSeparator: \.isWhitespace).count > 2 { isDeaf = true }
    }
}

/// Short waits before the partner speaks. All 0 by default.
struct TrainerBeats {
    var opening: TimeInterval = 0
    var answer: (TrainerTurn) -> TimeInterval = { _ in 0 }
    /// Between a question that was held back and its voice.
    var afterHold: TimeInterval = 0

    static func standard(isFirstInScene: Bool) -> TrainerBeats {
        TrainerBeats(opening: isFirstInScene ? 0.6 : 0.25, answer: { $0.correction.map { readingTime(for: $0.better) } ?? 0.55 }, afterHold: 0.25)
    }

    /// Enough to see what was better.
    static func readingTime(for better: String) -> TimeInterval { min(3, 1.2 + 0.15 * Double(better.split(whereSeparator: \.isWhitespace).count)) }
}

/// One conversation from the first line to the summary. The screens only draw it.
@MainActor
final class TrainerConversation: ObservableObject {
    enum Phase: Equatable {
        case partnerSpeaking, ready, listening, reviewing, sending, typing, failed(TrainerError), finished
    }
    /// One line that explains why nothing came of the last try.
    enum Note: Equatable { case nothingHeard, noisy, paused }
    enum SummaryState: Equatable { case none, loading, ready, failed }

    static let longestListening = 60
    static let turnLimit: TimeInterval = 26
    /// The first answer may have to wake a sleeping server.
    static let wakingLimit: TimeInterval = 70
    static let summaryLimit: TimeInterval = 45
    static let slowAfter: TimeInterval = 6

    @Published private(set) var saved: SavedConversation
    @Published private(set) var phase = Phase.ready
    /// What the phone hears right now. The person sees the open part in grey.
    @Published private(set) var live = (settled: "", open: "")
    /// The answer to look through, or the text in the field.
    @Published var draft = "" {
        didSet { if draft.unicodeScalars.count > TrainerAPI.longestAnswer { draft = draft.cutAtWord(TrainerAPI.longestAnswer) } }
    }
    @Published private(set) var note: Note?
    @Published private(set) var isSlow = false
    /// Only for the last ten seconds.
    @Published private(set) var secondsLeft: Int?
    /// How long the ring runs before the answer is sent by itself. `nil`: only a tap sends it.
    @Published private(set) var reviewTime: TimeInterval?
    @Published private(set) var hints: [String]
    @Published private(set) var notice = TrainerNotice.none
    @Published private(set) var listenerState: ListenerState
    @Published private(set) var isVoiceOn: Bool
    /// The message that is being read out.
    @Published private(set) var speakingID: UUID?
    /// The voice is about to begin.
    @Published private(set) var isInBeat = false
    /// The next sentence, not shown yet, so that the correction can be read first.
    @Published private(set) var heldID: UUID?
    /// The person types the answers by choice. Field and keyboard stay between two answers.
    @Published private(set) var answersByKeyboard = false
    @Published private(set) var summaryState = SummaryState.none
    let meter = VoiceMeter()
    let voice = TrainerVoice()

    let listener: TrainerListening
    let speaker: TrainerSpeaking
    let country: ResidenceCountry
    private let server: TrainerServing
    private let store: TrainerStore
    private let quotaStore: TrainerQuotaStore
    private let clock: TrainerClock
    /// VoiceOver, Switch Control and Reduce Motion: nothing is sent by a timer.
    private let sendsOnlyOnTap: () -> Bool
    /// Two voices must not talk over each other.
    private let isVoiceOverOn: () -> Bool
    private let track: (String, [String: String]) -> Void
    private let beats: TrainerBeats

    private let owner: String
    /// The partner takes a little more time to look up.
    let isFirstInScene: Bool
    /// Goes up with every step, so that a late answer of an earlier one changes nothing.
    private var step = 0
    private var timers: [Task<Void, Never>] = []
    private var work: Task<Void, Never>?
    private var asking: Task<Void, Never>?
    /// Goes up with every sentence and every stop, so that an old sentence ends nothing. Two readings can be of the same message.
    private var reading = 0
    private var beat: Task<Void, Never>?
    private var isEndingAnswer = false
    /// Text from before a phone call. The next words are added to it.
    private var kept = HeardAnswer()
    private var uncertain: [String] = []
    private var loudSince: Date?
    private var isOpen = false

    init(_ saved: SavedConversation, content: TrainerContent = .shared, listener: TrainerListening, speaker: TrainerSpeaking, server: TrainerServing,
         store: TrainerStore, quotaStore: TrainerQuotaStore, country: ResidenceCountry, clock: TrainerClock = TrainerClock(),
         beats: TrainerBeats? = nil,
         sendsOnlyOnTap: @escaping () -> Bool = { false }, isVoiceOverOn: @escaping () -> Bool = { false },
         track: @escaping (String, [String: String]) -> Void = { _, _ in }) {
        var saved = saved
        if saved.messages.isEmpty { saved.messages = [content.opening(saved.topic)] }
        self.saved = saved
        self.listener = listener
        self.speaker = speaker
        self.server = server
        self.store = store
        self.quotaStore = quotaStore
        self.country = country
        self.clock = clock
        self.beats = beats ?? TrainerBeats()
        self.sendsOnlyOnTap = sendsOnlyOnTap
        self.isVoiceOverOn = isVoiceOverOn
        self.track = track
        owner = store.owner
        isFirstInScene = !store.progress.finished.keys.contains { $0.hasPrefix(saved.topic.scene.rawValue + ".") }
        listenerState = listener.state
        isVoiceOn = !store.progress.isVoiceOff
        // Until the server has answered, two phrases of the scene help. They are German.
        hints = saved.topic.language == "de" && !saved.isDone ? content.phrases(saved.topic.scene, saved.topic.level).prefix(2).map(\.de) : []
    }

    var topic: TrainerTopic { saved.topic }
    var messages: [TrainerMessage] { saved.messages }
    var answersDone: Int { saved.answers.count }
    var hasVoice: Bool { speaker.hasVoice(language: topic.language) }
    /// The object from the partner's desk goes home with everybody who has said something five times.
    var earnsGift: Bool { answersDone >= 5 }
    /// Text from before the interruption, while the conversation is paused.
    var keptText: String { kept.text }

    /// What the partner is saying now.
    var spokenText: String? { speakingID.flatMap { id in messages.first { $0.id == id }?.text } }

    // MARK: Opening and closing

    func open() {
        guard !isOpen else { return }
        isOpen = true
        connect()
        track("trainer_started", ["scene": topic.scene.rawValue, "level": topic.level.rawValue])
        run { [self] in await listener.prepare(language: topic.language, country: country) }
        if saved.isDone {
            phase = .finished
        } else if messages.last?.role == .learner {
            phase = .failed(.failed)
        } else if answersDone == 0, let opening = messages.first {
            read(opening, after: beats.opening)
        } else {
            rest()
        }
        askWhetherAnybodyIsThere()
    }

    /// A sleeping server had not answered yet when the page opened. If the trainer turns out to be closed, say so
    /// before anybody has spoken an answer for nothing.
    private func askWhetherAnybodyIsThere() {
        guard !saved.isDone, quotaStore.availability == .unknown else { return }
        asking = Task { [self] in
            await quotaStore.refresh()
            guard !Task.isCancelled, quotaStore.availability == .closed, [.partnerSpeaking, .ready, .listening, .reviewing, .typing].contains(phase) else { return }
            nextStep()
            stopReading()
            listener.cancel()
            phase = .failed(.unavailable)
        }
    }

    /// Takes the listener back, for example after "listen and repeat" used it.
    func connect() {
        listener.onState = { [weak self] in self?.take(state: $0) }
        listener.onText = { [weak self] settled, open in self?.take(settled: settled, open: open) }
        listener.onLevel = { [weak self] in self?.take(level: $0) }
        listener.onInterruption = { [weak self] in self?.pause() }
        speaker.onWord = { [voice] in voice.hear($0) }
        take(state: listener.state)
    }

    func close() {
        nextStep()
        work?.cancel()
        asking?.cancel()
        stopReading()
        listener.cancel()
    }

    // MARK: Buttons

    /// The big button. What it does depends on where the conversation is.
    func mainButton() {
        // Nobody should answer a question that is not there yet.
        guard heldID == nil else { return skipBeat() }
        switch phase {
        case .partnerSpeaking where answersByKeyboard: send()
        case .partnerSpeaking, .ready: listen()
        case .listening: endAnswer()
        case .reviewing, .typing: send()
        case .failed: retry()
        case .sending, .finished: break
        }
    }

    /// The next sentence comes now. Its reading goes on.
    func skipBeat() { beat?.cancel() }

    func listen() {
        guard [.partnerSpeaking, .ready, .reviewing, .typing].contains(phase) else { return }
        guard !listenerState.needsTyping else { return type() }
        // What was typed stays, the spoken words are added to it.
        if phase == .typing, !draft.trimmed.isEmpty { kept = HeardAnswer(text: draft.trimmed) }
        let current = nextStep()
        stopReading()
        answersByKeyboard = false
        draft = ""
        note = nil
        live = (kept.text, "")
        loudSince = nil
        meter.reset()
        phase = .listening
        run { [self] in
            do {
                try await listener.start()
            } catch {
                guard current == step else { return }
                live = ("", "")
                return rest()
            }
            // Closed or changed to typing while the phone was asking for the microphone.
            guard current == step else { return listener.cancel() }
            countSeconds()
        }
    }

    /// Ends listening and shows what was heard.
    func endAnswer() {
        guard phase == .listening, !isEndingAnswer else { return }
        finishListening { [self] heard in
            guard !heard.text.isEmpty else {
                note = .nothingHeard
                return rest()
            }
            draft = heard.text
            uncertain = heard.uncertain
            review()
        }
    }

    /// Phone call, headphones out or the app in the background: nothing starts again by itself, and no word is lost.
    func pause() {
        // Also the goodbye, which is read when the conversation is already over.
        stopReading()
        switch phase {
        case .partnerSpeaking:
            rest()
        case .listening where !isEndingAnswer:
            finishListening { [self] heard in
                kept = heard
                note = .paused
                rest()
            }
        case .reviewing:
            stopTimers()
            reviewTime = nil
        default:
            break
        }
    }

    func sayAgain() {
        kept = HeardAnswer()
        listen()
    }

    /// Changes to the keyboard. What was said so far stands in the field.
    func type() {
        guard phase != .sending, phase != .finished else { return }
        guard phase != .listening else {
            guard !isEndingAnswer else { return }
            return finishListening { [self] heard in
                draft = heard.text
                showField()
            }
        }
        if phase == .ready || phase == .partnerSpeaking { answersByKeyboard = true }
        if case .failed = phase { takeBack() }
        if draft.isEmpty { draft = kept.text }
        showField()
    }

    func use(hint: String) {
        guard phase != .sending, phase != .finished else { return }
        if phase == .listening { listener.cancel() }
        if case .failed = phase { takeBack() }
        draft = hint
        showField()
    }

    func send() {
        let text = draft.trimmed.cutAtWord(TrainerAPI.longestAnswer)
        guard !text.isEmpty, phase == .reviewing || phase == .typing || (phase == .partnerSpeaking && answersByKeyboard) else { return }
        // A person who typed or read the text knows what it says. Only what went through unseen can be misheard.
        let doubts = phase == .reviewing ? uncertain : []
        saved.messages.append(TrainerMessage(role: .learner, text: text, uncertain: doubts))
        draft = ""
        kept = HeardAnswer()
        uncertain = []
        note = nil
        ask()
    }

    func retry() {
        guard case .failed = phase, messages.last?.role == .learner else { return }
        ask()
    }

    /// Reads a message after `delay` seconds. With `holds` it is not shown before.
    func read(_ message: TrainerMessage, slowly: Bool = false, onRequest: Bool = false, after delay: TimeInterval = 0, holds: Bool = false) {
        guard onRequest || (isVoiceOn && !isVoiceOverOn()), hasVoice else { return rest(unless: onRequest) }
        // Reading again must not throw away what is in the field.
        let changesPhase = !saved.isDone && (!onRequest || phase == .ready || phase == .partnerSpeaking)
        guard changesPhase || phase == .typing || phase == .finished || phase == .reviewing else { return }
        if phase == .reviewing {
            stopTimers()
            reviewTime = nil
        }
        stopReading()
        let current = changesPhase ? nextStep() : step
        let token = reading
        if changesPhase { phase = .partnerSpeaking }
        if delay > 0 {
            isInBeat = true
            if holds { heldID = message.id }
            beat = Task { [clock] in try? await clock.sleep(delay) }
        } else {
            speakingID = message.id
        }
        let wait = beat
        run { [self] in
            await wait?.value
            // Stopped before the voice began.
            guard token == reading else { return }
            if heldID != nil {
                heldID = nil
                if beats.afterHold > 0 { try? await clock.sleep(beats.afterHold) }
                guard token == reading else { return }
            }
            isInBeat = false
            speakingID = message.id
            voice.begins()
            await speaker.speak(message.text, language: topic.language, country: country, pace: slowly ? .slow : .level(topic.level))
            guard token == reading else { return }
            voice.ends(message.text)
            speakingID = nil
            if current == step, phase == .partnerSpeaking { rest() }
        }
    }

    /// Reads a corrected sentence or a hint.
    func read(_ text: String) {
        stopReading()
        if phase == .partnerSpeaking { rest() }
        let token = reading
        run { [self] in
            guard token == reading else { return }
            await speaker.speak(text, language: topic.language, country: country, pace: .level(topic.level))
        }
    }

    /// Ends every sentence, also one that has not begun, and shows a question that was held back.
    private func stopReading() {
        reading += 1
        beat?.cancel()
        beat = nil
        isInBeat = false
        heldID = nil
        speakingID = nil
        speaker.stop()
    }

    func toggleVoice() {
        isVoiceOn.toggle()
        store.set(isVoiceOff: !isVoiceOn)
        guard !isVoiceOn else { return }
        stopReading()
        if phase == .partnerSpeaking { rest() }
    }

    /// The person says that the correction is wrong. Only a counter leaves the phone, no text.
    func flag(_ message: TrainerMessage) {
        guard let index = messages.firstIndex(where: { $0.id == message.id }) else { return }
        saved.messages[index].isFlagged = true
        keep()
        track("trainer_correction_flagged", ["scene": topic.scene.rawValue, "level": topic.level.rawValue, "kind": message.correction?.kind ?? ""])
    }

    func hideNotice() { notice = .none }

    /// A word that the person does not want to learn.
    func remove(_ word: TrainerWord) {
        saved.summary?.words.removeAll { $0.isSame(as: word) }
        guard store.owner == owner else { return }
        store.remove(word)
        store.save(saved)
    }

    // MARK: Summary

    func finish() {
        guard summaryState == .none || summaryState == .failed else { return }
        close()
        if messages.last?.role == .learner, messages.last?.isAnswered == false { saved.messages.removeLast() }
        phase = .finished
        guard answersDone > 0 else { return }
        if saved.finishedAt == nil { saved.finishedAt = clock.now() }
        if store.owner == owner { store.finish(saved) }
        track("trainer_finished", ["scene": topic.scene.rawValue, "level": topic.level.rawValue, "answers": "\(answersDone)"])
        loadSummary()
    }

    func loadSummary() {
        summaryState = .loading
        let request = saved
        run { [self] in
            guard var summary = try? await limited(Self.summaryLimit, { [server] in try await server.summary(request) }) else {
                return summaryState = .failed
            }
            // A sentence whose correction was marked as wrong must not come back as a task.
            let flagged = Set(messages.filter(\.isFlagged).compactMap { $0.correction?.better.spokenWords })
            summary.tasks.removeAll { flagged.contains($0.german.spokenWords) }
            summary.practise.removeAll { flagged.contains($0.example.spokenWords) }
            // An interview in the language of the app has no words to learn.
            if topic.scene == .interview, topic.isInAppLanguage() { summary.words = [] }
            saved.summary = summary
            summaryState = .ready
            guard store.owner == owner else { return }
            store.add(summary.words)
            store.setPending(summary.tasks)
            // The words have got their day in the store.
            store.save(saved)
        }
    }

    // MARK: Parts

    private func take(state: ListenerState) {
        let wasReady = !listenerState.needsTyping
        listenerState = state
        // The keyboard was no choice, so the microphone comes back with the permission.
        if !state.needsTyping, !wasReady { answersByKeyboard = false }
        if state.needsTyping, wasReady { track("trainer_typing_only", ["reason": state.reason]) }
        if state.needsTyping, phase == .ready {
            showField()
        } else if !state.needsTyping, phase == .typing, draft.isEmpty {
            // The language has been loaded, or the microphone was allowed in Settings.
            rest()
        }
    }

    private func take(settled: String, open: String) {
        guard phase == .listening else { return }
        let before = kept.text.isEmpty ? "" : kept.text + " "
        live = (before + settled, open)
        if !(settled + open).isEmpty {
            loudSince = nil
            if note == .noisy { note = nil }
        }
    }

    private func take(level: Float) {
        guard phase == .listening else { return }
        meter.add(level)
        guard level > 0.45, live.settled == kept.text || live.settled.isEmpty, live.open.isEmpty else { return loudSince = nil }
        let since = loudSince ?? clock.now()
        loudSince = since
        if clock.now().timeIntervalSince(since) >= 3 { note = .noisy }
    }

    private func finishListening(then: @escaping (HeardAnswer) -> Void) {
        let current = nextStep()
        isEndingAnswer = true
        run { [self] in
            let heard = await listener.finish()
            isEndingAnswer = false
            guard current == step else { return }
            live = ("", "")
            let all = HeardAnswer(text: [kept.text, heard.text].filter { !$0.isEmpty }.joined(separator: " ").cutAtWord(TrainerAPI.longestAnswer),
                                  uncertain: kept.uncertain + heard.uncertain)
            kept = HeardAnswer()
            then(all)
        }
    }

    private func countSeconds() {
        let current = step
        timers.append(Task { [self] in
            for second in 1...Self.longestListening {
                guard (try? await clock.sleep(1)) != nil, current == step else { return }
                let left = Self.longestListening - second
                secondsLeft = left <= 10 ? left : nil
            }
            endAnswer()
        })
    }

    private func review() {
        let current = nextStep()
        phase = .reviewing
        guard !topic.level.sendsOnlyOnTap, !sendsOnlyOnTap() else { return reviewTime = nil }
        let time = Self.reviewTime(for: draft)
        reviewTime = time
        timers.append(Task { [self] in
            guard (try? await clock.sleep(time)) != nil, current == step, phase == .reviewing else { return }
            send()
        })
    }

    /// Enough to read the sentence, also in a new language.
    static func reviewTime(for text: String) -> TimeInterval { max(3, 0.4 * Double(text.split(separator: " ").count)) }

    private func showField() {
        nextStep()
        stopReading()
        phase = .typing
    }

    /// Waits for the person: with the microphone, or with the keyboard if the phone cannot listen.
    private func rest(unless isUnchanged: Bool = false) {
        guard !isUnchanged else { return }
        nextStep()
        phase = saved.isDone ? .finished : (listenerState.needsTyping || answersByKeyboard ? .typing : .ready)
    }

    /// Puts an answer that did not get through back into the field.
    private func takeBack() {
        guard let last = messages.last, last.role == .learner, !last.isAnswered else { return }
        saved.messages.removeLast()
        // With the keyboard the next answer may have been begun already.
        draft = [last.text, draft.trimmed].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func ask() {
        let current = nextStep()
        stopReading()
        phase = .sending
        isSlow = false
        hints = []
        timers.append(Task { [self] in
            guard (try? await clock.sleep(Self.slowAfter)) != nil, current == step else { return }
            isSlow = true
        })
        let request = saved
        run { [self] in
            do {
                let turn = try await limited(quotaStore.availability == .open ? Self.turnLimit : Self.wakingLimit) { [server] in try await server.turn(request) }
                guard current == step else { return }
                take(turn)
            } catch {
                guard current == step else { return }
                nextStep()
                let reason = TrainerAPI.error(error)
                if reason == .unavailable { quotaStore.close() }
                phase = .failed(reason)
            }
        }
    }

    private func take(_ turn: TrainerTurn) {
        guard let index = messages.indices.last, messages[index].role == .learner else { return }
        saved.messages[index].isAnswered = true
        saved.messages[index].correction = turn.correction
        saved.messages[index].tip = turn.tip
        let reply = TrainerMessage(role: .partner, text: turn.reply, translation: turn.translation)
        saved.messages.append(reply)
        saved.isDone = turn.isDone || answersDone >= SavedConversation.answersTotal
        hints = saved.isDone ? [] : turn.hints
        if turn.notice != .none { notice = turn.notice }
        if let quota = turn.quota { quotaStore.update(quota) }
        keep()
        if listenerState.needsTyping { answersByKeyboard = true }
        nextStep()
        rest()
        read(reply, after: beats.answer(turn), holds: turn.correction != nil)
    }

    /// After every answer, so that nothing is lost when iOS closes the app.
    private func keep() { if store.owner == owner { store.save(saved) } }

    /// Runs a request with an own time limit and cancels it afterwards. A cancelled request is not sent again.
    private func limited<Value>(_ seconds: TimeInterval, _ body: @escaping () async throws -> Value) async throws -> Value {
        let request = Task { try await body() }
        let limit = Task { [clock] in
            guard (try? await clock.sleep(seconds)) != nil else { return }
            request.cancel()
        }
        defer { limit.cancel() }
        return try await withTaskCancellationHandler { try await request.value } onCancel: { request.cancel() }
    }

    @discardableResult
    private func nextStep() -> Int {
        stopTimers()
        step += 1
        secondsLeft = nil
        reviewTime = nil
        isSlow = false
        return step
    }

    private func stopTimers() {
        timers.forEach { $0.cancel() }
        timers = []
    }

    private func run(_ body: @escaping () async -> Void) { work = Task { await body() } }
}

private extension ListenerState {
    /// For our statistics. No text and no language.
    var reason: String {
        switch self {
        case .unknown, .ready: return "none"
        case .downloading: return "downloading"
        case .needsNetwork: return "network"
        case .unsupported: return "unsupported"
        case .microphoneDenied: return "microphone"
        }
    }
}
