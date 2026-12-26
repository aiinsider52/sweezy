import AVFoundation
import MediaPlayer
import UIKit

/// One voice message, ready to be heard.
@MainActor
protocol VoiceSound: AnyObject {
    var currentTime: Double { get set }
    /// 0.5 to 2. The voice does not get higher or lower.
    var rate: Float { get set }
    func play() -> Bool
    func pause()
    func stop()
    var onEnd: (() -> Void)? { get set }
}

/// The loudspeaker, with everything that can happen to it. A protocol, so the rules can be tested without sound.
@MainActor
protocol VoiceOutput: AnyObject {
    func sound(from data: Data) throws -> VoiceSound
    func activate() throws
    /// Paused: the session stays, the ear is not watched.
    func rest()
    func deactivate(othersGoOn: Bool)
    var onEvent: ((VoiceOutputEvent) -> Void)? { get set }
}

enum VoiceOutputEvent: Equatable {
    /// A call or Siri.
    case interrupted
    case interruptionEnded(shouldResume: Bool)
    /// Headphones were pulled out or their battery is empty.
    case unplugged
    /// The phone was held to the ear: the first word is heard again.
    case heldToEar
}

/// Ten times a second. Its own object, so only the voice message that plays is drawn again.
@MainActor
final class VoiceClock: ObservableObject {
    /// Seconds of the recording, whatever the speed is.
    @Published fileprivate(set) var position: Double = 0
}

/// Plays voice messages, also while the chat is scrolled, left, or the phone is locked.
@MainActor
final class VoicePlayer: ObservableObject {
    static let shared = VoicePlayer()

    struct Track: Equatable {
        let messageID: String
        let conversationID: String
        /// Whose voice it is.
        let title: String
        let seconds: Double
        /// Listening to one's own recording before it is sent.
        var isTake = false
    }

    static let speeds: [Float] = [1, 1.5, 2, 0.5]
    private static let speedKey = "chat.voice.speed"

    @Published private(set) var track: Track?
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    /// The message that could not be played.
    @Published private(set) var failedID: String?
    @Published private(set) var speed: Float

    let clock = VoiceClock()

    /// Where the sound comes from: this phone, the server, or the queue of messages that are not sent yet.
    var source: ((ChatMessage) async throws -> Data)?
    /// The message that plays after this one, without a tap.
    var next: ((Track) -> ChatMessage?)?
    /// Called with every message that starts, so it counts as listened to.
    var onPlay: ((ChatMessage) -> Void)?

    private let output: VoiceOutput
    private let defaults: UserDefaults
    private let ticksItself: Bool
    private var sound: VoiceSound?
    private var loading: Task<Void, Never>?
    private var preloaded: (id: String, data: Data)?
    private var ticking: Task<Void, Never>?
    private var releasing: Task<Void, Never>?
    private var goesOnAfterCall = false
    /// Where the message that is still loading will start.
    private var startFraction: Double?

    init(output: VoiceOutput? = nil, defaults: UserDefaults = .standard, ticksItself: Bool = true) {
        self.output = output ?? PhoneOutput()
        self.defaults = defaults
        self.ticksItself = ticksItself
        let saved = defaults.float(forKey: Self.speedKey)
        speed = Self.speeds.contains(saved) ? saved : 1
        self.output.onEvent = { [weak self] in self?.handle($0) }
    }

    // MARK: What the screens do

    func toggle(_ message: ChatMessage, title: String) {
        if track?.messageID == message.id { return toggleCurrent() }
        start(message, title: title)
    }

    /// A finger on the bars: jumps there, and starts there if another message was playing or none.
    func play(_ message: ChatMessage, title: String, from fraction: Double) {
        if track?.messageID == message.id { return sound == nil ? (startFraction = fraction) : seek(to: fraction) }
        start(message, title: title)
        startFraction = fraction
        if sound != nil { seek(to: fraction) }
    }

    func toggle(_ take: VoiceTake, conversationID: String) {
        if track?.messageID == take.id { return toggleCurrent() }
        stop()
        track = Track(messageID: take.id, conversationID: conversationID, title: "chat.you".localized, seconds: take.seconds, isTake: true)
        guard let data = try? Data(contentsOf: take.file) else { return fail() }
        play(data)
    }

    func toggleCurrent() {
        if isLoading { return stop() }
        isPlaying ? pause() : resume()
    }

    /// Dragging the bars, also before the first play.
    func seek(to fraction: Double) {
        guard let track, sound != nil else { return }
        move(to: min(max(fraction, 0), 1) * track.seconds)
    }

    /// Five seconds back or forth for VoiceOver.
    func skip(_ seconds: Double) {
        guard sound != nil else { return }
        move(to: clock.position + seconds)
    }

    func nextSpeed() {
        let index = Self.speeds.firstIndex(of: speed) ?? 0
        set(speed: Self.speeds[(index + 1) % Self.speeds.count])
    }

    func set(speed: Float) {
        guard Self.speeds.contains(speed) else { return }
        self.speed = speed
        defaults.set(speed, forKey: Self.speedKey)
        sound?.rate = speed
        showOnLockScreen()
    }

    func stop() {
        end(othersGoOn: true)
        AudioFocus.release(self)
    }

    /// A message that was played while it was still on its way has got its id from the server.
    func renamed(_ messageID: String, to newID: String) {
        guard let track, track.messageID == messageID else { return }
        self.track = Track(messageID: newID, conversationID: track.conversationID, title: track.title, seconds: track.seconds, isTake: track.isTake)
    }

    /// 1×, 1,5×
    static func label(_ speed: Float) -> String {
        "\(speed.formatted(.number.precision(.fractionLength(0...1)).locale(AppLanguage.current.locale)))×"
    }

    // MARK: Playing

    private func start(_ message: ChatMessage, title: String) {
        let ready = preloaded?.id == message.id ? preloaded?.data : nil
        end(othersGoOn: false)
        track = Track(messageID: message.id, conversationID: message.conversationID, title: title, seconds: message.media?.seconds ?? 0)
        failedID = nil
        if let ready {
            if play(ready) { started(message) }
            return
        }
        isLoading = true
        loading = Task { [weak self, source] in
            let data = try? await source?(message)
            guard !Task.isCancelled, let self, self.track?.messageID == message.id else { return }
            self.isLoading = false
            guard let data else { return self.fail() }
            if self.play(data) { self.started(message) }
        }
    }

    private func started(_ message: ChatMessage) {
        onPlay?(message)
        // Files of the chat cannot be read once the phone is locked, so the next one is fetched while this one plays.
        guard let track, let following = next?(track) else { return }
        Task { [weak self, source] in
            guard let data = try? await source?(following) else { return }
            self?.preloaded = (following.id, data)
        }
    }

    @discardableResult
    private func play(_ data: Data) -> Bool {
        AudioFocus.take(self) { [weak self] in self?.end(othersGoOn: false) }
        do {
            try output.activate()
            let sound = try output.sound(from: data)
            sound.rate = speed
            sound.onEnd = { [weak self] in self?.reachedEnd() }
            guard sound.play() else { throw ChatMediaError.unusable }
            self.sound = sound
            clock.position = 0
            if let startFraction { seek(to: startFraction) }
            startFraction = nil
            isPlaying = true
            tick()
            showOnLockScreen()
            return true
        } catch {
            fail()
            return false
        }
    }

    private func pause(keepOthersQuiet: Bool = false) {
        guard isPlaying else { return }
        sound?.pause()
        output.rest()
        isPlaying = false
        ticking?.cancel()
        showOnLockScreen()
        // The music of another app comes back if nobody goes on listening. Not after the headphones were pulled out.
        guard !keepOthersQuiet else { return }
        releasing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, !self.isPlaying else { return }
            self.output.deactivate(othersGoOn: true)
        }
    }

    private func resume() {
        guard let sound else { return }
        releasing?.cancel()
        AudioFocus.take(self) { [weak self] in self?.end(othersGoOn: false) }
        guard (try? output.activate()) != nil else { return fail() }
        sound.rate = speed
        guard sound.play() else { return fail() }
        isPlaying = true
        tick()
        showOnLockScreen()
    }

    private func move(to seconds: Double) {
        guard let track, let sound else { return }
        // The very end would stop the message under the finger.
        let position = min(max(seconds, 0), max(track.seconds - 0.1, 0))
        sound.currentTime = position
        clock.position = position
        showOnLockScreen()
    }

    private func reachedEnd() {
        guard let track else { return }
        if !track.isTake, let following = next?(track) { return start(following, title: track.title) }
        stop()
    }

    private func end(othersGoOn: Bool) {
        loading?.cancel()
        ticking?.cancel()
        releasing?.cancel()
        sound?.onEnd = nil
        sound?.stop()
        sound = nil
        preloaded = nil
        goesOnAfterCall = false
        startFraction = nil
        guard track != nil else { return }
        track = nil
        isPlaying = false
        isLoading = false
        clock.position = 0
        output.deactivate(othersGoOn: othersGoOn)
        showOnLockScreen()
    }

    private func fail() {
        let id = track?.messageID
        stop()
        failedID = id
    }

    private func tick() {
        ticking?.cancel()
        guard ticksItself else { return }
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                self?.readPosition()
            }
        }
    }

    func readPosition() {
        guard let sound, isPlaying else { return }
        clock.position = min(sound.currentTime, track?.seconds ?? 0)
    }

    private func handle(_ event: VoiceOutputEvent) {
        switch event {
        case .interrupted:
            guard isPlaying else { return }
            pause(keepOthersQuiet: true)
            goesOnAfterCall = true
        case .interruptionEnded(let shouldResume):
            guard goesOnAfterCall else { return }
            goesOnAfterCall = false
            if shouldResume { resume() }
        case .unplugged:
            pause(keepOthersQuiet: true)
        case .heldToEar:
            if isPlaying { move(to: clock.position - 1) }
        }
    }

    // MARK: Lock screen

    private var hasCommands = false

    /// Without the name: others can see the lock screen.
    private func showOnLockScreen() {
        let center = MPNowPlayingInfoCenter.default()
        guard let track, sound != nil, output is PhoneOutput else {
            if output is PhoneOutput { center.nowPlayingInfo = nil }
            return
        }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: "chat.voice".localized,
            MPMediaItemPropertyArtist: "Sweezy",
            MPMediaItemPropertyPlaybackDuration: track.seconds,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: clock.position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(speed) : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        guard !hasCommands else { return }
        hasCommands = true
        let commands = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (VoicePlayer, MPRemoteCommandEvent) -> Void) {
            command.addTarget { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, self.track != nil else { return .noActionableNowPlayingItem }
                    action(self, event)
                    return .success
                }
            }
        }
        add(commands.playCommand) { player, _ in if !player.isPlaying { player.toggleCurrent() } }
        add(commands.pauseCommand) { player, _ in if player.isPlaying { player.toggleCurrent() } }
        add(commands.togglePlayPauseCommand) { player, _ in player.toggleCurrent() }
        add(commands.changePlaybackPositionCommand) { player, event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { player.move(to: event.positionTime) }
        }
    }
}

// MARK: - The phone

/// AVAudioPlayer keeps the pitch when the speed changes.
@MainActor
private final class PhoneSound: NSObject, VoiceSound, AVAudioPlayerDelegate {
    var onEnd: (() -> Void)?
    private let player: AVAudioPlayer

    init(data: Data) throws {
        player = try AVAudioPlayer(data: data)
        super.init()
        player.delegate = self
        // Has to be on before the player gets ready.
        player.enableRate = true
        guard player.prepareToPlay() else { throw ChatMediaError.unusable }
    }

    var currentTime: Double {
        get { player.currentTime }
        set { player.currentTime = newValue }
    }

    var rate: Float {
        get { player.rate }
        set { player.rate = newValue }
    }

    func play() -> Bool { player.play() }
    func pause() { player.pause() }
    func stop() { player.stop() }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.onEnd?() }
    }
}

/// The audio session, calls, headphones and the ear.
@MainActor
final class PhoneOutput: VoiceOutput {
    var onEvent: ((VoiceOutputEvent) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var isActive = false

    func sound(from data: Data) throws -> VoiceSound { try PhoneSound(data: data) }

    func activate() throws {
        // Heard with the silent switch on and with the screen locked. Music of other apps pauses.
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio)
        try session.setActive(true)
        if !isActive { watch() }
        isActive = true
        watchEar()
    }

    func rest() { UIDevice.current.isProximityMonitoringEnabled = false }

    func deactivate(othersGoOn: Bool) {
        guard isActive else { return }
        isActive = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        UIDevice.current.isProximityMonitoringEnabled = false
        // Refused while something else still plays, which is fine: then that one gives it back.
        if othersGoOn { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private func watch() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
                let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if type == .began {
                        self.onEvent?(.interrupted)
                    } else {
                        self.isActive = false
                        self.observers.forEach(center.removeObserver)
                        self.observers = []
                        self.onEvent?(.interruptionEnded(shouldResume: options.contains(.shouldResume)))
                    }
                }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
                MainActor.assumeIsolated {
                    if reason == .oldDeviceUnavailable { self?.onEvent?(.unplugged) }
                    if reason == .oldDeviceUnavailable || reason == .newDeviceAvailable { self?.watchEar() }
                }
            },
            center.addObserver(forName: UIDevice.proximityStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.earChanged() }
            }
        ]
    }

    /// The ear speaker belongs to a category that may record, so only if the microphone is allowed already: a voice
    /// message must not make iOS ask for it.
    private func watchEar() {
        let usesHeadphones = AVAudioSession.sharedInstance().currentRoute.outputs.contains { ![.builtInSpeaker, .builtInReceiver].contains($0.portType) }
        UIDevice.current.isProximityMonitoringEnabled = isActive && !usesHeadphones && AVAudioApplication.shared.recordPermission == .granted
    }

    private func earChanged() {
        guard isActive else { return }
        let session = AVAudioSession.sharedInstance()
        if UIDevice.current.proximityState {
            try? session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.allowBluetoothHFP])
            onEvent?(.heldToEar)
        } else {
            try? session.setCategory(.playback, mode: .spokenAudio)
        }
    }
}
