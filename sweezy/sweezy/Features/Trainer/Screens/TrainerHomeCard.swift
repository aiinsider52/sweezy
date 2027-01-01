import SwiftUI

/// The trainer on the home page: a picture, a microphone and one line that says what waits today.
struct TrainerHomeCard: View {
    let action: () -> Void
    @ObservedObject private var store = TrainerStore.shared
    @ObservedObject private var quotaStore = TrainerQuotaStore.shared
    @Environment(\.dynamicTypeSize) private var textSize

    private var line: String {
        let due = store.dueWords.count
        if store.resumable != nil, quotaStore.availability != .closed { return "trainer.resume".trainer }
        if due > 0 { return "trainer.home.words".trainer(due) }
        return (quotaStore.availability == .closed ? "trainer.home.text_tasks" : "trainer.home.text").trainer
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        Button(action: action) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("trainer.home.title".trainer).trainerFont(21, .black, most: 1.5).foregroundColor(JourneyVisual.primaryText)
                    Text(line).trainerFont(14, .medium, most: 1.7).foregroundColor(JourneyVisual.secondaryText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 18)
                .padding(.trailing, 12)
                .padding(.vertical, 18)
                Color.clear
                    .frame(width: textSize.isAccessibilitySize ? 96 : 140)
                    .overlay { FocusedSceneImage(name: "story-language", focusY: 0.1, size: FocusedSceneImage.cardSize) }
                    .cropped()
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(.black)
                            .frame(width: 46, height: 46)
                            .background(JourneyVisual.lime, in: Circle())
                            .padding(10)
                    }
            }
            .frame(minHeight: 132)
            .background(Theme.Colors.card, in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
            .contentShape(shape)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("trainer.home.title".trainer + ". " + line)
        .accessibilityIdentifier("home.trainer")
    }
}
