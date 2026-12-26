import SwiftUI

/// The first page of the trainer: talk, train for an interview, or do something short.
struct TrainerHomeView: View {
    private enum Page: String, Identifiable {
        case scenes, interview, words, game, last, glossary, office
        var id: String { rawValue }
    }

    @ObservedObject private var store = TrainerStore.shared
    @ObservedObject private var quotaStore = TrainerQuotaStore.shared
    @StateObject private var game = DailyGermanGameService()
    @StateObject private var launcher = TrainerLauncher()
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @Environment(\.horizontalSizeClass) private var width
    @State private var page: Page?

    private var level: TrainerLevel { .current(email: lockManager.userEmail) }
    private var isClosed: Bool { quotaStore.availability == .closed }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("trainer.title".trainer).trainerHeading(34).foregroundColor(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
                    Text((isClosed ? "trainer.home.text_tasks" : "trainer.subtitle").trainer)
                        .trainerFont(17).foregroundColor(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 4)
                if let saved = store.resumable, !isClosed { resume(saved) }
                if let obstacle = launcher.obstacle {
                    TrainerObstacleCard(obstacle: obstacle, openTasks: openTasks) { launcher.showsPlus = true }
                }
                doors
                TrainerWeek(days: store.week)
                practice
                more
                TrainerQuotaLine().frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 128)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $page) { destination($0) }
        .trainerLauncher(launcher)
        .onAppear {
            game.refreshIfNeeded()
            appContainer.telemetry.info("trainer_opened", source: "trainer")
        }
        .onChange(of: game.isSolved) { _, isSolved in if isSolved { store.markPractised() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.home")
    }

    // MARK: Conversations

    private var doors: some View {
        let layout = width == .regular ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 14))
        return layout {
            door("story-language", "trainer.tool.speak.title".trainer, "trainer.door.speak.text".trainer, .scenes).paperworkRises(0)
            door("story-jobs", "trainer.tool.interview.title".trainer, "trainer.door.interview.text".trainer, .interview).paperworkRises(1)
        }
    }

    private func door(_ picture: String, _ title: String, _ text: String, _ target: Page) -> some View {
        Button { page = target } label: {
            TrainerPhotoCard(picture: picture) {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).trainerFont(25, .black, most: 1.4).foregroundColor(.white)
                        Text(text).trainerFont(15, .semibold, most: 1.6).foregroundColor(.white.opacity(0.88))
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: target == .scenes ? "mic.fill" : "arrow.right")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: 50, height: 50)
                        .background(JourneyVisual.lime, in: Circle())
                }
                .padding(18)
                .padding(.top, 70)
            }
            .frame(minHeight: 196)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(title + ". " + text)
        .accessibilityIdentifier("trainer.door.\(target.rawValue)")
    }

    private func resume(_ saved: SavedConversation) -> some View {
        Button { launcher.resume(saved) } label: {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("trainer.resume".trainer).trainerFont(18, .heavy, most: 1.6).foregroundColor(.white)
                    Text((saved.topic.job?.title ?? saved.topic.scene.title(country: TrainerLauncher.country)) + " · " +
                         "trainer.resume.answers".trainer(saved.answers.count, SavedConversation.answersTotal))
                        .trainerFont(14, .semibold, most: 1.6).foregroundColor(PaperworkStyle.inkSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "mic.fill").font(.system(size: 18, weight: .bold)).foregroundColor(.black)
                    .frame(width: 48, height: 48).background(JourneyVisual.lime, in: Circle())
            }
            .padding(18)
            .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
        .accessibilityIdentifier("trainer.resume")
    }

    // MARK: Short things

    private var practice: some View {
        VStack(spacing: 0) {
            let due = store.dueWords.count
            row(.words, "text.book.closed.fill", "trainer.words.title".trainer,
                due > 0 ? "trainer.words.due".trainer(due) : store.progress.words.isEmpty ? "trainer.words.empty".trainer : "trainer.words.none".trainer, badge: due)
            divider
            Button(action: openTasks) { TrainerRow(icon: "square.stack.3d.up.fill", title: "trainer.tasks.title".trainer, text: "trainer.tasks.text".trainer) }
                .buttonStyle(CardPressStyle())
                .accessibilityIdentifier("trainer.row.tasks")
            divider
            row(.game, game.isSolved ? "checkmark.seal.fill" : "square.grid.3x3.fill", "trainer.game.title".trainer, "trainer.game.text".trainer)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .trainerCard()
    }

    private var more: some View {
        VStack(spacing: 0) {
            row(.office, "building.columns.fill", "trainer.office_phrases".trainer, "trainer.office_phrases.text".trainer)
            divider
            row(.glossary, "character.book.closed.fill", "trainer.glossary".trainer, "trainer.glossary.text".trainer)
            if let last = store.progress.last, store.resumable == nil {
                divider
                row(.last, "clock.arrow.circlepath", "trainer.last.title".trainer, last.topic.job?.title ?? last.topic.scene.title(country: TrainerLauncher.country))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 5)
        .trainerCard()
    }

    private var divider: some View { Divider().overlay(JourneyVisual.softBorder).padding(.leading, 58) }

    private func row(_ target: Page, _ icon: String, _ title: String, _ text: String, badge: Int? = nil) -> some View {
        Button { page = target } label: { TrainerRow(icon: icon, title: title, text: text, badge: badge) }
            .buttonStyle(CardPressStyle())
            .accessibilityIdentifier("trainer.row.\(target.rawValue)")
    }

    private func openTasks() {
        launcher.openTasks(scene: store.progress.last?.topic.scene ?? TrainerScene.everyday.randomElement() ?? .doctor, level: level)
    }

    @ViewBuilder private func destination(_ page: Page) -> some View {
        Group {
            switch page {
            case .scenes: TrainerScenesView(level: level)
            case .interview: InterviewBriefView(level: level)
            case .words: TrainerWordsView()
            case .game: DailyGermanGameView(service: game)
            case .last: TrainerLastView()
            case .glossary: GlossaryView()
            case .office: OfficeVisitView(country: TrainerLauncher.country)
            }
        }
        .environmentObject(appContainer)
        .environmentObject(lockManager)
        .environmentObject(sessionManager)
        .interactiveSwipeBackEnabled { self.page = nil }
    }
}
