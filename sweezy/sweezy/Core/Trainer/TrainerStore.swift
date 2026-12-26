import Combine
import Foundation

/// Level, practised days, words and the last conversation. Everything stays on this phone, encrypted while it is locked,
/// and separate for every account.
@MainActor
final class TrainerStore: ObservableObject {
    static let shared = TrainerStore()
    static let mostWords = 200
    static let mostPendingTasks = 20
    /// Days until a word comes back, by box.
    static let pauses = [1, 3, 7, 16, 35]

    @Published private(set) var progress = TrainerProgress()

    private let now: () -> Date
    private let calendar: Calendar
    private let scope: () -> String
    /// The file is there, but the phone was locked when the app wanted to read it. Writing now would erase it.
    private var isUnread = false
    private var scopeChange: AnyCancellable?

    init(now: @escaping () -> Date = Date.init, calendar: Calendar = .current, scope: @escaping () -> String = AccountScopedStorage.currentAccountKey) {
        self.now = now
        self.calendar = calendar
        self.scope = scope
        load()
        scopeChange = NotificationCenter.default.publisher(for: .accountScopeDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] note in
                MainActor.assumeIsolated {
                    self?.takeGuestProgress(from: note.userInfo?["oldScope"] as? String)
                    self?.load()
                }
            }
    }

    // MARK: Reading

    /// Whose progress this is. A conversation must not end up with the next person who signs in.
    var owner: String { scope() }
    var today: String { day(now()) }
    var dueWords: [TrainerWord] { progress.words.filter { !$0.isLearned && $0.due <= today } }

    func finishedCount(_ scene: TrainerScene, _ level: TrainerLevel) -> Int { progress.finished["\(scene.rawValue).\(level.rawValue)"] ?? 0 }

    /// The running conversation, if it can still go on.
    var resumable: SavedConversation? {
        guard let last = progress.last, last.canContinue(at: now()) else { return nil }
        return last
    }

    struct WeekDay: Identifiable, Equatable {
        let id: String
        let date: Date
        let isDone: Bool
        let isToday: Bool
    }

    /// Monday to Sunday.
    var week: [WeekDay] {
        let start = calendar.startOfDay(for: now())
        let sinceMonday = (calendar.component(.weekday, from: start) + 5) % 7
        return (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset - sinceMonday, to: start) else { return nil }
            let id = day(date)
            return WeekDay(id: id, date: date, isDone: progress.practisedDays.contains(id), isToday: id == today)
        }
    }

    // MARK: Changing

    func set(level: TrainerLevel) { change { $0.level = level } }
    func set(isVoiceOff: Bool) { change { $0.isVoiceOff = isVoiceOff } }
    func markVoiceHintSeen() { change { $0.hasSeenVoiceHint = true } }

    /// A finished conversation, a whole round of tasks or a solved word of the day.
    func markPractised() {
        guard !progress.practisedDays.contains(today) else { return }
        change { $0.practisedDays = Array(($0.practisedDays + [today]).suffix(60)) }
    }

    func save(_ conversation: SavedConversation) { change { $0.last = conversation } }

    func finish(_ conversation: SavedConversation) {
        let isNew = progress.last?.sessionID != conversation.sessionID || progress.last?.finishedAt == nil
        change { progress in
            progress.last = conversation
            guard isNew else { return }
            progress.finished["\(conversation.topic.scene.rawValue).\(conversation.topic.level.rawValue)", default: 0] += 1
        }
        markPractised()
    }

    func deleteLast() { change { $0.last = nil } }

    /// Words of a conversation come back tomorrow, words from the glossary can be repeated at once.
    func add(_ words: [TrainerWord], dueNow: Bool = false) {
        let due = dueNow ? today : day(after: 1)
        change { progress in
            for var word in words where !progress.words.contains(where: { $0.isSame(as: word) }) {
                word.box = 0
                word.due = due
                progress.words.append(word)
            }
            while progress.words.count > Self.mostWords {
                progress.words.remove(at: progress.words.firstIndex(where: \.isLearned) ?? 0)
            }
        }
    }

    func remove(_ word: TrainerWord) { change { $0.words.removeAll { $0.id == word.id || $0.isSame(as: word) } } }

    enum Answer { case right, wrong, open }

    /// Right moves a word up a box, wrong puts it back to the start. An open answer only moves the day.
    func review(wordID: UUID, _ answer: Answer) {
        change { progress in
            guard let index = progress.words.firstIndex(where: { $0.id == wordID }) else { return }
            switch answer {
            case .right: progress.words[index].box = min(progress.words[index].box + 1, TrainerWord.learnedBox)
            case .wrong: progress.words[index].box = 0
            case .open: break
            }
            let box = progress.words[index].box
            progress.words[index].due = day(after: answer == .right && box < Self.pauses.count ? Self.pauses[box] : 1)
        }
    }

    /// Tasks that went wrong come back in the next round.
    func setPending(_ tasks: [TrainerTask]) { change { $0.pendingTasks = Array(tasks.prefix(Self.mostPendingTasks)) } }

    // MARK: Parts

    #if DEBUG
    /// For UI tests and pictures.
    func fill(with sample: TrainerProgress) { progress = sample }
    #endif

    private func change(_ body: (inout TrainerProgress) -> Void) {
        if isUnread { load() }
        body(&progress)
        guard !isUnread, let data = try? JSONEncoder().encode(progress) else { return }
        try? ProtectedLocalStore.write(data, for: key(scope()))
    }

    private func key(_ scope: String) -> String { "acct.\(scope).trainer.v1" }

    private func load() {
        let key = key(scope())
        let data = ProtectedLocalStore.data(for: key)
        isUnread = data == nil && FileManager.default.fileExists(atPath: ProtectedLocalStore.fileURL(for: key).path)
        progress = data.flatMap { try? JSONDecoder().decode(TrainerProgress.self, from: $0) } ?? TrainerProgress()
    }

    /// Whoever practised as a guest and then signs in keeps level, days and words. An account with its own progress keeps that.
    private func takeGuestProgress(from oldScope: String?) {
        let newScope = scope()
        guard oldScope == "guest", newScope != "guest" else { return }
        let guest = ProtectedLocalStore.fileURL(for: key("guest")), own = ProtectedLocalStore.fileURL(for: key(newScope))
        guard !FileManager.default.fileExists(atPath: own.path) else { return }
        try? FileManager.default.moveItem(at: guest, to: own)
    }

    private func day(after days: Int) -> String { day(calendar.date(byAdding: .day, value: days, to: now()) ?? now()) }

    private func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "2026-12-27" as a date in this calendar.
    func date(of day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

extension TrainerWord {
    func isSame(as other: TrainerWord) -> Bool { language == other.language && german.spokenWords == other.german.spokenWords }

    init?(_ term: GlossaryTerm, language: AppLanguage = .current, today: String) {
        // In the German app the glossary has no German explanation.
        guard language != .de else { return nil }
        self.init(german: term.headword, meaning: term.translation(languageCode: language.rawValue), due: today)
    }
}
