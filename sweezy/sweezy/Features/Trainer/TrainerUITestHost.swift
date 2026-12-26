#if DEBUG
import SwiftUI

/// Single pages of the trainer for UI tests and pictures (`UITESTS=1`, `--ui-test-trainer-<screen>`). Nothing leaves the phone.
struct TrainerUITestHost: View {
    enum Screen: String { case home, resume, new, scenes, brief, interview, vacancy, talk, tasks, words, last, stage, art }

    let screen: Screen
    @EnvironmentObject private var appContainer: AppContainer
    @State private var isReady = false

    static var requested: Screen? {
        let process = ProcessInfo.processInfo
        guard process.environment["UITESTS"] == "1" else { return nil }
        return process.arguments.first { $0.hasPrefix("--ui-test-trainer-") }.flatMap { Screen(rawValue: String($0.dropFirst("--ui-test-trainer-".count))) }
    }

    var body: some View {
        ZStack {
            JourneyVisual.pageBackground.ignoresSafeArea()
            if isReady { page }
        }
        .task {
            let store = TrainerStore.shared
            store.fill(with: screen == .new ? TrainerProgress() : TrainerSample.progress(store: store, isFinished: screen != .resume))
            UserDefaults.standard.set(ProcessInfo.processInfo.arguments.contains("--trainer-agreed"), forKey: AccountScopedStorage.namespaced("trainer.openai_consent"))
            isReady = true
        }
    }

    @ViewBuilder private var page: some View {
        switch screen {
        case .stage, .art: TrainerStageHost(scene: Self.scene, hasDrawnArt: screen == .art)
        case .vacancy: VacancyInterviewView(vacancy: .init(item: Self.job, cvSummary: "Drei Jahre Verkauf in Kyjiw, Kasse und Beratung.", language: "de"))
        case .tasks: TrainerTasksView(session: TrainerTaskSession(tasks: Self.tasks, store: .shared))
        default:
            NavigationStack {
                switch screen {
                case .scenes: TrainerScenesView(level: .a2)
                case .brief, .talk: TrainerBriefView(topic: TrainerTopic(scene: .doctor, level: .a2))
                case .interview: InterviewBriefView(level: .b1)
                case .words: TrainerWordsView()
                case .last: TrainerLastView()
                default: TrainerHomeView()
                }
            }
        }
    }

    /// `--trainer-scene-<name>`, otherwise the interview.
    private static var scene: TrainerScene {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--trainer-scene-") }
            .flatMap { TrainerScene(rawValue: String($0.dropFirst("--trainer-scene-".count))) } ?? .interview
    }

    /// One of each kind, always the same.
    private static var tasks: [TrainerTask] {
        [
            TrainerTask(kind: .quiz, prompt: TrainerSample.text(uk: "У мене вже три дні температура.", en: "I've had a fever for three days.", de: "Du sagst, wie lange du schon krank bist."),
                        german: "Ich habe seit drei Tagen Fieber.", answer: "Ich habe seit drei Tagen Fieber.",
                        options: ["Ich brauche einen Termin.", "Ich habe seit drei Tagen Fieber.", "Muss ich zu Hause bleiben?"])
        ] + TrainerSample.summary().tasks
    }

    static var job: APIClient.JobItem {
        let json = #"{"id":"sample","source":"sample","url":"https://www.sweezy.world","title":"Verkäuferin 80 %","company":"Bäckerei Sonnenhof","location":"Bern","description":"Verkauf und Beratung an der Theke."}"#
        return try! JSONDecoder().decode(APIClient.JobItem.self, from: Data(json.utf8))
    }
}

/// Opens the conversation of one scene at once.
private struct TrainerStageHost: View {
    let scene: TrainerScene
    let hasDrawnArt: Bool
    @StateObject private var launcher = TrainerLauncher()

    var body: some View {
        Color.clear
            .trainerLauncher(launcher)
            .task {
                if hasDrawnArt { TrainerDrawnArt.install(for: scene) }
                try? await Task.sleep(nanoseconds: 300_000_000)
                let job = scene == .interview ? TrainerJob(TrainerUITestHost.job) : nil
                launcher.start(TrainerTopic(scene: scene, level: .a2, job: job))
            }
    }
}
#endif
