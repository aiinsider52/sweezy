import AVFoundation
import UIKit

/// A finished recording that was not sent yet.
struct VoiceTake: Identifiable, Equatable {
    let id: String
    let file: URL
    let durationMS: Int
    let waveform: String

    var seconds: Double { Double(durationMS) / 1000 }
}

/// The microphone. A protocol, because neither the simulator nor a test has one.
@MainActor
protocol VoiceMicrophone: AnyObject {
    /// `nil`: iOS has not asked yet.
    var isAllowed: Bool? { get }
    func askForAccess() async -> Bool
    func start(writingTo file: URL) throws
    /// Seconds recorded so far.
    var seconds: Double { get }
    /// How loud it is right now.
    var decibels: Float { get }
    /// Closes the file.
    func stop()
    /// A call, Siri, or the microphone was unplugged.
    var onInterruption: (() -> Void)? { get set }
}

/// Records voice messages. There is one microphone, so there is one recorder; a take that was not sent waits in the
/// conversation it was made for until the app ends.
@MainActor
final class VoiceRecorder: ObservableObject {
    static let shared: VoiceRecorder = {
        #if DEBUG
        if ChatUITestHost.requested != nil { return VoiceRecorder(microphone: ChatSamples.Microphone()) }
        #endif
        return VoiceRecorder()
    }()

    enum Phase: Equatable {
        case idle
        case recording(locked: Bool)
        case preview(VoiceTake)
    }

    enum Start: Equatable { case started, denied, failed }

    static let longest: Double = 300
    static let shortest: Double = 1
    static let tick: Duration = .milliseconds(50)

    @Published private(set) var recording: (conversationID: String, locked: Bool)?
    @Published private(set) var takes: [String: VoiceTake] = [:]
    @Published private(set) var seconds: Double = 0
    /// 0 to 15, newest last.
    @Published private(set) var levels: [Int] = []
    /// A sentence for the line above the composer, by conversation.
    @Published var notes: [String: String] = [:]

    private let microphone: VoiceMicrophone
    private let folder: URL
    private let ticksItself: Bool
    private var allLevels: [Int] = []
    private var file: URL?
    private var clock: Task<Void, Never>?
    private var background: NSObjectProtocol?

    init(microphone: VoiceMicrophone? = nil, folder: URL = FileManager.default.temporaryDirectory, ticksItself: Bool = true) {
        self.microphone = microphone ?? PhoneMicrophone()
        self.folder = folder
        self.ticksItself = ticksItself
        self.microphone.onInterruption = { [weak self] in self?.interrupt() }
        // The microphone never runs in the background.
        background = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.interrupt() }
        }
    }

    deinit { background.map(NotificationCenter.default.removeObserver) }

    func phase(in conversationID: String) -> Phase {
        if let recording, recording.conversationID == conversationID { return .recording(locked: recording.locked) }
        return takes[conversationID].map(Phase.preview) ?? .idle
    }

    /// `nil`: iOS has not asked yet, so the first try starts with its question.
    var isAllowed: Bool? { microphone.isAllowed }

    func begin(in conversationID: String, locked: Bool) async -> Start {
        guard recording == nil, takes[conversationID] == nil else { return .failed }
        var locked = locked
        switch microphone.isAllowed {
        case false?: return .denied
        case nil:
            guard await microphone.askForAccess() else { return .denied }
            // The finger is up again after the question, so nobody is holding the button.
            locked = true
            guard recording == nil else { return .failed }
        case true?: break
        }
        // Playing, or a text read aloud, stops first.
        AudioFocus.take(self) { [weak self] in self?.interrupt() }
        let file = folder.appendingPathComponent("voice-\(UUID().uuidString).aac")
        do {
            try microphone.start(writingTo: file)
        } catch {
            AudioFocus.release(self)
            try? FileManager.default.removeItem(at: file)
            notes[conversationID] = "chat.voice.failed"
            return .failed
        }
        self.file = file
        notes[conversationID] = nil
        seconds = 0
        levels = []
        allLevels = []
        recording = (conversationID, locked)
        UIApplication.shared.isIdleTimerDisabled = true
        if ticksItself {
            clock = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.tick)
                    guard !Task.isCancelled else { return }
                    self?.measure()
                }
            }
        }
        return .started
    }

    /// Every 50 milliseconds.
    func measure() {
        guard let recording else { return }
        seconds = microphone.seconds
        let level = VoiceFile.level(decibels: microphone.decibels)
        allLevels.append(level)
        levels = allLevels.suffix(60)
        if seconds >= Self.longest {
            stop()
            if takes[recording.conversationID] != nil { notes[recording.conversationID] = "chat.voice.max" }
        }
    }

    func lock() {
        guard let recording else { return }
        self.recording = (recording.conversationID, true)
    }

    /// Goes to "listen before sending". False if it was too short and is gone.
    @discardableResult
    func stop() -> Bool {
        guard let recording else { return false }
        guard let take = close() else { return false }
        takes[recording.conversationID] = take
        return true
    }

    /// Let go of the button: the recording is sent without a preview. `nil` if it was too short.
    func finish() -> VoiceTake? { recording == nil ? nil : close() }

    /// Away with it, whether it still runs or waits.
    func discard(in conversationID: String) {
        notes[conversationID] = nil
        if recording?.conversationID == conversationID {
            microphone.stop()
            clean()
        } else if let take = takes.removeValue(forKey: conversationID) {
            try? FileManager.default.removeItem(at: take.file)
        }
    }

    /// The waiting take, for sending. The file now belongs to whoever took it.
    func take(in conversationID: String) -> VoiceTake? { takes.removeValue(forKey: conversationID) }

    /// The chat was closed: what is long enough waits in the composer.
    func leave(_ conversationID: String) {
        if recording?.conversationID == conversationID { stop() }
        // What was wrong is over. What a waiting take has to say stays with it.
        if takes[conversationID] == nil { notes[conversationID] = nil }
    }

    /// Signed out.
    func forgetEverything() {
        if let recording { discard(in: recording.conversationID) }
        for conversationID in takes.keys { discard(in: conversationID) }
        notes = [:]
    }

    private func interrupt() {
        guard let recording else { return }
        if stop() { notes[recording.conversationID] = "chat.voice.interrupted" }
    }

    private func close() -> VoiceTake? {
        guard let conversationID = recording?.conversationID, let raw = file else { return nil }
        let length = max(microphone.seconds, seconds)
        microphone.stop()
        let levels = allLevels
        file = nil
        clean()
        defer { try? FileManager.default.removeItem(at: raw) }
        guard length >= Self.shortest else { return nil }
        let id = UUID().uuidString.lowercased()
        let target = folder.appendingPathComponent("take-\(id).aac")
        do {
            let duration = try VoiceFile.rewrite(raw, to: target)
            return VoiceTake(id: id, file: target, durationMS: duration, waveform: VoiceFile.waveform(levels))
        } catch {
            if case VoiceFile.Failure.tooShort = error { return nil }
            notes[conversationID] = "chat.voice.failed"
            return nil
        }
    }

    private func clean() {
        clock?.cancel()
        clock = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
        recording = nil
        seconds = 0
        levels = []
        allLevels = []
        UIApplication.shared.isIdleTimerDisabled = false
        AudioFocus.release(self)
    }
}

/// The real microphone.
@MainActor
final class PhoneMicrophone: VoiceMicrophone {
    var onInterruption: (() -> Void)?
    private var recorder: AVAudioRecorder?
    private var lastSeconds: Double = 0
    private var observers: [NSObjectProtocol] = []

    var isAllowed: Bool? {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: true
        case .denied: false
        default: nil
        }
    }

    func askForAccess() async -> Bool { await AVAudioApplication.requestRecordPermission() }

    func start(writingTo file: URL) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        do {
            let recorder = try Self.recorder(writingTo: file)
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw VoiceFile.Failure.unreadable }
            self.recorder = recorder
            lastSeconds = 0
            watch()
        } catch {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
    }

    /// ADTS survives the sudden end of the app. If iOS does not want to write it, an M4A does as well: `VoiceFile` reads both.
    static func recorder(writingTo file: URL) throws -> AVAudioRecorder {
        var settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: VoiceFile.rate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
            AVAudioFileTypeKey: kAudioFileAAC_ADTSType
        ]
        if let recorder = try? AVAudioRecorder(url: file, settings: settings), recorder.prepareToRecord() { return recorder }
        settings[AVAudioFileTypeKey] = kAudioFileM4AType
        let recorder = try AVAudioRecorder(url: file, settings: settings)
        guard recorder.prepareToRecord() else { throw VoiceFile.Failure.unreadable }
        return recorder
    }

    var seconds: Double {
        if let recorder, recorder.isRecording { lastSeconds = recorder.currentTime }
        return lastSeconds
    }

    var decibels: Float {
        guard let recorder else { return -160 }
        recorder.updateMeters()
        return recorder.peakPower(forChannel: 0)
    }

    func stop() {
        _ = seconds
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        recorder?.stop()
        recorder = nil
        // Music of another app goes on.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func watch() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
                MainActor.assumeIsolated { self?.onInterruption?() }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                guard note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
                MainActor.assumeIsolated { self?.onInterruption?() }
            },
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onInterruption?() }
            }
        ]
    }
}
