import AVFoundation

/// One audio session for speaking and listening. The voice and the microphone ask for it every time they start,
/// because a call, a voice message or another screen may have changed it in between.
@MainActor
enum TrainerAudioSession {
    private final class Owner {}
    private static let owner = Owner()
    private static var use = 0
    private static var closing: Task<Void, Never>?

    /// Stops a voice message or a text read aloud, then switches the sound on. Returns the number for `end`.
    static func begin(stop: @escaping () -> Void) async -> Int {
        closing?.cancel()
        use += 1
        let current = use
        AudioFocus.take(owner, stop: stop)
        await activate()
        return current
    }

    /// Music of other apps comes back after a pause, not between two sentences.
    /// Does nothing if the voice or the microphone has started again, or if the chat took over the sound.
    static func end(_ ended: Int, after pause: Duration = .seconds(8)) {
        guard ended == use else { return }
        closing?.cancel()
        closing = Task {
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled, ended == use, AudioFocus.isHeld(by: owner) else { return }
            AudioFocus.release(owner)
            deactivate()
        }
    }

    /// Changing the session can take a moment, so it is not done on the main thread. One after the other, in the order asked for.
    private nonisolated static let queue = DispatchQueue(label: "trainer.audio-session", qos: .userInitiated)

    /// Bluetooth headphones play the voice in good quality (A2DP) and the phone's own microphone listens.
    /// The voice and the microphone are never on together, so no echo has to be removed.
    private nonisolated static func activate() async {
        await withCheckedContinuation { continuation in
            queue.async {
                let session = AVAudioSession.sharedInstance()
                try? session.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker, .allowBluetoothA2DP, .duckOthers])
                try? session.setActive(true)
                continuation.resume()
            }
        }
    }

    /// Music of other apps goes on. The rest of Sweezy only plays sound.
    private nonisolated static func deactivate() {
        queue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(.playback)
        }
    }
}
