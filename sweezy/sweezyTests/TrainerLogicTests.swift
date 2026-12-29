import Combine
import Foundation
import Testing
@testable import sweezy

// MARK: Tools

/// Time that only moves when a test says so.
@MainActor
private final class ManualClock {
    private(set) var time = Date(timeIntervalSince1970: 1_798_386_400)
    private var sleepers: [UUID: (wake: Date, continuation: CheckedContinuation<Void, Error>)] = [:]

    var clock: TrainerClock {
        TrainerClock(now: { MainActor.assumeIsolated { self.time } }, sleep: { try await self.sleep($0) })
    }

    private func sleep(_ seconds: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { return continuation.resume(throwing: CancellationError()) }
                sleepers[id] = (time.addingTimeInterval(seconds), continuation)
            }
        } onCancel: {
            Task { @MainActor in self.sleepers.removeValue(forKey: id)?.continuation.resume(throwing: CancellationError()) }
        }
    }

    func advance(_ seconds: TimeInterval) async {
        let end = time.addingTimeInterval(seconds)
        await settle()
        while let next = sleepers.min(by: { $0.value.wake < $1.value.wake }), next.value.wake <= end {
            time = next.value.wake
            sleepers.removeValue(forKey: next.key)?.continuation.resume()
            await settle()
        }
        time = end
        await settle()
    }
}

/// Lets everything run that can run now.
@MainActor
private func settle() async {
    for _ in 0..<6 {
        for _ in 0..<10 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 500_000)
    }
}

@MainActor
private final class ScriptedServer: TrainerServing {
    var turns: [Result<TrainerTurn, TrainerError>] = []
    var summaryAnswer: Result<TrainerSummary, TrainerError> = .success(TrainerSummary())
    /// Never answers, until the request is cancelled.
    var hangs = false
    private(set) var asked: [SavedConversation] = []
    private(set) var summarised: [SavedConversation] = []
    private(set) var cancelled = 0

    /// Switched off on the server.
    var isClosed = false

    func quota() async throws -> TrainerQuota {
        if isClosed { throw TrainerError.unavailable }
        return TrainerQuota(isPlus: false, limit: 2, left: 2, plusDaily: 3, resetsAt: nil)
    }

    func turn(_ conversation: SavedConversation) async throws -> TrainerTurn {
        asked.append(conversation)
        if hangs { try await hang() }
        return turns.isEmpty ? TrainerTurn(reply: "Gut. Und weiter?") : try turns.removeFirst().get()
    }

    func summary(_ conversation: SavedConversation) async throws -> TrainerSummary {
        summarised.append(conversation)
        if hangs { try await hang() }
        return try summaryAnswer.get()
    }

    private func hang() async throws {
        do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { cancelled += 1; throw error }
    }
}

private struct FixedRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64 = 7) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 29)
    }
}

/// An account of its own for every test, removed afterwards.
@MainActor
final class Account {
    var name = "trainer-test-\(UUID().uuidString)"
    private var used: Set<String> = []

    func store(now: @escaping () -> Date = { Date(timeIntervalSince1970: 1_798_386_400) }) -> TrainerStore {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        return TrainerStore(now: now, calendar: calendar, scope: { [self] in
            MainActor.assumeIsolated { used.insert(name); return name }
        })
    }

    func clean() { for name in used { ProtectedLocalStore.remove("acct.\(name).trainer.v1") } }
}

private func word(_ german: String, language: String = "de", example: String = "") -> TrainerWord {
    TrainerWord(language: language, german: german, meaning: "meaning of \(german)", example: example, due: "")
}

// MARK: Store

@MainActor
@Suite(.serialized)
struct TrainerStoreTests {
    /// 2026-12-27, a Sunday.
    private let start = Date(timeIntervalSince1970: 1_798_386_400)

    @Test func wordsComeBackAfterOneThreeSevenSixteenAndThirtyFiveDays() throws {
        let account = Account()
        defer { account.clean() }
        var time = start
        let store = account.store { time }
        store.add([word("der Termin")])
        #expect(store.dueWords.isEmpty)

        var days: [Int] = []
        for _ in 0..<5 {
            var waited = 0
            while store.dueWords.isEmpty, waited < 60 { time.addTimeInterval(86_400); waited += 1 }
            days.append(waited)
            let due = try #require(store.dueWords.first)
            store.review(wordID: due.id, .right)
        }
        #expect(days == [1, 3, 7, 16, 35])
        #expect(store.progress.words.first?.isLearned == true)
        time.addTimeInterval(400 * 86_400)
        #expect(store.dueWords.isEmpty)
    }

    @Test func aWrongAnswerStartsAgainTomorrow() throws {
        let account = Account()
        defer { account.clean() }
        let store = account.store()
        store.add([word("die Kaution")], dueNow: true)
        let id = try #require(store.dueWords.first).id
        store.review(wordID: id, .right)
        store.review(wordID: id, .right)
        #expect(store.progress.words[0].box == 2)
        store.review(wordID: id, .wrong)
        #expect(store.progress.words[0].box == 0)
        #expect(store.progress.words[0].due == "2026-12-28")
        // An order that nobody has written down is neither right nor wrong.
        store.review(wordID: id, .right)
        store.review(wordID: id, .open)
        #expect(store.progress.words[0].box == 1 && store.progress.words[0].due == "2026-12-28")
    }

    @Test func atMostTwoHundredWordsAndTheLearnedOnesGoFirst() throws {
        let account = Account()
        defer { account.clean() }
        let store = account.store()
        store.add((0..<200).map { word("Wort\($0)") }, dueNow: true)
        let learned = store.progress.words[50]
        for _ in 0..<5 { store.review(wordID: learned.id, .right) }
        store.add([word("neu")])
        #expect(store.progress.words.count == 200)
        #expect(!store.progress.words.contains { $0.id == learned.id })
        #expect(store.progress.words.first?.german == "Wort0")
        store.add([word("neu zwei")])
        #expect(store.progress.words.first?.german == "Wort1")
    }

    @Test func theSameWordIsKeptOnceAndLanguagesAreSeparate() {
        let account = Account()
        defer { account.clean() }
        let store = account.store()
        store.add([word("die Adresse"), word("Die Adresse."), word("adresse", language: "fr"), word("l'adresse", language: "fr")])
        #expect(store.progress.words.count == 3)
    }

    @Test func everyAccountHasItsOwnProgress() async {
        let account = Account()
        defer { account.clean() }
        let store = account.store()
        store.set(level: .b1)
        store.markPractised()
        let first = account.name
        account.name = "trainer-test-\(UUID().uuidString)"
        NotificationCenter.default.post(name: .accountScopeDidChange, object: nil, userInfo: ["oldScope": first, "newScope": account.name])
        await settle()
        #expect(store.progress == TrainerProgress())
        account.name = first
        // "Delete the data on this phone" sends the notification without names.
        NotificationCenter.default.post(name: .accountScopeDidChange, object: nil)
        await settle()
        #expect(store.progress.level == .b1)
    }

    @Test func aGuestWhoSignsInKeepsTheProgress() async throws {
        let account = Account()
        let guestFile = ProtectedLocalStore.data(for: "acct.guest.trainer.v1")
        // Somebody, or a UI test, may have practised as a guest on this simulator.
        ProtectedLocalStore.remove("acct.guest.trainer.v1")
        defer {
            account.clean()
            if let guestFile { try? ProtectedLocalStore.write(guestFile, for: "acct.guest.trainer.v1") }
        }
        let signedIn = account.name
        account.name = "guest"
        let store = account.store()
        store.set(level: .a2)
        store.markPractised()

        account.name = signedIn
        NotificationCenter.default.post(name: .accountScopeDidChange, object: nil, userInfo: ["oldScope": "guest", "newScope": signedIn])
        await settle()
        #expect(store.progress.level == .a2 && store.progress.practisedDays == ["2026-12-27"])
        #expect(ProtectedLocalStore.data(for: "acct.guest.trainer.v1") == nil)

        // Next time the account has its own progress, and the guest's does not replace it.
        account.name = "guest"
        NotificationCenter.default.post(name: .accountScopeDidChange, object: nil, userInfo: ["oldScope": signedIn, "newScope": "guest"])
        await settle()
        store.set(level: .b2)
        account.name = signedIn
        NotificationCenter.default.post(name: .accountScopeDidChange, object: nil, userInfo: ["oldScope": "guest", "newScope": signedIn])
        await settle()
        #expect(store.progress.level == .a2)
    }

    @Test func progressSurvivesARestartAndABrokenField() throws {
        let account = Account()
        defer { account.clean() }
        let store = account.store()
        store.set(level: .b2)
        store.add([word("der Lohn")])
        #expect(account.store().progress == store.progress)

        let file = "acct.\(account.name).trainer.v1"
        let written = try #require(ProtectedLocalStore.data(for: file))
        var json = try #require(JSONSerialization.jsonObject(with: written) as? [String: Any])
        json["last"] = ["unknown": true]
        try ProtectedLocalStore.write(JSONSerialization.data(withJSONObject: json), for: file)
        let again = account.store()
        #expect(again.progress.level == .b2 && again.progress.words.count == 1 && again.progress.last == nil)
    }

    @Test func theWeekBeginsOnMonday() {
        let account = Account()
        defer { account.clean() }
        let store = account.store()
        store.markPractised()
        store.markPractised()
        #expect(store.week.map(\.id).first == "2026-12-21" && store.week.map(\.id).last == "2026-12-27")
        #expect(store.week.filter(\.isDone).count == 1 && store.week.last?.isToday == true)
        #expect(store.progress.practisedDays.count == 1)
    }
}

// MARK: Tasks

struct TrainerTaskTests {
    private let phrases = TrainerContent.shared.phrases(.shop, .a2)

    @Test func aNewPersonGetsEightDifferentTasksFromTheScene() {
        for seed in 1...30 {
            var random = FixedRandom(UInt64(seed))
            let tasks = TrainerTaskBuilder(appLanguage: .uk).round(words: [], pending: [], phrases: phrases, using: &random)
            #expect(tasks.count == 8)
            #expect(Set(tasks.map { "\($0.kind)\($0.german)" }).count == 8)
            #expect(Set(tasks.map(\.kind)).count == 4)
            for task in tasks { check(task) }
        }
    }

    private func check(_ task: TrainerTask) {
        switch task.kind {
        case .quiz, .gap:
            #expect(Set(task.options).count == 3 && task.options.contains(task.answer), "\(task)")
        case .order:
            #expect(task.options.sorted() == task.answer.orderTiles.sorted() && task.check(order: task.options) != .right, "\(task)")
            #expect(task.check(order: task.answer.orderTiles) == .right)
        case .speak:
            #expect(task.options.isEmpty)
        }
        if task.kind != .speak { #expect(!task.prompt.isEmpty) }
    }

    @MainActor @Test func aRoundKeepsMistakesAndCountsOnlyClearAnswers() {
        let account = Account()
        defer { account.clean() }
        let store = account.store()
        let tasks = ["Eins.", "Zwei.", "Drei."].map { TrainerTask(kind: .order, prompt: "x", german: $0, answer: $0) }
        let round = TrainerTaskSession(tasks: tasks, store: store)
        round.answer(.wrong)
        // The second tap on the same task changes nothing.
        round.answer(.right)
        #expect(round.result == .wrong && round.right == 0 && round.counted == 1)
        #expect(store.progress.pendingTasks.map(\.german) == ["Eins."])
        round.next()
        round.answer(.possible)
        #expect(round.counted == 1)
        round.next()
        round.answer(.right)
        round.next()
        #expect(round.isDone && round.right == 1 && round.counted == 2 && store.progress.practisedDays.count == 1)

        // A mistake is over once the task is right.
        let again = TrainerTaskSession(tasks: [tasks[0]], store: store)
        again.answer(.right)
        #expect(store.progress.pendingTasks.isEmpty)
    }

    @MainActor @Test func skippingEverythingIsNoPractice() {
        let account = Account()
        defer { account.clean() }
        let store = account.store()
        let round = TrainerTaskSession(tasks: [TrainerTask(kind: .speak, german: "Eins.", answer: "Eins."), TrainerTask(kind: .speak, german: "Zwei.", answer: "Zwei.")], store: store)
        round.next()
        round.next()
        #expect(round.isDone && store.progress.practisedDays.isEmpty)
    }

    @Test func theFirstLevelComesFromTheCV() {
        var cv = CVResume()
        #expect(TrainerLevel(cv: nil) == nil && TrainerLevel(cv: cv) == nil)
        cv.languages = [CVLanguage(name: "English", level: "C1"), CVLanguage(name: "Deutsch", level: "B1")]
        #expect(TrainerLevel(cv: cv) == .b1)
        cv.languages = [CVLanguage(name: "Deutsch", level: "C1")]
        #expect(TrainerLevel(cv: cv) == .b2)
    }

    @Test func theGermanAppHasNoQuizAndShowsASituation() {
        for seed in 1...20 {
            var random = FixedRandom(UInt64(seed))
            let tasks = TrainerTaskBuilder(appLanguage: .de).round(words: [], pending: [], phrases: phrases, using: &random)
            #expect(tasks.count == 8 && !tasks.contains { $0.kind == .quiz })
            for task in tasks where task.kind != .speak { #expect(phrases.first { $0.de == task.german }?.situation == task.prompt) }
        }
    }

    @Test func withoutAMicrophoneNothingHasToBeSaid() {
        var random = FixedRandom()
        let pending = [TrainerTask(kind: .speak, german: "Guten Tag.", answer: "Guten Tag.")]
        for language in [AppLanguage.uk, .de] {
            let tasks = TrainerTaskBuilder(appLanguage: language, canListen: false).round(words: [], pending: pending, phrases: phrases, using: &random)
            #expect(tasks.count == 8 && !tasks.contains { $0.kind == .speak })
        }
    }

    /// "Gibt es das auch ___?" also fits "kleiner" and "eng".
    @Test func wordsThatWouldFitTooAreNotOffered() {
        for seed in 1...60 {
            var random = FixedRandom(UInt64(seed))
            let tasks = TrainerTaskBuilder(appLanguage: .de).round(words: [], pending: [], phrases: phrases, using: &random)
            for task in tasks where task.kind == .gap && task.answer == "günstiger" {
                #expect(!task.options.contains("kleiner") && !task.options.contains("eng"))
            }
        }
    }

    @Test func dueWordsComeFirstThenTheLastConversation() {
        var words = ["der Termin", "die Kaution", "das Formular", "die Frist"].map { word($0, example: "Hier steht: \($0) ist wichtig.") }
        words[3].box = TrainerWord.learnedBox
        let pending = [TrainerTask(kind: .gap, prompt: "I need help.", german: "Ich brauche Hilfe.", answer: "Hilfe", options: ["Hilfe", "Zeit", "Geld"])]
        var random = FixedRandom()
        let tasks = TrainerTaskBuilder(appLanguage: .en).round(words: words, pending: pending, phrases: phrases, using: &random)
        #expect(tasks.count == 8)
        #expect(tasks.prefix(3).map(\.wordID) == words.prefix(3).map { $0.id })
        #expect(tasks[3].german == "Ich brauche Hilfe.")
        #expect(tasks.dropFirst(4).allSatisfy { $0.wordID == nil })
        for task in tasks { check(task) }
    }

    /// A French word must not come back with a German voice, and German words are no choice for it.
    @Test func tasksKeepTheLanguageOfTheWord() {
        let words = [word("le salaire", language: "fr", example: "Le salaire est bon."), word("l'horaire", language: "fr", example: "L'horaire me convient."),
                     word("une équipe", language: "fr", example: "J'aime une équipe calme."), word("der Lohn", example: "Der Lohn ist gut.")]
        for seed in 1...20 {
            var random = FixedRandom(UInt64(seed))
            let tasks = TrainerTaskBuilder(appLanguage: .uk, fillers: ["Termin", "Ausweis"]).round(words: words, pending: [], phrases: [], using: &random)
            #expect(tasks.count == 4 && tasks.map(\.language) == ["fr", "fr", "fr", "de"])
            for task in tasks.prefix(3) { #expect(!task.options.contains { ["der Lohn", "Lohn", "Termin", "Ausweis"].contains($0) }) }
        }
    }

    @Test func anUnknownOrderIsNotWrong() {
        let task = TrainerTask(kind: .order, german: "Ich komme um vier Uhr.", answer: "Ich komme um vier Uhr.", accepted: ["Um vier Uhr komme ich"])
        #expect(task.check(order: ["Um", "vier", "Uhr", "komme", "Ich"]) == .right)
        #expect(task.check(order: ["komme", "Ich", "um", "vier", "Uhr"]) == .possible)
        #expect(task.check(order: ["Ich", "komme"]) == .wrong)
        #expect(task.endMark == ".")
    }

    @Test func theGapIsAWholeWord() {
        let task = TrainerTask(kind: .gap, german: "Im Bad ist Schimmel an der Wand.", answer: "an")
        #expect(task.gapParts.before == "Im Bad ist Schimmel " && task.gapParts.after == " der Wand.")
        #expect("Ich bin im Team, im Team.".range(ofOnlyWord: "Team") == nil)
        #expect("Können wir das?".range(ofOnlyWord: "wir") != nil)
    }
}

// MARK: Server

struct TrainerAPITests {
    private func json(_ text: String) -> Data { Data(text.utf8) }

    @Test func errorsAreUnderstood() {
        let monday = ISO8601DateFormatter().date(from: "2026-12-28T00:00:00+01:00")
        #expect(TrainerAPI.error(status: 402, data: json(#"{"detail":{"code":"plus_required","feature":"trainer","free_limit":2,"resets_at":"2026-12-28T00:00:00+01:00"}}"#)) == .plusRequired(resetsAt: monday))
        #expect(TrainerAPI.error(status: 429, data: json(#"{"detail":{"code":"trainer_daily_limit","limit":3,"resets_at":"2026-12-28T00:00:00+01:00"}}"#)) == .dayUsedUp(resetsAt: monday))
        #expect(TrainerAPI.error(status: 409, data: json(#"{"detail":{"code":"trainer_session_closed"}}"#)) == .closed)
        #expect(TrainerAPI.error(status: 503, data: json(#"{"detail":{"code":"ai_unavailable"}}"#)) == .unavailable)
        #expect(TrainerAPI.error(status: 404, data: json(#"{"detail":"Not Found"}"#)) == .unavailable)
        #expect(TrainerAPI.error(status: 502, data: json(#"{"detail":{"code":"ai_failed"}}"#)) == .failed)
        // Too many requests from one address, a deploy or a wrong request are no reason to show a price.
        #expect(TrainerAPI.error(status: 429, data: json(#"{"error":"Rate limit exceeded: 30 per 1 minute"}"#)) == .failed)
        #expect(TrainerAPI.error(status: 503, data: json("<html>")) == .failed)
        #expect(TrainerAPI.error(status: 422, data: json(#"{"detail":[{"loc":["body"]}]}"#)) == .failed)
        #expect(TrainerAPI.error(URLError(.notConnectedToInternet)) == .offline)
        #expect(TrainerAPI.error(URLError(.timedOut)) == .failed)
        #expect(TrainerAPI.error(URLError(.cancelled)) == .failed)
    }

    private let quota = #""quota":{"is_plus":false,"period":"week","limit":2,"used":1,"left":1,"resets_at":"2026-12-28T00:00:00+01:00","plus_daily":3}"#

    @Test func anAnswerIsRead() throws {
        let turn = try TrainerAPI.turn(from: json(#"{"reply":"Seit wann?","reply_translation":"Відколи?","correction":{"better":"Ich habe Fieber.","why":"Так краще.","kind":"grammar"},"tip":null,"hints":["Seit gestern."],"notice":"emergency","done":false,"turn":1,"turns_total":10,\#(quota)}"#))
        #expect(turn.correction?.better == "Ich habe Fieber." && turn.notice == .emergency && turn.hints == ["Seit gestern."] && !turn.isDone)
        #expect(turn.quota?.left == 1 && turn.quota?.resetsAt != nil)
        let last = try TrainerAPI.turn(from: json(#"{"reply":"Auf Wiedersehen.","reply_translation":"","correction":null,"tip":"Gut.","hints":[],"notice":"something new","done":true,"turn":10,"turns_total":10,\#(quota)}"#))
        #expect(last.isDone && last.correction == nil && last.notice == .none && last.tip == "Gut.")
    }

    @Test func aSummaryIsRead() throws {
        let summary = try TrainerAPI.summary(from: json(#"{"went_well":["Gut"],"practise":[{"title":"T","example":"E","why":"W"}],"words":[{"language":"fr","german":"le salaire","meaning":"зарплата","example":"Le salaire est bon."}],"tasks":[{"kind":"order","language":"de","prompt":"P","german":"Ich komme heute.","answer":"Ich komme heute.","options":[],"accepted":["Heute komme ich."]},{"kind":"song","language":"de","prompt":"","german":"","answer":"","options":[],"accepted":[]}],"interview_score":72}"#))
        #expect(summary.words.first?.language == "fr" && summary.tasks.count == 1 && summary.tasks[0].accepted == ["Heute komme ich."] && summary.interviewScore == 72)
    }

    /// The limits of `backend/app/schemas/trainer.py`.
    @Test func whatIsSentFitsTheServer() throws {
        let long = String(repeating: "Verantwortung übernehmen ", count: 500)
        var saved = SavedConversation(topic: TrainerTopic(scene: .interview, level: .b1, job: TrainerJob(title: long, company: long, description: long), cvSummary: long), startedAt: Date())
        saved.messages = [TrainerMessage(role: .partner, text: long), TrainerMessage(role: .learner, text: long, uncertain: (0..<300).map { "Wort\($0)" })]
        let request = TrainerAPI.Request(saved, language: .uk, country: "CH")
        #expect(request.history[0].content.count <= 600 && request.history[0].content.count > 550)
        #expect(request.history[1].content.count <= 1200 && request.history[1].content.hasSuffix("n"))
        #expect(request.uncertain.count == 200)
        #expect(request.cv_summary.count <= 1500)
        let job = try #require(request.job)
        #expect(job.title.count <= 300 && (job.company ?? "").count <= 250 && job.description.count <= 8000 && job.description.count > 7900)
        let encoded = try JSONEncoder().encode(request)
        let body = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(Set(body.keys) == ["session_id", "scene", "level", "spoken_language", "language", "country", "history", "uncertain", "job", "cv_summary"])
    }

    @Test func onlyTheInterviewHasAJob() {
        let saved = SavedConversation(topic: TrainerTopic(scene: .doctor, level: .a1, job: TrainerJob(title: "Koch"), cvSummary: "CV"), startedAt: Date())
        let request = TrainerAPI.Request(saved, language: .uk, country: "CH")
        #expect(request.job == nil && request.cv_summary.isEmpty)
    }

    @Test func doubtsOfTheLastAnswerForATurnAndOfAllForTheSummary() {
        var saved = SavedConversation(topic: TrainerTopic(scene: .doctor, level: .a1), startedAt: Date())
        saved.messages = [TrainerMessage(role: .partner, text: "A"), TrainerMessage(role: .learner, text: "B", isAnswered: true, uncertain: ["eins"]),
                          TrainerMessage(role: .partner, text: "C"), TrainerMessage(role: .learner, text: "D", uncertain: ["zwei"])]
        #expect(TrainerAPI.Request(saved).uncertain == ["zwei"])
        // The last answer never got through, so the summary does not know it.
        #expect(TrainerAPI.Request(saved, forSummary: true).uncertain == ["eins"])
        #expect(TrainerAPI.Request(saved, forSummary: true).history.count == 3)
        saved.messages[3].isAnswered = true
        #expect(TrainerAPI.Request(saved, forSummary: true).uncertain == ["eins", "zwei"])
    }

    @Test func textIsCutAfterAWholeWord() {
        #expect("eins zwei drei".cutAtWord(9) == "eins zwei")
        #expect("eins zwei drei".cutAtWord(8) == "eins")
        #expect("eins zwei drei".cutAtWord(14) == "eins zwei drei")
        #expect(String(repeating: "a", count: 20).cutAtWord(5) == "aaaaa")
        // "й" may be typed as two characters. The server counts it as one, after putting it together.
        #expect(String(repeating: "и\u{306}", count: 10).cutAtWord(10).unicodeScalars.count == 10)
        // An emoji of several parts counts as several characters on the server.
        #expect(String(repeating: "👩‍👩‍👧 ", count: 10).cutAtWord(12).unicodeScalars.count <= 12)
    }
}

// MARK: Conversation

@MainActor
@Suite(.serialized)
struct TrainerConversationTests {
    private let account = Account()
    private let clock = ManualClock()
    private let server = ScriptedServer()
    private let speaker = ScriptedSpeaker()

    private func conversation(_ listener: ScriptedListener, topic: TrainerTopic = TrainerTopic(scene: .doctor, level: .b1), store: TrainerStore? = nil,
                              tapOnly: Bool = false, voiceOver: Bool = false, beats: TrainerBeats? = nil) -> TrainerConversation {
        let clock = clock
        let store = store ?? account.store { MainActor.assumeIsolated { clock.time } }
        return TrainerConversation(SavedConversation(topic: topic, startedAt: clock.time), listener: listener, speaker: speaker, server: server, store: store,
                                   quotaStore: TrainerQuotaStore(server: server), country: .switzerland, clock: clock.clock, beats: beats,
                                   sendsOnlyOnTap: { tapOnly }, isVoiceOverOn: { voiceOver })
    }

    /// The server slept while the page opened. Nobody speaks an answer for nothing.
    @Test func aClosedTrainerSaysSoBeforeTheFirstAnswer() async {
        defer { account.clean() }
        server.isClosed = true
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        #expect(talk.phase == .failed(.unavailable) && server.asked.isEmpty && talk.answersDone == 0)
    }

    @Test func aWholeAnswerFromTheVoiceToTheCorrection() async {
        defer { account.clean() }
        let listener = ScriptedListener([HeardAnswer(text: "Ich habe seit drei Tage Fieber", uncertain: ["Fieber"])])
        let correction = TrainerCorrection(better: "Ich habe seit drei Tagen Fieber.", why: "Dativ")
        server.turns = [.success(TrainerTurn(reply: "Haben Sie Schmerzen?", translation: "Щось болить?", correction: correction, hints: ["Ja, im Hals."]))]
        speaker.seconds = 0.05
        let talk = conversation(listener)
        talk.open()
        await settle()
        #expect(talk.phase == .partnerSpeaking || talk.phase == .ready)
        #expect(speaker.spoken.first?.text == talk.messages[0].text)
        #expect(talk.hints.count == 2)

        // A tap while the partner speaks stops the voice and listens.
        talk.mainButton()
        await settle()
        #expect(talk.phase == .listening && speaker.stops > 0)
        talk.mainButton()
        await settle()
        #expect(talk.phase == .reviewing && talk.draft == "Ich habe seit drei Tage Fieber")
        #expect(talk.reviewTime == 3)

        await clock.advance(3)
        #expect(talk.messages.count == 3 && talk.answersDone == 1)
        #expect(talk.messages[1].correction == correction && talk.messages[1].isAnswered)
        #expect(server.asked.first?.messages.last?.uncertain == ["Fieber"])
        #expect(talk.hints == ["Ja, im Hals."] && speaker.spoken.last?.text == "Haben Sie Schmerzen?")
    }

    @Test func theRingGivesEnoughTimeToRead() {
        #expect(TrainerConversation.reviewTime(for: "Ja, gern.") == 3)
        #expect(abs(TrainerConversation.reviewTime(for: Array(repeating: "Wort", count: 20).joined(separator: " ")) - 8) < 0.001)
    }

    /// A1 and A2, VoiceOver, Switch Control and Reduce Motion.
    @Test(arguments: [(TrainerLevel.a1, false), (.a2, false), (.b2, true)])
    func withoutATimerOnlyATapSends(_ level: TrainerLevel, _ tapOnly: Bool) async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener("Ja, seit gestern."), topic: TrainerTopic(scene: .doctor, level: level), tapOnly: tapOnly)
        talk.open()
        await settle()
        talk.mainButton()
        await settle()
        talk.mainButton()
        await settle()
        #expect(talk.phase == .reviewing && talk.reviewTime == nil)
        await clock.advance(120)
        #expect(talk.phase == .reviewing && server.asked.isEmpty)
        talk.mainButton()
        await settle()
        #expect(server.asked.count == 1)
    }

    @Test func touchingTheTextStopsTheRing() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener([HeardAnswer(text: "Ja gern", uncertain: ["gern"])]))
        talk.open()
        await settle()
        talk.mainButton()
        await settle()
        talk.mainButton()
        await settle()
        talk.type()
        #expect(talk.phase == .typing && talk.draft == "Ja gern")
        await clock.advance(30)
        #expect(server.asked.isEmpty)
        talk.draft = "Ja, sehr gern"
        talk.mainButton()
        await settle()
        // Whoever reads and changes the text knows what it says.
        #expect(server.asked.first?.messages.last?.text == "Ja, sehr gern" && server.asked.first?.messages.last?.uncertain == [])
    }

    @Test func nothingHeardSendsNothing() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener(""))
        talk.open()
        await settle()
        talk.mainButton()
        await settle()
        talk.mainButton()
        await settle()
        #expect(talk.phase == .ready && talk.note == .nothingHeard && talk.messages.count == 1)
        await clock.advance(60)
        #expect(server.asked.isEmpty)
    }

    @Test func aPhoneCallKeepsTheTextAndTheNextWordsAreAdded() async {
        defer { account.clean() }
        let listener = ScriptedListener("Ich habe", "seit gestern Fieber")
        let talk = conversation(listener)
        talk.open()
        await settle()
        talk.mainButton()
        await settle()
        listener.onInterruption?()
        await settle()
        #expect(talk.phase == .ready && talk.note == .paused && talk.keptText == "Ich habe")
        // Nothing starts again by itself.
        await clock.advance(300)
        #expect(listener.starts == 1 && server.asked.isEmpty)
        talk.mainButton()
        await settle()
        #expect(talk.live.settled == "Ich habe")
        talk.mainButton()
        await settle()
        #expect(talk.draft == "Ich habe seit gestern Fieber")
    }

    @Test func listeningEndsAfterSixtySeconds() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener("Das ist eine lange Geschichte"), tapOnly: true)
        talk.open()
        await settle()
        talk.mainButton()
        await settle()
        await clock.advance(49)
        #expect(talk.phase == .listening && talk.secondsLeft == nil)
        await clock.advance(1)
        #expect(talk.secondsLeft == 10)
        await clock.advance(9)
        #expect(talk.phase == .listening && talk.secondsLeft == 1)
        await clock.advance(1)
        #expect(talk.phase == .reviewing && talk.draft == "Das ist eine lange Geschichte" && talk.secondsLeft == nil)
    }

    @Test func aLongAnswerIsCutBeforeItIsSent() async throws {
        defer { account.clean() }
        let long = Array(repeating: "Verantwortung", count: 150).joined(separator: " ")
        let talk = conversation(ScriptedListener(long), tapOnly: true)
        talk.open()
        await settle()
        talk.mainButton()
        await settle()
        talk.mainButton()
        await settle()
        talk.mainButton()
        await settle()
        let sent = try #require(server.asked.first?.messages.last?.text)
        #expect(sent.count <= 1200 && sent.count > 1150 && sent.hasSuffix("Verantwortung"))
        talk.type()
        talk.draft = long
        #expect(talk.draft.count <= 1200)
    }

    @Test func aRefusedMicrophoneOpensTheKeyboard() async {
        defer { account.clean() }
        let listener = ScriptedListener("nie gehört")
        listener.refusesMicrophone = true
        let talk = conversation(listener)
        talk.open()
        await settle()
        talk.mainButton()
        await settle()
        #expect(talk.phase == .typing && talk.listenerState == .microphoneDenied)
        talk.draft = "Ich schreibe lieber."
        talk.mainButton()
        await settle()
        #expect(talk.answersDone == 1 && talk.phase == .typing)
        // Allowed in Settings afterwards.
        listener.set(.ready)
        #expect(talk.phase == .ready)
    }

    @Test func typingWorksWhileTheLanguageIsLoading() async {
        defer { account.clean() }
        let listener = ScriptedListener([HeardAnswer(text: "gut")], state: .downloading(0.3))
        let talk = conversation(listener)
        talk.open()
        await settle()
        #expect(talk.phase == .typing && talk.listenerState == .downloading(0.3))
        talk.draft = "Halb fertig"
        listener.set(.ready)
        // The text in the field is not taken away.
        #expect(talk.phase == .typing && talk.draft == "Halb fertig")
        // Speaking adds to it.
        talk.listen()
        await settle()
        talk.mainButton()
        await settle()
        #expect(talk.draft == "Halb fertig gut")
    }

    @Test func afterSixSecondsOneMomentAndAfterTwentySixTryAgain() async {
        defer { account.clean() }
        server.hangs = true
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        talk.type()
        talk.draft = "Guten Tag"
        talk.send()
        await clock.advance(5)
        #expect(talk.phase == .sending && !talk.isSlow)
        await clock.advance(1)
        #expect(talk.isSlow)
        await clock.advance(19)
        #expect(talk.phase == .sending)
        await clock.advance(1)
        // The running request is cancelled first, so two never run side by side.
        #expect(talk.phase == .failed(.failed) && server.cancelled == 1)
        #expect(talk.messages.last?.text == "Guten Tag")

        server.hangs = false
        talk.mainButton()
        await settle()
        #expect(server.asked.count == 2 && server.asked[0].messages.map(\.text) == server.asked[1].messages.map(\.text))
        #expect(server.asked[0].sessionID == server.asked[1].sessionID && talk.answersDone == 1)
    }

    @Test(arguments: [TrainerError.plusRequired(resetsAt: nil), .dayUsedUp(resetsAt: nil), .closed, .offline, .failed, .unavailable])
    func everyErrorKeepsTheText(_ error: TrainerError) async {
        defer { account.clean() }
        server.turns = [.failure(error)]
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        talk.use(hint: "Ich brauche einen Termin.")
        #expect(talk.phase == .typing && server.asked.isEmpty)
        talk.send()
        await settle()
        #expect(talk.phase == .failed(error) && talk.answersDone == 0)
        talk.type()
        #expect(talk.draft == "Ich brauche einen Termin." && talk.messages.count == 1)
    }

    /// Ten answers and the goodbye are 21 entries.
    @Test func tenAnswersThenGoodbyeAndSummary() async throws {
        defer { account.clean() }
        let store = account.store()
        let talk = conversation(ScriptedListener(), store: store)
        talk.open()
        await settle()
        for number in 1...10 {
            server.turns = [.success(TrainerTurn(reply: number == 10 ? "Auf Wiedersehen!" : "Und dann?", isDone: number == 10))]
            talk.type()
            talk.draft = "Antwort \(number)"
            talk.send()
            await settle()
        }
        #expect(talk.phase == .finished && talk.answersDone == 10 && talk.hints.isEmpty)
        talk.mainButton()
        talk.type()
        #expect(talk.phase == .finished)

        server.summaryAnswer = .success(TrainerSummary(wentWell: ["Gut"], words: [word("der Termin")], tasks: [TrainerTask(kind: .speak, german: "Guten Tag.", answer: "Guten Tag.")]))
        talk.finish()
        await settle()
        #expect(talk.summaryState == .ready)
        let summarised = try #require(server.summarised.first)
        let request = TrainerAPI.Request(summarised, forSummary: true)
        #expect(request.history.count == 21 && request.history.last?.role == "partner")
        #expect(request.history.enumerated().allSatisfy { $1.role == ($0 % 2 == 0 ? "partner" : "learner") })
        #expect(store.finishedCount(.doctor, .b1) == 1 && store.progress.words.map(\.german) == ["der Termin"] && store.progress.pendingTasks.count == 1)
        #expect(store.progress.practisedDays.count == 1 && store.resumable == nil)
        // Asking for the summary again counts nothing twice.
        talk.loadSummary()
        await settle()
        #expect(store.finishedCount(.doctor, .b1) == 1 && store.progress.words.count == 1)
    }

    @Test func theSummaryHasItsOwnTimeLimitAndCanBeTriedAgain() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        talk.type()
        talk.draft = "Hallo"
        talk.send()
        await settle()
        server.hangs = true
        talk.finish()
        await clock.advance(44)
        #expect(talk.summaryState == .loading)
        await clock.advance(1)
        #expect(talk.summaryState == .failed && talk.saved.finishedAt != nil)
        server.hangs = false
        talk.loadSummary()
        await settle()
        #expect(talk.summaryState == .ready)
    }

    @Test func leavingWithoutAnAnswerCountsNothing() async {
        defer { account.clean() }
        let store = account.store()
        let talk = conversation(ScriptedListener(), store: store)
        talk.open()
        await settle()
        talk.finish()
        await settle()
        #expect(server.summarised.isEmpty && store.progress == TrainerProgress())
    }

    @Test func aConversationGoesOnAfterTheAppWasClosed() async throws {
        defer { account.clean() }
        let clock = clock
        let store = account.store { MainActor.assumeIsolated { clock.time } }
        let talk = conversation(ScriptedListener(), store: store)
        talk.open()
        await settle()
        #expect(store.resumable == nil)
        talk.type()
        talk.draft = "Mir ist schlecht"
        talk.send()
        await settle()
        talk.close()

        // The app starts again: another store, the same file.
        let later = account.store { MainActor.assumeIsolated { clock.time } }
        let saved = try #require(later.resumable)
        let again = TrainerConversation(saved, listener: ScriptedListener(), speaker: speaker, server: server, store: later,
                                        quotaStore: TrainerQuotaStore(server: server), country: .switzerland, clock: clock.clock)
        let spoken = speaker.spoken.count
        again.open()
        await settle()
        #expect(again.phase == .ready && again.messages.count == 3 && speaker.spoken.count == spoken)
        again.type()
        again.draft = "Seit gestern"
        again.send()
        await settle()
        #expect(server.asked.last?.sessionID == talk.saved.sessionID && again.answersDone == 2)
        await clock.advance(3 * 60 * 60)
        #expect(later.resumable == nil)
    }

    @Test func aFlaggedCorrectionDoesNotComeBack() async throws {
        defer { account.clean() }
        let store = account.store()
        server.turns = [.success(TrainerTurn(reply: "Gut.", correction: TrainerCorrection(better: "Das ist falsch.", why: "x")))]
        let talk = conversation(ScriptedListener(), store: store)
        talk.open()
        await settle()
        talk.type()
        talk.draft = "Das ist richtig"
        talk.send()
        await settle()
        talk.flag(talk.messages[1])
        #expect(talk.saved.corrections.isEmpty && talk.saved.cleanAnswers == 1)
        server.summaryAnswer = .success(TrainerSummary(practise: [.init(title: "T", example: "Das ist falsch.", why: "W")], tasks: [
            TrainerTask(kind: .speak, german: "Das ist falsch.", answer: "Das ist falsch."), TrainerTask(kind: .speak, german: "Guten Tag.", answer: "Guten Tag.")
        ]))
        talk.finish()
        await settle()
        #expect(store.progress.pendingTasks.map(\.german) == ["Guten Tag."] && talk.saved.summary?.practise.isEmpty == true)
    }

    // MARK: Voice

    @Test func withVoiceOverNothingIsReadOutByItself() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener(), voiceOver: true)
        talk.open()
        await settle()
        #expect(speaker.spoken.isEmpty && talk.phase == .ready)
        talk.read(talk.messages[0], onRequest: true)
        await settle()
        #expect(speaker.spoken.count == 1)
    }

    @Test func theVoiceStaysOff() async {
        defer { account.clean() }
        let store = account.store()
        let talk = conversation(ScriptedListener(), store: store)
        talk.toggleVoice()
        talk.open()
        await settle()
        #expect(speaker.spoken.isEmpty && talk.phase == .ready && store.progress.isVoiceOff)
        #expect(!conversation(ScriptedListener(), store: store).isVoiceOn)
    }

    @Test func readingAgainDoesNotTouchTheField() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        talk.type()
        talk.draft = "Ich schreibe gerade"
        talk.read(talk.messages[0], onRequest: true)
        await settle()
        #expect(talk.phase == .typing && talk.draft == "Ich schreibe gerade" && speaker.spoken.count == 2)
    }

    /// A mouth can follow the voice: every word comes in order, and silence at the end.
    @Test func theWordsOfTheVoiceAreReported() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener())
        var words: [String?] = []
        let watch = talk.voice.$word.dropFirst().sink { words.append($0?.word) }
        talk.open()
        await settle()
        let opening = talk.messages[0].text.split(whereSeparator: \.isWhitespace).map { Optional(String($0)) }
        #expect(words == opening + [nil])
        #expect(talk.voice.word == nil && talk.spokenText == nil)
        watch.cancel()
    }

    @Test func aStoppedVoiceLeavesNoWord() async {
        defer { account.clean() }
        speaker.seconds = 30
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        #expect(talk.voice.word != nil && talk.spokenText == talk.messages[0].text)
        talk.mainButton()
        await settle()
        #expect(talk.voice.word == nil && talk.spokenText == nil && talk.phase == .listening)
    }

    // MARK: One reading at a time

    /// Both readings are the same message. The end of the old one must not end the new one.
    @Test func hearingTheSentenceAgainKeepsItMarked() async {
        defer { account.clean() }
        speaker.seconds = 30
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        talk.read(talk.messages[0], onRequest: true)
        await settle()
        #expect(speaker.spoken.count == 2 && talk.speakingID == talk.messages[0].id && talk.phase == .partnerSpeaking)
        talk.pause()
        await settle()
        #expect(!speaker.isSpeaking && talk.speakingID == nil && talk.phase == .ready)
    }

    @Test func theGoodbyeStopsInTheBackground() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        speaker.seconds = 30
        server.turns = [.success(TrainerTurn(reply: "Auf Wiedersehen!", isDone: true))]
        talk.type()
        talk.draft = "Danke"
        talk.send()
        await settle()
        #expect(talk.phase == .finished && speaker.isSpeaking)
        talk.pause()
        await settle()
        #expect(!speaker.isSpeaking && talk.speakingID == nil && talk.phase == .finished)
    }

    /// The tap comes before the voice has begun. It must not begin any more.
    @Test func aReadingThatWasStoppedBeforeItBeganStaysSilent() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener("Ja"))
        talk.open()
        talk.mainButton()
        await settle()
        #expect(speaker.spoken.isEmpty && talk.phase == .listening)
    }

    // MARK: Beats

    private static let better = "Ich habe seit drei Tagen Fieber."
    private func turn(corrected: Bool, isDone: Bool = false) -> TrainerTurn {
        TrainerTurn(reply: "Und seit wann?", correction: corrected ? TrainerCorrection(better: Self.better, why: "Dativ") : nil, isDone: isDone)
    }

    private func answer(_ talk: TrainerConversation, _ text: String = "Ja") async {
        talk.use(hint: text)
        talk.send()
        await settle()
    }

    @Test func thePartnerLooksUpBeforeTheFirstSentence() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener(), beats: .standard(isFirstInScene: true))
        #expect(talk.isFirstInScene)
        talk.open()
        await clock.advance(0.5)
        #expect(talk.phase == .partnerSpeaking && talk.isInBeat && speaker.spoken.isEmpty && talk.heldID == nil && talk.speakingID == nil)
        await clock.advance(0.2)
        #expect(speaker.spoken.count == 1 && !talk.isInBeat)
    }

    @Test func theCorrectionIsReadBeforeTheNextQuestion() async {
        defer { account.clean() }
        server.turns = [.success(turn(corrected: true))]
        let talk = conversation(ScriptedListener("Ja"), beats: .standard(isFirstInScene: false))
        talk.open()
        await clock.advance(1)
        await answer(talk)
        #expect(TrainerBeats.readingTime(for: Self.better) == 1.2 + 0.15 * 6 && TrainerBeats.readingTime(for: Self.better + Self.better + Self.better) == 3)
        #expect(talk.heldID == talk.messages.last?.id && talk.answersDone == 1 && speaker.spoken.count == 1)
        await clock.advance(2)
        #expect(talk.heldID != nil)
        // First the question is there, a moment later the voice.
        await clock.advance(0.2)
        #expect(talk.heldID == nil && speaker.spoken.count == 1)
        await clock.advance(0.3)
        #expect(speaker.spoken.last?.text == "Und seit wann?")
    }

    @Test func aTapBringsTheQuestionAndTheNextTapTheMicrophone() async {
        defer { account.clean() }
        server.turns = [.success(turn(corrected: true))]
        let listener = ScriptedListener("Ja")
        let talk = conversation(listener, beats: .standard(isFirstInScene: false))
        talk.open()
        await clock.advance(1)
        await answer(talk)
        speaker.seconds = 30
        talk.mainButton()
        await settle()
        #expect(talk.heldID == nil && listener.starts == 0 && talk.phase == .partnerSpeaking)
        await clock.advance(0.3)
        #expect(speaker.spoken.count == 2 && talk.speakingID == talk.messages.last?.id)
        talk.mainButton()
        await settle()
        #expect(listener.starts == 1 && talk.phase == .listening)
    }

    @Test func aStopDuringEveryBeatStaysSilent() async {
        defer { account.clean() }
        for corrected in [true, false] {
            for isDone in [true, false] {
                for stop in 0..<3 {
                    server.turns = [.success(turn(corrected: corrected, isDone: isDone))]
                    let talk = conversation(ScriptedListener(), beats: .standard(isFirstInScene: false))
                    talk.open()
                    await clock.advance(1)
                    await answer(talk)
                    #expect(talk.isInBeat)
                    let before = speaker.spoken.count
                    if stop == 0 { talk.pause() } else if stop == 1 { talk.toggleVoice() } else { talk.close() }
                    await clock.advance(5)
                    #expect(speaker.spoken.count == before && talk.heldID == nil && !talk.isInBeat && talk.speakingID == nil)
                    if !talk.isVoiceOn { talk.toggleVoice() }
                    talk.close()
                }
            }
        }
        // Also before the first sentence.
        let talk = conversation(ScriptedListener(), beats: .standard(isFirstInScene: true))
        let before = speaker.spoken.count
        talk.open()
        await settle()
        talk.pause()
        await clock.advance(5)
        #expect(speaker.spoken.count == before && talk.phase == .ready)
    }

    @Test func withoutAVoiceNobodyWaits() async {
        defer { account.clean() }
        server.turns = [.success(turn(corrected: true))]
        let talk = conversation(ScriptedListener(), voiceOver: true, beats: .standard(isFirstInScene: true))
        talk.open()
        await settle()
        #expect(talk.phase == .ready)
        await answer(talk)
        #expect(talk.phase == .ready && talk.heldID == nil && !talk.isInBeat)
    }

    @Test func aVoiceWithoutWordsIsNoticed() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        #expect(!talk.voice.isDeaf)
        speaker.tellsWords = false
        talk.read(talk.messages[0], onRequest: true)
        await settle()
        #expect(talk.voice.isDeaf)
        // A sentence that was stopped says nothing about the voice.
        speaker.tellsWords = true
        talk.read(talk.messages[0], onRequest: true)
        await settle()
        speaker.tellsWords = false
        speaker.seconds = 30
        talk.read(talk.messages[0], onRequest: true)
        await settle()
        talk.pause()
        await settle()
        #expect(!talk.voice.isDeaf)
    }

    // MARK: The keyboard by choice

    @Test func whoeverTypesKeepsTheField() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener("Ja"))
        talk.open()
        await settle()
        talk.type()
        #expect(talk.answersByKeyboard && talk.phase == .typing)
        speaker.seconds = 30
        for _ in 0..<3 {
            talk.draft = "Seit gestern"
            talk.send()
            #expect(talk.phase == .sending && talk.answersByKeyboard)
            await settle()
            #expect(talk.phase == .partnerSpeaking && talk.answersByKeyboard)
        }
        // Without waiting for the end of the sentence.
        let stops = speaker.stops
        talk.draft = "Ja"
        talk.mainButton()
        #expect(talk.phase == .sending && speaker.stops > stops)
        await settle()
        talk.pause()
        #expect(talk.phase == .typing)
        talk.listen()
        await settle()
        #expect(talk.phase == .listening && !talk.answersByKeyboard)
    }

    @Test func aHintOrACorrectedWordIsNotTyping() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener("Ja", "Nein"), tapOnly: true)
        talk.open()
        await settle()
        await answer(talk)
        #expect(!talk.answersByKeyboard && talk.phase == .ready)
        talk.mainButton()
        await settle()
        talk.mainButton()
        await settle()
        #expect(talk.phase == .reviewing)
        talk.type()
        #expect(!talk.answersByKeyboard && talk.draft == "Ja")
    }

    @Test func theNextAnswerSurvivesAFailure() async {
        defer { account.clean() }
        server.turns = [.failure(.failed)]
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        talk.type()
        talk.draft = "Seit gestern."
        talk.send()
        talk.draft = "Und Husten."
        await settle()
        #expect(talk.phase == .failed(.failed))
        talk.type()
        #expect(talk.draft == "Seit gestern. Und Husten.")
    }

    @Test func fiveAnswersEarnTheObject() async {
        defer { account.clean() }
        let talk = conversation(ScriptedListener())
        talk.open()
        await settle()
        for number in 1...5 {
            await answer(talk)
            #expect(talk.answersDone == number && talk.earnsGift == (number == 5))
        }
        talk.finish()
        #expect(talk.earnsGift && !talk.saved.isDone)
    }

    // MARK: Languages

    @Test func aFrenchInterviewStaysFrench() async throws {
        defer { account.clean() }
        let store = account.store()
        let listener = ScriptedListener("J'ai trois ans d'expérience")
        let topic = TrainerTopic(scene: .interview, level: .b1, language: "fr", job: TrainerJob(title: "Vente"))
        let talk = conversation(listener, topic: topic, store: store, tapOnly: true)
        talk.open()
        await settle()
        #expect(talk.messages[0].text.hasPrefix("Bonjour") && listener.preparedLanguages == ["fr"] && speaker.spoken.first?.language == "fr")
        #expect(talk.hints.isEmpty)
        talk.mainButton()
        await settle()
        talk.mainButton()
        await settle()
        talk.mainButton()
        await settle()
        let asked = try #require(server.asked.first)
        #expect(TrainerAPI.Request(asked).spoken_language == "fr")
        server.summaryAnswer = .success(TrainerSummary(words: [word("le salaire", language: "fr")]))
        talk.finish()
        await settle()
        #expect(store.progress.words.map(\.language) == ["fr"])
    }

    @Test func anInterviewInTheLanguageOfTheAppSavesNoWords() async {
        defer { account.clean() }
        let store = account.store()
        let topic = TrainerTopic(scene: .interview, level: .b1, language: AppLanguage.current.rawValue, job: TrainerJob(title: "Verkauf"))
        let talk = conversation(ScriptedListener(), topic: topic, store: store)
        talk.open()
        await settle()
        talk.type()
        talk.draft = "Hallo"
        talk.send()
        await settle()
        server.summaryAnswer = .success(TrainerSummary(words: [word("слово", language: topic.language)]))
        talk.finish()
        await settle()
        #expect(talk.summaryState == .ready && store.progress.words.isEmpty)
    }
}
