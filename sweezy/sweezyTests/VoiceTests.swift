import AVFoundation
import Foundation
import Testing
@testable import sweezy

/// Recording and playing with a scripted microphone and loudspeaker. The shared audio focus allows one voice at a time,
/// so these tests run one after the other.
@MainActor
@Suite(.serialized)
struct VoiceTests {
    private final class Microphone: VoiceMicrophone {
        var isAllowed: Bool? = true
        var answer = true
        var questions = 0
        var isBroken = false
        var seconds: Double = 0
        var decibels: Float = -20
        var onInterruption: (() -> Void)?
        private(set) var isRunning = false
        private var file: URL?

        func askForAccess() async -> Bool {
            questions += 1
            isAllowed = answer
            return answer
        }

        func start(writingTo file: URL) throws {
            if isBroken { throw VoiceFile.Failure.unreadable }
            self.file = file
            isRunning = true
            seconds = 0
        }

        func stop() {
            isRunning = false
            if let file { try? ChatSamples.writeHum(seconds: seconds, to: file) }
            file = nil
        }
    }

    private final class Sound: VoiceSound {
        var currentTime: Double = 0
        var rate: Float = 1
        var isRunning = false
        var onEnd: (() -> Void)?
        func play() -> Bool { isRunning = true; return true }
        func pause() { isRunning = false }
        func stop() { isRunning = false }
    }

    private final class Output: VoiceOutput {
        var sounds: [Sound] = []
        var isActive = false
        var releases: [Bool] = []
        var refuses = false
        var onEvent: ((VoiceOutputEvent) -> Void)?
        var sound: Sound? { sounds.last }
        func sound(from data: Data) throws -> VoiceSound {
            if refuses { throw ChatMediaError.unusable }
            let sound = Sound()
            sounds.append(sound)
            return sound
        }
        func activate() throws { isActive = true }
        func rest() {}
        func deactivate(othersGoOn: Bool) {
            isActive = false
            releases.append(othersGoOn)
        }
    }

    private let microphone = Microphone()
    private let output = Output()

    private func recorder() -> VoiceRecorder { VoiceRecorder(microphone: microphone, ticksItself: false) }

    private func player() throws -> VoicePlayer {
        let name = "voice-\(UUID().uuidString)"
        let player = VoicePlayer(output: output, defaults: try #require(UserDefaults(suiteName: name)), ticksItself: false)
        player.source = { _ in Data([1]) }
        return player
    }

    private func voice(_ id: String, seconds: Double = 10, from sender: String = "o") -> ChatMessage {
        ChatMessage(id: id, conversationID: "c1", senderID: sender, clientMessageID: id, body: "Voice", createdAt: Date(), media: ChatMedia(kind: .voice, durationMS: Int(seconds * 1000)))
    }

    private func until(atMost limit: Duration = .seconds(1.5), _ condition: () -> Bool) async {
        let end = ContinuousClock.now + limit
        while !condition(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(condition())
    }

    // MARK: The file

    /// Reads the frames as the server does.
    private func frames(_ data: Data) throws -> Int {
        var index = 0, count = 0
        while index < data.count {
            let head = Array(data[index..<min(index + 7, data.count)])
            try #require(head.count == 7 && head[0] == 0xFF && head[1] & 0xF7 == 0xF1)
            #expect(head[2] >> 6 == 1)                      // AAC-LC
            #expect((head[2] >> 2) & 0xF == 6)              // 24 000 Hz
            #expect((head[2] & 1) << 2 | head[3] >> 6 == 1) // one channel
            #expect(head[6] & 3 == 0)                       // one block
            let length = Int(head[3] & 3) << 11 | Int(head[4]) << 3 | Int(head[5]) >> 5
            try #require(length > 7 && index + length <= data.count)
            index += length
            count += 1
        }
        return count
    }

    @Test func aRecordingBecomesTheFileTheServerReads() throws {
        let folder = FileManager.default.temporaryDirectory
        for ending in ["aac", "m4a"] {
            let raw = folder.appendingPathComponent("raw-\(UUID().uuidString).\(ending)"), target = folder.appendingPathComponent("new-\(UUID().uuidString).aac")
            if ending == "aac" { try ChatSamples.writeHum(seconds: 3, to: raw) } else { try m4a(raw, seconds: 3) }
            let milliseconds = try VoiceFile.rewrite(raw, to: target)
            #expect(abs(milliseconds - 3000) < 150, "\(ending): \(milliseconds)")
            let data = try Data(contentsOf: target)
            #expect(try frames(data) * 1024 * 1000 / 24_000 == milliseconds)
            #expect(try AVAudioPlayer(data: data).prepareToPlay())
        }
    }

    private func m4a(_ file: URL, seconds: Double) throws {
        let recording = try AVAudioFile(forWriting: file, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000])
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: recording.processingFormat, frameCapacity: AVAudioFrameCount(seconds * 24_000)))
        buffer.frameLength = buffer.frameCapacity
        try recording.write(from: buffer)
    }

    @Test func aRecordingThatWasCutOffIsKeptUpToThere() throws {
        let folder = FileManager.default.temporaryDirectory
        let raw = folder.appendingPathComponent("cut-\(UUID().uuidString).aac"), target = folder.appendingPathComponent("cut-new-\(UUID().uuidString).aac")
        try ChatSamples.writeHum(seconds: 4, to: raw)
        let whole = try Data(contentsOf: raw)
        try whole.prefix(whole.count * 3 / 4).write(to: raw)
        #expect(try VoiceFile.rewrite(raw, to: target) > 2000)
        _ = try frames(try Data(contentsOf: target))
    }

    @Test func otherSoundsAreRefused() throws {
        let folder = FileManager.default.temporaryDirectory
        let text = folder.appendingPathComponent("no-\(UUID().uuidString).aac"), target = folder.appendingPathComponent("never-\(UUID().uuidString).aac")
        try Data("hello".utf8).write(to: text)
        #expect(throws: VoiceFile.Failure.self) { try VoiceFile.rewrite(text, to: target) }
        let short = folder.appendingPathComponent("short-\(UUID().uuidString).aac")
        try ChatSamples.writeHum(seconds: 0.5, to: short)
        #expect(throws: VoiceFile.Failure.self) { try VoiceFile.rewrite(short, to: target) }
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func loudnessBecomesBars() {
        #expect(VoiceFile.level(decibels: 0) == 15)
        #expect(VoiceFile.level(decibels: 6) == 15)
        #expect(VoiceFile.level(decibels: -50) == 0)
        #expect(VoiceFile.level(decibels: -160) == 0)
        #expect(VoiceFile.level(decibels: -25) == 8)
        #expect(VoiceFile.level(decibels: .nan) == 0)
        #expect(VoiceFile.waveform([]) == String(repeating: "0", count: 48))
        #expect(VoiceFile.waveform([7]) == String(repeating: "7", count: 48))
        #expect(VoiceFile.waveform(Array(repeating: 0, count: 480) + Array(repeating: 15, count: 480)) == String(repeating: "0", count: 24) + String(repeating: "f", count: 24))
        // The loudest moment of a part counts.
        var levels = Array(repeating: 1, count: 4800)
        levels[50] = 12
        #expect(VoiceFile.waveform(levels).first == "c")
        for count in [1, 20, 47, 48, 49, 6000] { #expect(VoiceFile.waveform(Array(repeating: 3, count: count)).count == 48) }
    }

    // MARK: Recording

    @Test func aRecordingIsHeardBeforeItIsSent() async throws {
        let recorder = recorder()
        #expect(await recorder.begin(in: "c1", locked: true) == .started)
        #expect(recorder.phase(in: "c1") == .recording(locked: true))
        #expect(recorder.phase(in: "c2") == .idle)
        for _ in 0..<60 {
            microphone.seconds += 0.05
            recorder.measure()
        }
        #expect(recorder.levels.count == 60)
        #expect(recorder.stop())
        guard case .preview(let take) = recorder.phase(in: "c1") else { return #expect(Bool(false)) }
        #expect(abs(take.durationMS - 3000) < 150)
        #expect(take.waveform.count == 48)
        #expect(FileManager.default.fileExists(atPath: take.file.path))
        // Another chat can record meanwhile, this one cannot.
        #expect(await recorder.begin(in: "c1", locked: true) == .failed)
        #expect(await recorder.begin(in: "c2", locked: true) == .started)
        recorder.discard(in: "c2")
        recorder.discard(in: "c1")
        #expect(recorder.phase(in: "c1") == .idle)
        #expect(!FileManager.default.fileExists(atPath: take.file.path))
    }

    @Test func iOSAsksOnceAndARefusalIsNoDeadEnd() async {
        microphone.isAllowed = nil
        microphone.answer = false
        let recorder = recorder()
        #expect(await recorder.begin(in: "c1", locked: false) == .denied)
        #expect(await recorder.begin(in: "c1", locked: false) == .denied)
        #expect(microphone.questions == 1)
        microphone.isAllowed = nil
        microphone.answer = true
        // The finger is up again after the question, so nobody has to hold.
        #expect(await recorder.begin(in: "c1", locked: false) == .started)
        #expect(recorder.phase(in: "c1") == .recording(locked: true))
        recorder.discard(in: "c1")
    }

    @Test func fiveMinutesAreTheEnd() async {
        let recorder = recorder()
        _ = await recorder.begin(in: "c1", locked: true)
        microphone.seconds = 299.9
        recorder.measure()
        #expect(recorder.phase(in: "c1") == .recording(locked: true))
        microphone.seconds = 300
        recorder.measure()
        guard case .preview(let take) = recorder.phase(in: "c1") else { return #expect(Bool(false)) }
        #expect(take.durationMS <= 305_000)
        #expect(recorder.notes["c1"] == "chat.voice.max")
        recorder.discard(in: "c1")
    }

    @Test func aCallKeepsWhatWasSaid() async {
        let recorder = recorder()
        _ = await recorder.begin(in: "c1", locked: false)
        microphone.seconds = 4
        microphone.onInterruption?()
        guard case .preview = recorder.phase(in: "c1") else { return #expect(Bool(false)) }
        #expect(recorder.notes["c1"] == "chat.voice.interrupted")
        #expect(!microphone.isRunning)
        recorder.forgetEverything()
        #expect(recorder.phase(in: "c1") == .idle)
    }

    @Test func leavingTheChatKeepsTheTakeButNotAHalfSecond() async {
        let recorder = recorder()
        _ = await recorder.begin(in: "c1", locked: true)
        microphone.seconds = 0.5
        recorder.leave("c1")
        #expect(recorder.phase(in: "c1") == .idle)
        _ = await recorder.begin(in: "c1", locked: true)
        microphone.seconds = 5
        recorder.leave("c2")
        #expect(recorder.phase(in: "c1") == .recording(locked: true))
        recorder.leave("c1")
        guard case .preview = recorder.phase(in: "c1") else { return #expect(Bool(false)) }
        recorder.forgetEverything()
    }

    @Test func aMicrophoneThatDoesNotStartSaysSo() async {
        microphone.isBroken = true
        let recorder = recorder()
        #expect(await recorder.begin(in: "c1", locked: true) == .failed)
        #expect(recorder.notes["c1"] == "chat.voice.failed")
        #expect(recorder.phase(in: "c1") == .idle)
    }

    // MARK: The finger

    private final class Diary {
        var takes: [VoiceTake] = []
        var denials = 0
        var touches: [VoiceHold.Touch] = []
    }

    private func hold(_ recorder: VoiceRecorder) -> (VoiceHold, Diary) {
        let hold = VoiceHold(recorder: recorder, conversationID: "c1"), diary = Diary()
        hold.onOutcome = { if case .take(let take) = $0 { diary.takes.append(take) } else { diary.denials += 1 } }
        hold.feel = { diary.touches.append($0) }
        return (hold, diary)
    }

    @Test func holdingAndLettingGoSends() async {
        let recorder = recorder(), (hold, diary) = hold(recorder)
        hold.act(.down)
        #expect(recorder.phase(in: "c1") == .idle)
        await until { recorder.phase(in: "c1") == .recording(locked: false) }
        microphone.seconds = 3
        hold.act(.moved(CGSize(width: -60, height: -20)))
        #expect(hold.slide == 60)
        hold.act(.up)
        #expect(diary.takes.count == 1)
        #expect(diary.touches == [.start])
        #expect(recorder.phase(in: "c1") == .idle)
        #expect(hold.slide == 0)
    }

    @Test func aShortTapRecordsHandsFree() async {
        let recorder = recorder(), (hold, diary) = hold(recorder)
        hold.act(.down)
        hold.act(.up)
        await until { recorder.phase(in: "c1") == .recording(locked: true) }
        microphone.seconds = 2
        // A late finger changes nothing any more.
        hold.act(.up)
        #expect(recorder.phase(in: "c1") == .recording(locked: true))
        #expect(diary.takes.isEmpty)
        recorder.discard(in: "c1")
    }

    @Test func slidingThrowsAwayAndSlidingUpLocks() async {
        let recorder = recorder(), (hold, diary) = hold(recorder)
        hold.act(.down)
        await until { recorder.phase(in: "c1") == .recording(locked: false) }
        microphone.seconds = 3
        hold.act(.moved(CGSize(width: -109, height: 0)))
        #expect(recorder.phase(in: "c1") == .recording(locked: false))
        hold.act(.moved(CGSize(width: -110, height: 0)))
        #expect(recorder.phase(in: "c1") == .idle)
        hold.act(.up)
        #expect(diary.takes.isEmpty)
        #expect(diary.touches == [.start, .cancel])

        hold.act(.down)
        await until { recorder.phase(in: "c1") == .recording(locked: false) }
        hold.act(.moved(CGSize(width: -10, height: -70)))
        #expect(recorder.phase(in: "c1") == .recording(locked: true))
        microphone.seconds = 3
        hold.act(.moved(CGSize(width: -200, height: -70)))
        hold.act(.up)
        #expect(recorder.phase(in: "c1") == .recording(locked: true))
        #expect(diary.takes.isEmpty)
        #expect(diary.touches.last == .lock)
        recorder.discard(in: "c1")
    }

    @Test func lettingGoTooEarlySaysHowItWorks() async {
        let recorder = recorder(), (hold, diary) = hold(recorder)
        hold.act(.down)
        await until { recorder.phase(in: "c1") == .recording(locked: false) }
        microphone.seconds = 0.6
        hold.act(.up)
        #expect(hold.isHintShown)
        #expect(diary.takes.isEmpty)
        #expect(diary.touches == [.start, .hint])
        #expect(recorder.phase(in: "c1") == .idle)
        try? await Task.sleep(for: .seconds(2.3))
        #expect(!hold.isHintShown)
    }

    @Test func whatIOSInterruptsIsKeptButNotSent() async {
        let recorder = recorder(), (hold, diary) = hold(recorder)
        hold.act(.down)
        await until { recorder.phase(in: "c1") == .recording(locked: false) }
        microphone.seconds = 3
        hold.act(.lost)
        guard case .preview = recorder.phase(in: "c1") else { return #expect(Bool(false)) }
        #expect(diary.takes.isEmpty)
        recorder.forgetEverything()
    }

    @Test func withoutAccessTheFingerGetsAnAnswer() async {
        microphone.isAllowed = false
        let recorder = recorder(), (hold, diary) = hold(recorder)
        hold.act(.down)
        await until { diary.denials == 1 }
        hold.act(.up)
        #expect(diary.denials == 1)
        #expect(!hold.isHintShown)
    }

    // MARK: Playing

    @Test func speedsGoRoundAndAreRemembered() throws {
        let name = "voice-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        let player = VoicePlayer(output: output, defaults: defaults, ticksItself: false)
        #expect(player.speed == 1)
        var seen: [Float] = []
        for _ in 0..<4 {
            player.nextSpeed()
            seen.append(player.speed)
        }
        #expect(seen == [1.5, 2, 0.5, 1])
        player.set(speed: 0.5)
        player.set(speed: 7)
        #expect(VoicePlayer(output: output, defaults: defaults, ticksItself: false).speed == 0.5)
    }

    @Test func aMessagePlaysPausesAndJumps() async throws {
        let player = try player()
        var heard: [String] = []
        player.onPlay = { heard.append($0.id) }
        player.set(speed: 2)
        player.toggle(voice("1"), title: "Olena")
        #expect(player.isLoading)
        await until { player.isPlaying }
        #expect(heard == ["1"])
        #expect(output.sound?.rate == 2)
        output.sound?.currentTime = 4
        player.readPosition()
        #expect(player.clock.position == 4)
        player.toggle(voice("1"), title: "Olena")
        #expect(!player.isPlaying)
        #expect(player.track != nil)
        player.seek(to: 0.8)
        #expect(output.sound?.currentTime == 8)
        player.skip(-5)
        #expect(player.clock.position == 3)
        player.skip(100)
        #expect(player.clock.position < 10)
        player.toggleCurrent()
        #expect(player.isPlaying)
        player.set(speed: 0.5)
        #expect(output.sound?.rate == 0.5)
        player.stop()
        #expect(player.track == nil)
        #expect(output.releases.last == true)
    }

    @Test func aFingerOnTheBarsStartsThere() async throws {
        let player = try player()
        player.play(voice("1"), title: "Olena", from: 0.5)
        await until { player.isPlaying }
        #expect(output.sound?.currentTime == 5)
        player.play(voice("1"), title: "Olena", from: 0.2)
        #expect(output.sound?.currentTime == 2)
        player.stop()
    }

    @Test func theNextUnheardOnePlaysOn() async throws {
        let player = try player()
        let messages = ["1": voice("1"), "2": voice("2")]
        player.next = { $0.messageID == "1" ? messages["2"] : nil }
        player.toggle(try #require(messages["1"]), title: "Olena")
        await until { player.isPlaying }
        output.sound?.onEnd?()
        await until { player.track?.messageID == "2" && player.isPlaying }
        // Music of another app does not come back for the moment in between.
        #expect(output.releases.last == false)
        output.sound?.onEnd?()
        #expect(player.track == nil)
        #expect(output.releases.last == true)
    }

    @Test func whichOneIsNext() throws {
        let store = ChatStore(outbox: ChatOutbox(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        var played = voice("3")
        played.media?.playedAt = Date()
        store.signInForTest("me", messages: ["c1": [voice("1"), voice("2", from: "me"), played, voice("4")]])
        func track(_ id: String) -> VoicePlayer.Track { .init(messageID: id, conversationID: "c1", title: "", seconds: 1) }
        #expect(store.nextVoice(after: track("1"))?.id == "4")
        #expect(store.nextVoice(after: track("4")) == nil)
        // Own messages do not play on.
        #expect(store.nextVoice(after: track("2")) == nil)
    }

    @Test func callsAndHeadphones() async throws {
        let player = try player()
        player.toggle(voice("1"), title: "Olena")
        await until { player.isPlaying }
        output.sound?.currentTime = 5
        player.readPosition()
        output.onEvent?(.heldToEar)
        #expect(player.clock.position == 4)
        output.onEvent?(.interrupted)
        #expect(!player.isPlaying)
        output.onEvent?(.interruptionEnded(shouldResume: true))
        #expect(player.isPlaying)
        output.onEvent?(.interrupted)
        output.onEvent?(.interruptionEnded(shouldResume: false))
        #expect(!player.isPlaying)
        player.toggleCurrent()
        output.onEvent?(.unplugged)
        #expect(!player.isPlaying)
        // Pulled out headphones do not start it again.
        output.onEvent?(.interruptionEnded(shouldResume: true))
        #expect(!player.isPlaying)
        player.stop()
    }

    @Test func whatCannotBePlayedSaysSo() async throws {
        let player = try player()
        output.refuses = true
        player.toggle(voice("1"), title: "Olena")
        await until { player.failedID == "1" }
        #expect(player.track == nil)
        output.refuses = false
        player.toggle(voice("1"), title: "Olena")
        await until { player.isPlaying }
        #expect(player.failedID == nil)
        player.stop()
    }

    @Test func recordingStopsPlaying() async throws {
        let player = try player(), recorder = recorder()
        player.toggle(voice("1"), title: "Olena")
        await until { player.isPlaying }
        _ = await recorder.begin(in: "c1", locked: true)
        #expect(!player.isPlaying)
        #expect(AudioFocus.isHeld(by: recorder))
        // And listening ends a recording without losing it.
        microphone.seconds = 3
        player.toggle(voice("1"), title: "Olena")
        await until { player.isPlaying }
        guard case .preview(let take) = recorder.phase(in: "c1") else { return #expect(Bool(false)) }
        player.toggle(take, conversationID: "c1")
        #expect(player.track?.isTake == true)
        #expect(player.track?.seconds == take.seconds)
        player.stop()
        recorder.forgetEverything()
    }

    @Test func aMessageKeepsPlayingWhenTheServerNamesIt() async throws {
        let player = try player()
        player.toggle(voice("local-1", from: "me"), title: "")
        await until { player.isPlaying }
        player.renamed("local-1", to: "server-1")
        #expect(player.track?.messageID == "server-1")
        #expect(player.isPlaying)
        player.stop()
    }

    // MARK: Together with the German trainer

    @Test func theTrainerSwitchesTheMicrophoneOnAndStopsAVoiceMessage() async throws {
        let player = try player()
        player.toggle(voice("1"), title: "Olena")
        await until { player.isPlaying }
        try AVAudioSession.sharedInstance().setCategory(.playback)

        let use = await TrainerAudioSession.begin {}
        #expect(!player.isPlaying)
        #expect(AVAudioSession.sharedInstance().category == .playAndRecord)

        // The voice ends and the microphone starts: the sound stays on.
        let next = await TrainerAudioSession.begin {}
        TrainerAudioSession.end(use, after: .zero)
        try await Task.sleep(for: .milliseconds(200))
        #expect(AVAudioSession.sharedInstance().category == .playAndRecord)

        TrainerAudioSession.end(next, after: .zero)
        // Switching the sound of the simulator off can block for seconds while other suites run.
        await until(atMost: .seconds(20)) { AVAudioSession.sharedInstance().category == .playback }
        #expect(AVAudioSession.sharedInstance().category == .playback)
    }

    @Test func aVoiceMessageStopsTheTrainerAndKeepsItsSound() async throws {
        let player = try player()
        var stops = 0
        let use = await TrainerAudioSession.begin { stops += 1 }
        TrainerAudioSession.end(use, after: .milliseconds(100))
        player.toggle(voice("1"), title: "Olena")
        await until { player.isPlaying }
        #expect(stops == 1)
        // The end of the trainer must not switch off the sound of the message.
        try await Task.sleep(for: .milliseconds(300))
        #expect(AVAudioSession.sharedInstance().category == .playAndRecord)
        #expect(player.isPlaying)
        player.stop()
    }

    @Test func theRealVoiceOfTheTrainerAsksForTheSound() async throws {
        try AVAudioSession.sharedInstance().setCategory(.playback)
        let speaker = SystemTrainerSpeaker()
        guard speaker.hasVoice(language: "de") else { return }
        let speaking = Task { await speaker.speak("Guten Tag.", language: "de", country: .germany, pace: .slow) }
        await until { AVAudioSession.sharedInstance().category == .playAndRecord }
        #expect(AVAudioSession.sharedInstance().category == .playAndRecord)
        speaker.stop()
        await speaking.value
        #expect(!speaker.isSpeaking)
    }
}
