import SwiftUI

/// What the conversation is about, and five sentences that help.
struct TrainerBriefView: View {
    let topic: TrainerTopic
    @StateObject private var launcher = TrainerLauncher()
    @State private var speaker = TrainerDesk.speaker()
    /// The sentence that is being read.
    @State private var playing: String?

    private var content: TrainerContent { .shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                photo
                VStack(alignment: .leading, spacing: 26) {
                    if let obstacle = launcher.obstacle {
                        TrainerObstacleCard(obstacle: obstacle, openTasks: openTasks) { launcher.showsPlus = true }
                    }
                    goal
                    VStack(alignment: .leading, spacing: 12) {
                        TrainerSectionTitle(text: "trainer.brief.phrases".trainer)
                        TrainerPhrases(phrases: content.phrases(topic.scene, topic.level), playing: playing, play: speaker.hasVoice(language: "de") ? play : nil)
                    }
                    Text("trainer.brief.note".trainer).trainerFont(14).foregroundColor(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 22)
                .padding(.bottom, 24)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TrainerStartButtons(launcher: launcher, title: "trainer.brief.start".trainer, start: {
                speaker.stop()
                launcher.start(topic)
            }, tasks: openTasks)
        }
        .trainerLauncher(launcher)
        .hidesTabBar()
        .onDisappear { speaker.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.brief")
    }

    private var photo: some View {
        TrainerPhotoCard(picture: topic.scene.picture, radius: 0, focusY: 0.12) {
            HStack(alignment: .bottom, spacing: 12) {
                Text(topic.scene.title(country: TrainerLauncher.country)).trainerHeading(32).foregroundColor(.white).accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(topic.level.rawValue).trainerFont(16, .heavy, most: 1.4).foregroundColor(.black)
                    .padding(.horizontal, 14).frame(minHeight: 36).background(JourneyVisual.lime, in: Capsule())
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.bottom, 20)
            .padding(.top, 150)
        }
        .frame(minHeight: 300)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 32, bottomTrailingRadius: 32, style: .continuous))
    }

    private var goal: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "flag.fill").font(.system(size: 17, weight: .bold)).foregroundColor(.black)
                .frame(width: 44, height: 44).background(JourneyVisual.lime, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("trainer.brief.goal".trainer).trainerFont(14, .bold).foregroundColor(JourneyVisual.secondaryText)
                Text(content.goal(topic.scene, topic.level)).trainerFont(19, .heavy, most: 1.8).foregroundColor(JourneyVisual.primaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func openTasks() {
        speaker.stop()
        launcher.openTasks(scene: topic.scene, level: topic.level)
    }

    private func play(_ sentence: String) {
        speaker.stop()
        playing = sentence
        Task {
            await speaker.speak(sentence, language: "de", country: TrainerLauncher.country, pace: .level(topic.level))
            if playing == sentence { playing = nil }
        }
    }
}

struct TrainerPhrases: View {
    let phrases: [TrainerPhrase]
    var playing: String?
    var play: ((String) -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(phrases.enumerated()), id: \.element.de) { index, phrase in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(phrase.de).trainerFont(17, .bold).foregroundColor(JourneyVisual.primaryText)
                        let meaning = phrase.meaning(.current)
                        if !meaning.isEmpty { Text(meaning).trainerFont(15).foregroundColor(JourneyVisual.secondaryText) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    if let play { TrainerSpeakerButton(sentence: phrase.de, isPlaying: playing == phrase.de) { play(phrase.de) } }
                }
                .padding(.vertical, 13)
                if index < phrases.count - 1 { Divider().overlay(JourneyVisual.softBorder) }
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .padding(.vertical, 5)
        .trainerCard()
    }
}

/// Start at the bottom, tasks as the easier way in, and how many conversations are left.
struct TrainerStartButtons: View {
    @ObservedObject var launcher: TrainerLauncher
    @ObservedObject private var quotaStore = TrainerQuotaStore.shared
    let title: String
    var isActive = true
    let start: () -> Void
    var tasks: (() -> Void)?

    /// Nothing left this week or today. Then "start" would only lead to an explanation.
    private var isUsedUp: Bool { launcher.isSignedIn && quotaStore.availability == .open && (quotaStore.quota?.left ?? 1) <= 0 }

    var body: some View {
        VStack(spacing: 6) {
            if launcher.isSignedIn {
                TrainerQuotaLine().padding(.bottom, 4)
            } else if quotaStore.availability != .closed {
                Text("trainer.account.title".trainer + ". " + "trainer.account.text".trainer)
                    .trainerFont(14, .semibold).foregroundColor(JourneyVisual.secondaryText)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
            }
            // While conversations are not open, tasks are the main thing to do here.
            if quotaStore.availability == .closed, let tasks {
                Button(action: tasks) { TrainerButtonLabel(title: "trainer.quota.do_tasks".trainer, icon: "square.stack.3d.up.fill") }
                    .accessibilityIdentifier("trainer.brief.tasks")
                quiet(title, start).accessibilityIdentifier("trainer.brief.start")
            } else if isUsedUp {
                let canBuy = Sales.isOpen && quotaStore.quota?.isPlus == false
                if let tasks {
                    Button(action: tasks) { TrainerButtonLabel(title: "trainer.quota.do_tasks".trainer, icon: "square.stack.3d.up.fill") }
                        .accessibilityIdentifier("trainer.brief.tasks")
                    if canBuy { quiet("trainer.quota.see_plus".trainer) { launcher.showsPlus = true }.accessibilityIdentifier("trainer.brief.plus") }
                } else if canBuy {
                    Button { launcher.showsPlus = true } label: { TrainerButtonLabel(title: "trainer.quota.see_plus".trainer) }
                        .accessibilityIdentifier("trainer.brief.plus")
                }
            } else {
                Button(action: start) {
                    TrainerButtonLabel(title: title, icon: launcher.isChecking ? "ellipsis" : "mic.fill")
                }
                .disabled(!isActive || launcher.isChecking)
                .opacity(isActive ? 1 : 0.4)
                .accessibilityIdentifier("trainer.brief.start")
                if let tasks { quiet("trainer.brief.tasks_first".trainer, tasks).accessibilityIdentifier("trainer.brief.tasks") }
            }
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
        .modifier(TrainerBottomButtons())
    }

    private func quiet(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).trainerFont(16, .bold, most: 1.5).foregroundColor(JourneyVisual.primaryText).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
        }
    }
}

private struct TabBarHidden: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { if isOn { NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: true) } }
            .onDisappear { if isOn { NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: false) } }
    }
}

extension View {
    /// For pages that have their own buttons at the bottom.
    func hidesTabBar(_ isOn: Bool = true) -> some View { modifier(TabBarHidden(isOn: isOn)) }
}
