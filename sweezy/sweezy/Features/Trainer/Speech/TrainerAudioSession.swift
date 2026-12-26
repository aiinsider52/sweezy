import AVFoundation

/// One audio session for speaking and listening, set once while a conversation or a speaking task is open.
enum TrainerAudioSession {
    /// Changing the session can take a moment, so it is not done on the main thread. One after the other, in the order asked for.
    private static let queue = DispatchQueue(label: "trainer.audio-session", qos: .userInitiated)

    /// Bluetooth headphones play the voice in good quality (A2DP) and the phone's own microphone listens.
    /// The voice and the microphone are never on together, so no echo has to be removed.
    static func activate() async {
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
    static func deactivate() {
        queue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            try? session.setCategory(.playback)
        }
    }
}
