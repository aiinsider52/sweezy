import SwiftUI

/// Which job, which language, and off to the interview. Opened from the trainer without a vacancy and from a vacancy with it.
struct InterviewBriefView: View {
    /// The vacancy with everything the older written interview needs.
    struct Vacancy {
        let item: APIClient.JobItem
        let cvSummary: String
        let language: String
    }

    private let vacancy: Vacancy?
    @StateObject private var launcher = TrainerLauncher()
    @ObservedObject private var store = TrainerStore.shared
    @ObservedObject private var quotaStore = TrainerQuotaStore.shared
    @EnvironmentObject private var lockManager: AppLockManager
    @State private var level: TrainerLevel
    @State private var language: String
    @State private var title = ""
    @State private var cvSummary: String
    @State private var usesCV = true
    @State private var showsWritten = false
    @State private var speaker = TrainerDesk.speaker()
    @State private var playing: String?
    @FocusState private var isWriting: Bool

    private static let languages = ["de", "fr", "it", "en", "uk"]
    private static let jobs = ["sales", "care", "kitchen", "cleaning", "warehouse", "office"]

    init(level: TrainerLevel, vacancy: Vacancy? = nil) {
        self.vacancy = vacancy
        _level = State(initialValue: level)
        _language = State(initialValue: vacancy?.language ?? "de")
        _cvSummary = State(initialValue: vacancy?.cvSummary ?? "")
    }

    private var isClosed: Bool { quotaStore.availability == .closed }

    private var topic: TrainerTopic {
        TrainerTopic(scene: .interview, level: language == "de" ? level : .b1, language: language,
                     job: vacancy.map { TrainerJob($0.item) } ?? TrainerJob(title: title), cvSummary: usesCV ? cvSummary.trimmed.cutAtWord(1500) : "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("trainer.interview.title".trainer).trainerHeading(34).foregroundColor(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
                    Text("trainer.interview.text".trainer).trainerFont(17).foregroundColor(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                if let obstacle = launcher.obstacle {
                    TrainerObstacleCard(obstacle: obstacle, openTasks: openTasks) { launcher.showsPlus = true }
                } else if isClosed, vacancy == nil {
                    TrainerObstacleCard(obstacle: .notYet)
                }
                job
                languagePicker
                if language == "de" {
                    VStack(alignment: .leading, spacing: 12) {
                        TrainerSectionTitle(text: "trainer.level.title".trainer)
                        TrainerLevelPicker(level: $level)
                    }
                }
                if !cvSummary.trimmed.isEmpty {
                    Toggle(isOn: $usesCV) {
                        Text("trainer.interview.use_cv".trainer).trainerFont(16, .bold).foregroundColor(JourneyVisual.primaryText).fixedSize(horizontal: false, vertical: true)
                    }
                    .tint(JourneyVisual.accentStrong)
                    .padding(18)
                    .trainerCard()
                    .accessibilityIdentifier("trainer.interview.cv")
                }
                if language == "de" {
                    VStack(alignment: .leading, spacing: 12) {
                        TrainerSectionTitle(text: "trainer.brief.phrases".trainer)
                        TrainerPhrases(phrases: TrainerContent.shared.phrases(.interview, level), playing: playing, play: speaker.hasVoice(language: "de") ? play : nil)
                    }
                }
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { if !isWriting { buttons } }
        .trainerLauncher(launcher)
        // On top of the job pages there is no tab bar to hide.
        .hidesTabBar(vacancy == nil)
        .fullScreenCover(isPresented: $showsWritten) {
            if let vacancy { InterviewCoachView(job: vacancy.item, cvSummary: vacancy.cvSummary, preferredLanguage: vacancy.language) }
        }
        .onAppear {
            if vacancy == nil, cvSummary.isEmpty { cvSummary = CVDraft.saved(email: lockManager.userEmail)?.personal.summary ?? "" }
        }
        .onChange(of: level) { _, level in store.set(level: level) }
        .onDisappear { speaker.stop() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("trainer.interview")
    }

    // MARK: For which job?

    @ViewBuilder private var job: some View {
        if let vacancy {
            HStack(spacing: 14) {
                Image(systemName: "briefcase.fill").font(.system(size: 19, weight: .bold)).foregroundColor(.black)
                    .frame(width: 50, height: 50).background(JourneyVisual.lime, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("trainer.interview.vacancy".trainer).trainerFont(13, .bold).foregroundColor(PaperworkStyle.inkSecondary)
                    Text(vacancy.item.title).trainerFont(19, .heavy, most: 1.7).foregroundColor(.white)
                    if let company = vacancy.item.company, !company.isEmpty { Text(company).trainerFont(15, .semibold, most: 1.7).foregroundColor(PaperworkStyle.inkSecondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18)
            .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                TrainerSectionTitle(text: "trainer.interview.job".trainer)
                TextField("trainer.interview.job_placeholder".trainer, text: $title)
                    .trainerFont(18, .semibold, most: 1.7)
                    .foregroundColor(JourneyVisual.primaryText)
                    .focused($isWriting)
                    .submitLabel(.done)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 58)
                    .cvBox(isFocused: isWriting, cornerRadius: 18)
                    .accessibilityLabel("trainer.interview.job".trainer)
                    .accessibilityIdentifier("trainer.interview.job")
                FlowLayout(spacing: 8) {
                    ForEach(Self.jobs, id: \.self) { job in
                        let name = "trainer.interview.job.\(job)".trainer
                        capsule(name, isChosen: title == name) {
                            title = name
                            isWriting = false
                        }
                        .accessibilityIdentifier("trainer.interview.job.\(job)")
                    }
                }
            }
        }
    }

    private var languagePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            TrainerSectionTitle(text: "trainer.interview.language".trainer)
            FlowLayout(spacing: 8) {
                ForEach(Self.languages, id: \.self) { code in
                    capsule("trainer.language.\(code)".trainer, tag: code == (vacancy?.language ?? "de") ? "trainer.interview.recommended".trainer : nil, isChosen: language == code) { language = code }
                        .accessibilityIdentifier("trainer.interview.language.\(code)")
                }
            }
        }
    }

    private func capsule(_ title: String, tag: String? = nil, isChosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Text(title).trainerFont(16, .bold, most: 1.7)
                if let tag {
                    Text(tag).trainerFont(11, .heavy, most: 1.5).foregroundColor(.black)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(JourneyVisual.lime, in: Capsule())
                }
            }
            .foregroundColor(isChosen ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
            .padding(.leading, 17)
            .padding(.trailing, tag == nil ? 17 : 11)
            .frame(minHeight: 44)
            .background(isChosen ? JourneyVisual.primaryText : JourneyVisual.softSurface, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    // MARK: Start

    @ViewBuilder private var buttons: some View {
        if vacancy != nil, isClosed {
            // The spoken interview is not open yet, the written one is.
            VStack(spacing: 10) {
                Text("trainer.not_yet.written".trainer).trainerFont(15, .semibold).foregroundColor(JourneyVisual.secondaryText)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                Button { showsWritten = true } label: { TrainerButtonLabel(title: "trainer.interview.written".trainer, icon: "keyboard") }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                    .accessibilityIdentifier("trainer.interview.written")
            }
            .modifier(TrainerBottomButtons())
        } else {
            TrainerStartButtons(launcher: launcher, title: "trainer.interview.start".trainer, isActive: vacancy != nil || !title.trimmed.isEmpty, start: {
                speaker.stop()
                launcher.start(topic)
            }, tasks: language == "de" ? openTasks : nil)
        }
    }

    private func openTasks() {
        speaker.stop()
        launcher.openTasks(scene: .interview, level: level)
    }

    private func play(_ sentence: String) {
        speaker.stop()
        playing = sentence
        Task {
            await speaker.speak(sentence, language: "de", country: TrainerLauncher.country, pace: .level(level))
            if playing == sentence { playing = nil }
        }
    }
}

/// The interview for one vacancy, on top of the job pages. With the trainer switched off it is the written interview from before.
struct VacancyInterviewView: View {
    let vacancy: InterviewBriefView.Vacancy
    @EnvironmentObject private var lockManager: AppLockManager
    @Environment(\.dismiss) private var dismiss
    /// Looked at once: the page must not change under the person's fingers.
    @State private var isWrittenOnly = TrainerQuotaStore.shared.availability == .closed

    var body: some View {
        if isWrittenOnly {
            InterviewCoachView(job: vacancy.item, cvSummary: vacancy.cvSummary, preferredLanguage: vacancy.language)
        } else {
            NavigationStack {
                InterviewBriefView(level: .current(email: lockManager.userEmail), vacancy: vacancy)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("common.close".localized) { dismiss() } }
                    }
            }
        }
    }
}
