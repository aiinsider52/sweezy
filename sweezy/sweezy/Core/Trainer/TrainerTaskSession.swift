import Combine
import Foundation

/// One round of tasks. Every answer is kept at once, so leaving in the middle loses nothing.
@MainActor
final class TrainerTaskSession: ObservableObject, Identifiable {
    let id = UUID()
    let tasks: [TrainerTask]
    @Published private(set) var index = 0
    /// Result of the task on the screen. `nil` until it is answered.
    @Published private(set) var result: TrainerTask.Result?
    @Published private(set) var right = 0
    /// Answered right or wrong. An order that may also be possible counts for neither side.
    @Published private(set) var counted = 0
    @Published private(set) var isDone = false
    /// Right answers in a row. An order that may also be possible does not end it.
    @Published private(set) var streak = 0

    private let store: TrainerStore
    private var answered = 0

    init(tasks: [TrainerTask], store: TrainerStore) {
        self.tasks = tasks
        self.store = store
        isDone = tasks.isEmpty
    }

    /// Words that are due, the last conversation, then phrases of the scene.
    static func round(scene: TrainerScene, level: TrainerLevel, wordsOnly: Bool = false, canListen: Bool, store: TrainerStore,
                      content: TrainerContent = .shared, language: AppLanguage = .current) -> TrainerTaskSession {
        let phrases = content.phrases(scene, level)
        let builder = TrainerTaskBuilder(appLanguage: language, canListen: canListen, fillers: phrases.map(\.gap))
        var random = SystemRandomNumberGenerator()
        let known = store.progress.words
        // All known words are possible choices, but only the ones that are due are asked.
        let due = store.dueWords
        let tasks = builder.round(words: due, among: known, pending: wordsOnly ? [] : store.progress.pendingTasks, phrases: wordsOnly ? [] : phrases, using: &random)
        return TrainerTaskSession(tasks: tasks, store: store)
    }

    var task: TrainerTask? { tasks.indices.contains(index) ? tasks[index] : nil }

    func answer(_ result: TrainerTask.Result) {
        guard let task, self.result == nil else { return }
        self.result = result
        answered += 1
        if result != .possible { counted += 1 }
        if result == .right { right += 1 }
        if result != .possible { streak = result == .right ? streak + 1 : 0 }
        if let word = task.wordID {
            store.review(wordID: word, result == .right ? .right : result == .wrong ? .wrong : .open)
        } else {
            let others = store.progress.pendingTasks.filter { !($0.kind == task.kind && $0.german == task.german) }
            // The newest mistakes stand first in the next round.
            if result == .wrong { store.setPending([task] + others) } else if others.count != store.progress.pendingTasks.count { store.setPending(others) }
        }
    }

    /// After an answer the next task, before it the same without an answer.
    func next() {
        result = nil
        if index + 1 < tasks.count {
            index += 1
        } else {
            isDone = true
            // A round in which most tasks were skipped is no practice.
            if answered * 2 >= tasks.count { store.markPractised() }
        }
    }
}
