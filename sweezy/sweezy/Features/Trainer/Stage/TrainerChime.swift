import AVFoundation
import UIKit

/// Ten notes, one for each answer. They never change the audio session, and the voice always comes first.
@MainActor
final class TrainerChime {
    private var players: [Int: AVAudioPlayer] = [:]
    private var tune: Task<Void, Never>?

    static func url(_ index: Int) -> URL? { Bundle.main.url(forResource: "trainer-note-\(index)", withExtension: "m4a") }

    /// Loads the next note, so that it comes without a delay.
    func prepare(_ index: Int) { player(index)?.prepareToPlay() }

    func play(_ index: Int, volume: Float) {
        guard let player = player(index) else { return }
        player.volume = volume
        player.currentTime = 0
        player.play()
        prepare(index + 1)
    }

    /// The notes of all answers again, in 1.2 seconds.
    func playTune(_ volumes: [Float]) {
        tune?.cancel()
        tune = Task {
            for (index, volume) in volumes.prefix(SavedConversation.answersTotal).enumerated() {
                guard !Task.isCancelled else { return }
                play(index, volume: volume)
                try? await Task.sleep(nanoseconds: UInt64(1_200_000_000 / max(volumes.count, 1)))
            }
        }
    }

    /// The voice begins: what still sounds goes away in 80 ms.
    func fade() {
        tune?.cancel()
        players.values.filter(\.isPlaying).forEach { $0.setVolume(0, fadeDuration: 0.08) }
    }

    /// The microphone opens.
    func stop() {
        tune?.cancel()
        players.values.forEach { $0.stop() }
    }

    func tap(_ strength: Double) {
        UIImpactFeedbackGenerator(style: strength > 0.7 ? .rigid : .soft).impactOccurred(intensity: strength)
    }

    private func player(_ index: Int) -> AVAudioPlayer? {
        guard (0..<SavedConversation.answersTotal).contains(index) else { return nil }
        if let player = players[index] { return player }
        guard let url = Self.url(index), let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        players[index] = player
        return player
    }
}
