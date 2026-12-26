import SwiftUI

/// The place above the messages where the partner is. Today a photo of the scene.
/// It already gets everything a moving partner needs: the phase, the sentence and the word that is being said.
struct TrainerStage: View {
    let scene: TrainerScene
    let phase: TrainerConversation.Phase
    /// The sentence that is being read out, `nil` while the partner is silent.
    let spokenText: String?
    /// Changes with every word. Only a view that moves with the voice should observe it.
    let voice: TrainerVoice

    static let height: CGFloat = 150

    var body: some View {
        FocusedSceneImage(name: scene.picture, focusY: 0.12)
            .frame(height: Self.height)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityHidden(true)
    }
}
