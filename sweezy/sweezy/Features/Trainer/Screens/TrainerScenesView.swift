import SwiftUI

/// Four letters, and what the chosen one means.
struct TrainerLevelPicker: View {
    @Binding var level: TrainerLevel
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ForEach(TrainerLevel.allCases) { button($0) }
            }
            .padding(5)
            .background(JourneyVisual.softSurface, in: Capsule())
            Text(level.explanation)
                .trainerFont(15, .semibold).foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 6)
                .contentTransition(.opacity)
                .accessibilityHidden(true)
        }
        .sensoryFeedback(.selection, trigger: level)
    }

    private func button(_ item: TrainerLevel) -> some View {
        let isChosen = level == item
        let traits: AccessibilityTraits = isChosen ? .isSelected : []
        return Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.8)) { level = item }
        } label: {
            Text(item.rawValue)
                .trainerFont(17, .heavy, most: 1.4)
                .foregroundColor(isChosen ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background {
                    if isChosen { Capsule().fill(JourneyVisual.primaryText).matchedGeometryEffect(id: "level", in: space) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("trainer.level.title".trainer + " \(item.rawValue). \(item.explanation)")
        .accessibilityAddTraits(traits)
        .accessibilityIdentifier("trainer.level.\(item.rawValue)")
    }
}

struct TrainerScenesView: View {
    @ObservedObject private var store = TrainerStore.shared
    @State private var level: TrainerLevel
    @State private var chosen: TrainerScene?
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var width

    init(level: TrainerLevel) { _level = State(initialValue: level) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("trainer.scenes.title".trainer).trainerHeading(34).foregroundColor(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
                TrainerLevelPicker(level: $level)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: textSize.isAccessibilitySize ? 1 : width == .regular ? 3 : 2), spacing: 12) {
                    ForEach(Array(TrainerScene.everyday.enumerated()), id: \.element) { index, scene in
                        card(scene).paperworkRises(index / 2)
                    }
                }
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 128)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $chosen) { scene in
            TrainerBriefView(topic: TrainerTopic(scene: scene, level: level)).interactiveSwipeBackEnabled { chosen = nil }
        }
        .onChange(of: level) { _, level in store.set(level: level) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.scenes")
    }

    private func card(_ scene: TrainerScene) -> some View {
        let done = store.finishedCount(scene, level), title = scene.title(country: TrainerLauncher.country)
        return Button { chosen = scene } label: {
            TrainerPhotoCard(picture: scene.picture, radius: 24, focusY: 0.1) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).trainerFont(18, .heavy, most: 1.7).foregroundColor(.white)
                    if done > 0 {
                        Label("trainer.scene.done".trainer(done), systemImage: "checkmark")
                            .trainerFont(13, .bold, most: 1.6).foregroundColor(JourneyVisual.lime)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(15)
                .padding(.top, 56)
            }
            .frame(minHeight: 172)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(done > 0 ? title + ". " + "trainer.scene.done".trainer(done) : title)
        .accessibilityIdentifier("trainer.scene.\(scene.rawValue)")
    }
}
