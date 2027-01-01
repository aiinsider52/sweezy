import SwiftUI

/// All words from the conversations, the due ones first and the learned ones last.
struct TrainerWordsView: View {
    @ObservedObject private var store = TrainerStore.shared
    @ObservedObject private var vocabulary = VocabularyStore.shared
    @StateObject private var launcher = TrainerLauncher()
    @State private var speaker = TrainerDesk.speaker()

    private var words: [TrainerWord] {
        store.progress.words.enumerated()
            .sorted { ($0.element.isLearned ? 1 : 0, $0.element.due, -$0.offset) < ($1.element.isLearned ? 1 : 0, $1.element.due, -$1.offset) }
            .map(\.element)
    }

    /// Terms that were saved in the glossary and are not here yet.
    private var glossary: [TrainerWord] {
        vocabulary.savedTerms.compactMap { TrainerWord($0, today: store.today) }.filter { new in !store.progress.words.contains { $0.isSame(as: new) } }
    }

    var body: some View {
        List {
            Group {
                VStack(alignment: .leading, spacing: 18) {
                    Text("trainer.words.title".trainer).trainerHeading(32).foregroundColor(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
                    header
                    if !glossary.isEmpty {
                        Button {
                            withAnimation { store.add(glossary, dueNow: true) }
                        } label: {
                            TrainerButtonLabel(title: "trainer.glossary.add".trainer(glossary.count), icon: "plus", look: .plain)
                        }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                        .accessibilityIdentifier("trainer.words.glossary")
                    }
                    if !words.isEmpty { TrainerSectionTitle(text: "trainer.words.all".trainer).padding(.top, 8) }
                }
                .padding(.top, 8)
                .listRowSeparator(.hidden)
                ForEach(words) { word in
                    TrainerWordRow(word: word, next: next(word), play: speaker.hasVoice(language: word.language) ? { play($0, word.language) } : nil)
                        .swipeActions {
                            Button("trainer.words.delete".trainer, systemImage: "trash", role: .destructive) { store.remove(word) }
                        }
                        .listRowSeparatorTint(JourneyVisual.softBorder)
                }
                Color.clear.frame(height: 90).listRowSeparator(.hidden)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 0, leading: Editorial.pagePadding, bottom: 0, trailing: Editorial.pagePadding))
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(JourneyPageBackground(isCalm: true, hills: false))
        .navigationBarTitleDisplayMode(.inline)
        .trainerLauncher(launcher)
        .onDisappear { speaker.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.words")
    }

    @ViewBuilder private var header: some View {
        let due = store.dueWords.count
        if words.isEmpty {
            HStack(spacing: 14) {
                Text("trainer.words.empty".trainer).trainerFont(17, .semibold).foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PaperworkMascot(pose: .help, size: 110)
            }
        } else if due > 0 {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    Text(verbatim: "\(due)").trainerFont(56, .black, most: 1.3).foregroundColor(JourneyVisual.lime).accessibilityHidden(true)
                    Text("trainer.words.due".trainer(due)).trainerFont(18, .heavy, most: 1.6).foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button {
                    launcher.openTasks(scene: store.progress.last?.topic.scene ?? .doctor, level: store.progress.level ?? .a1, wordsOnly: true)
                } label: { TrainerButtonLabel(title: "trainer.words.start".trainer, icon: "arrow.triangle.2.circlepath") }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                    .accessibilityIdentifier("trainer.words.start")
            }
            .padding(20)
            .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        } else {
            Text("trainer.words.none".trainer).trainerFont(17, .semibold).foregroundColor(JourneyVisual.secondaryText)
        }
    }

    private func next(_ word: TrainerWord) -> String? {
        guard !word.isLearned, word.due > store.today, let date = store.date(of: word.due) else { return nil }
        return "trainer.words.next".trainer(date.formatted(.dateTime.day().month(.wide).locale(AppLanguage.current.locale)))
    }

    private func play(_ text: String, _ language: String) {
        speaker.stop()
        Task { await speaker.speak(text, language: language, country: TrainerLauncher.country, pace: .level(store.progress.level ?? .a2)) }
    }
}

/// The last conversation, as it lies on this phone.
struct TrainerLastView: View {
    @ObservedObject private var store = TrainerStore.shared
    @StateObject private var launcher = TrainerLauncher()
    @State private var speaker = TrainerDesk.speaker()
    @State private var asksToDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            if let last = store.progress.last {
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(last.topic.job?.title ?? last.topic.scene.title(country: TrainerLauncher.country)).trainerHeading(32).foregroundColor(JourneyVisual.primaryText)
                            .accessibilityAddTraits(.isHeader)
                        Text(last.startedAt.formatted(.dateTime.day().month(.wide).hour().minute().locale(AppLanguage.current.locale)))
                            .trainerFont(16, .semibold).foregroundColor(JourneyVisual.secondaryText)
                    }
                    if last.canContinue(at: Date()) {
                        Button { launcher.resume(last) } label: { TrainerButtonLabel(title: "trainer.resume".trainer, icon: "mic.fill") }
                            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                    }
                    if let obstacle = launcher.obstacle { TrainerObstacleCard(obstacle: obstacle, openPlus: { launcher.showsPlus = true }) }
                    TrainerSummaryBody(saved: last, play: speaker.hasVoice(language: last.topic.language) ? { play($0, last) } : nil)
                    VStack(alignment: .leading, spacing: 12) {
                        TrainerSectionTitle(text: "trainer.summary.transcript".trainer)
                        ForEach(last.messages) { line($0) }
                    }
                    Button { asksToDelete = true } label: {
                        TrainerButtonLabel(title: "trainer.last.delete".trainer, icon: "trash", look: .plain)
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                    .accessibilityIdentifier("trainer.last.delete")
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 8)
                .padding(.bottom, 120)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
        }
        .background(JourneyPageBackground(isCalm: true, hills: false))
        .navigationBarTitleDisplayMode(.inline)
        .trainerLauncher(launcher)
        .confirmationDialog("trainer.last.delete".trainer, isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("trainer.words.delete".trainer, role: .destructive) {
                store.deleteLast()
                dismiss()
            }
            Button("common.cancel".localized, role: .cancel) {}
        }
        .onDisappear { speaker.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.last")
    }

    private func line(_ message: TrainerMessage) -> some View {
        let isPartner = message.role == .partner
        return Text(message.text)
            .trainerFont(16, .semibold)
            .foregroundColor(isPartner ? JourneyVisual.primaryText : .black)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 15)
            .padding(.vertical, 11)
            .background(isPartner ? JourneyVisual.softSurface : JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .frame(maxWidth: .infinity, alignment: isPartner ? .leading : .trailing)
            .padding(isPartner ? .trailing : .leading, 40)
            .accessibilityLabel((isPartner ? "trainer.talk.partner" : "trainer.talk.you").trainer + ": " + message.text)
    }

    private func play(_ text: String, _ last: SavedConversation) {
        speaker.stop()
        Task { await speaker.speak(text, language: last.topic.language, country: TrainerLauncher.country, pace: .level(last.topic.level)) }
    }
}
