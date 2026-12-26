#if DEBUG
import Foundation

/// A trainer without a microphone and without a server, for UI tests and pictures (`UITESTS=1`, `--trainer-script-<mode>`).
/// Nothing leaves the phone.
struct TrainerScript {
    enum Mode: String {
        /// Everything works. Three answers, then the partner says goodbye.
        case talk
        case guest, offline, closed, denied, downloading
        /// Nobody has signed in and conversations are not open yet.
        case guestclosed
        /// Five answers, one of them with a correction. Slow enough to watch.
        case long
        /// The first request fails, the second one works.
        case failing
        /// The server never answers.
        case waiting
        /// The free conversations of the week, or the ones of the day, are used up.
        case week, day
        /// There is no summary.
        case nosummary
    }

    let mode: Mode

    static let requested: TrainerScript? = {
        let process = ProcessInfo.processInfo
        guard process.environment["UITESTS"] == "1" else { return nil }
        return process.arguments.first { $0.hasPrefix("--trainer-script-") }
            .flatMap { Mode(rawValue: String($0.dropFirst("--trainer-script-".count))) }
            .map { TrainerScript(mode: $0) }
    }()

    var isSignedIn: Bool { mode != .guest && mode != .guestclosed }
    var isOnline: Bool { mode != .offline }
    var canListen: Bool { mode != .denied }

    @MainActor func listener() -> TrainerListening {
        let answers = [
            HeardAnswer(text: "Ich habe seit drei Tage Fieber und Husten."),
            HeardAnswer(text: "Nein, ich nehme keine Medikamente."),
            HeardAnswer(text: "Ja, ich brauche ein Krankschreibung.")
        ]
        if mode == .long { return ScriptedListener(Self.longAnswers.map { HeardAnswer(text: $0) }, showsLiveText: true) }
        let state: ListenerState = mode == .denied ? .microphoneDenied : mode == .downloading ? .downloading(0.42) : .ready
        return ScriptedListener(answers, state: state, showsLiveText: true)
    }

    @MainActor func speaker() -> TrainerSpeaking {
        let speaker = ScriptedSpeaker()
        speaker.seconds = mode == .long ? 2.6 : 0.8
        return speaker
    }

    func server() -> TrainerServing { Server(mode: mode) }

    private static let longAnswers = [
        "Ich habe drei Jahre im Verkauf gearbeitet.",
        "Ich kann gut mit Kunden sprechen und ich lerne schnell neue Sache.",
        "Ich bleibe ruhig und höre zuerst gut zu.",
        "Ja, am Samstag kann ich arbeiten.",
        "Vielen Dank für das Gespräch."
    ]

    private struct Server: TrainerServing {
        let mode: Mode
        private static let failures = Failures()

        private final class Failures: @unchecked Sendable { var count = 0 }

        private var quotaNow: TrainerQuota {
            TrainerQuota(isPlus: mode == .day, limit: mode == .day ? 3 : 2, left: mode == .week || mode == .day ? 0 : 2, plusDaily: 3, resetsAt: nil)
        }

        func isClosedForEverybody() async -> Bool { mode == .guestclosed }

        func quota() async throws -> TrainerQuota {
            if mode == .closed { throw TrainerError.unavailable }
            return quotaNow
        }

        func turn(_ conversation: SavedConversation) async throws -> TrainerTurn {
            try await Task.sleep(nanoseconds: mode == .waiting ? 60_000_000_000 : 600_000_000)
            if mode == .failing, Self.failures.count == 0 {
                Self.failures.count += 1
                throw TrainerError.failed
            }
            var turn = Self.turns[min(conversation.answers.count, Self.turns.count - 1)]
            if mode == .long {
                turn = Self.long[min(conversation.answers.count, Self.long.count - 1)]
            } else if conversation.topic.scene == .interview {
                turn = Self.interview
            }
            turn.quota = quotaNow
            return turn
        }

        func summary(_ conversation: SavedConversation) async throws -> TrainerSummary {
            try await Task.sleep(nanoseconds: 700_000_000)
            if mode == .nosummary { throw TrainerError.failed }
            return TrainerSample.summary(isInterview: conversation.topic.scene == .interview)
        }

        private static var turns: [TrainerTurn] {
            [
                TrainerTurn(reply: "Das tut mir leid. Nehmen Sie schon Medikamente?",
                            translation: TrainerSample.text(uk: "Мені шкода. Ви вже приймаєте якісь ліки?", en: "I'm sorry to hear that. Are you taking any medicine yet?", de: ""),
                            correction: TrainerCorrection(better: "Ich habe seit drei Tagen Fieber und Husten.",
                                                          why: TrainerSample.text(uk: "Після «seit» іде Dativ: drei Tagen.", en: "After \"seit\" comes the dative: drei Tagen.", de: "Nach «seit» steht der Dativ: drei Tagen.")),
                            hints: ["Nein, noch nichts.", "Ja, ich nehme Paracetamol."]),
                TrainerTurn(reply: "Gut. Ich untersuche Sie jetzt. Brauchen Sie etwas für die Arbeit?",
                            translation: TrainerSample.text(uk: "Добре. Зараз я вас огляну. Вам потрібне щось для роботи?", en: "Good. I'll examine you now. Do you need anything for work?", de: ""),
                            hints: ["Ja, ich brauche eine Krankschreibung.", "Nein, danke."], notice: .advice),
                TrainerTurn(reply: "Natürlich. Gute Besserung und auf Wiedersehen!",
                            translation: TrainerSample.text(uk: "Звісно. Одужуйте, до побачення!", en: "Of course. Get well soon, goodbye!", de: ""),
                            correction: TrainerCorrection(better: "Ja, ich brauche eine Krankschreibung.",
                                                          why: TrainerSample.text(uk: "die Krankschreibung, тому «eine».", en: "It is die Krankschreibung, so \"eine\".", de: "Es heisst die Krankschreibung, also «eine».")),
                            isDone: true)
            ]
        }

        private static var long: [TrainerTurn] {
            [
                TrainerTurn(reply: "Das klingt gut. Was können Sie besonders gut?",
                            translation: TrainerSample.text(uk: "Звучить добре. Що ви вмієте особливо добре?", en: "That sounds good. What are you especially good at?", de: ""),
                            hints: ["Ich kann gut mit Kunden sprechen."]),
                TrainerTurn(reply: "Schön. Was machen Sie, wenn ein Kunde unzufrieden ist?",
                            translation: TrainerSample.text(uk: "Чудово. Що ви робите, коли клієнт незадоволений?", en: "Nice. What do you do when a customer is unhappy?", de: ""),
                            correction: TrainerCorrection(better: "Ich kann gut mit Kunden sprechen und ich lerne schnell neue Sachen.",
                                                          why: TrainerSample.text(uk: "Кілька речей: neue Sachen.", en: "More than one thing: neue Sachen.", de: "Mehrere Dinge: neue Sachen.")),
                            hints: ["Ich bleibe ruhig und höre zu."]),
                TrainerTurn(reply: "Sehr gut. Können Sie auch am Samstag arbeiten?",
                            translation: TrainerSample.text(uk: "Дуже добре. Ви можете працювати й у суботу?", en: "Very good. Can you also work on Saturdays?", de: ""),
                            hints: ["Ja, am Samstag kann ich arbeiten."]),
                TrainerTurn(reply: "Danke. Haben Sie noch eine Frage an uns?",
                            translation: TrainerSample.text(uk: "Дякую. Маєте ще запитання до нас?", en: "Thank you. Do you have a question for us?", de: ""),
                            hints: ["Nein, vielen Dank für das Gespräch."]),
                TrainerTurn(reply: "Danke für das Gespräch. Wir melden uns bald. Auf Wiedersehen!",
                            translation: TrainerSample.text(uk: "Дякую за розмову. Ми скоро напишемо. До побачення!", en: "Thank you for the talk. We will be in touch soon. Goodbye!", de: ""),
                            isDone: true)
            ]
        }

        private static var interview: TrainerTurn {
            TrainerTurn(reply: "Interessant. Was ist Ihnen im Umgang mit Kunden wichtig?",
                        translation: TrainerSample.text(uk: "Цікаво. Що для вас важливо в роботі з клієнтами?", en: "Interesting. What matters to you when you work with customers?", de: ""),
                        correction: TrainerCorrection(better: "Ich habe drei Jahre im Verkauf gearbeitet.",
                                                      why: TrainerSample.text(uk: "Дієслово стоїть у кінці.", en: "The verb goes to the end.", de: "Das Verb steht am Ende.")),
                        tip: TrainerSample.text(uk: "Назви магазин і один результат.", en: "Name the shop and one result.", de: "Nenn den Laden und ein Ergebnis."),
                        hints: ["Mir ist wichtig, dass Kunden wiederkommen."])
        }
    }
}

enum TrainerSample {
    static func text(uk: String, en: String, de: String) -> String {
        switch AppLanguage.current {
        case .uk: return uk
        case .en: return en
        case .de: return de
        }
    }

    static func summary(isInterview: Bool = false) -> TrainerSummary {
        TrainerSummary(
            wentWell: [text(uk: "Ти одразу пояснюєш, що болить.", en: "You say right away what hurts.", de: "Du sagst sofort, was dir weh tut."),
                       text(uk: "Ввічливі відповіді повними реченнями.", en: "Polite answers in full sentences.", de: "Höfliche Antworten in ganzen Sätzen.")],
            practise: [
                .init(title: text(uk: "Dativ після «seit»", en: "Dative after \"seit\"", de: "Dativ nach «seit»"), example: "Ich habe seit drei Tagen Fieber.",
                      why: text(uk: "Так кажуть про те, що ще триває.", en: "Use it for things that are still going on.", de: "So sagst du, was noch andauert.")),
                .init(title: "ein / eine", example: "Ich brauche eine Krankschreibung.",
                      why: text(uk: "Слова на -ung завжди мають die.", en: "Words ending in -ung always take die.", de: "Wörter auf -ung haben immer die."))
            ],
            words: words,
            tasks: [
                TrainerTask(kind: .gap, prompt: text(uk: "У мене вже три дні температура.", en: "I've had a fever for three days.", de: "Du sagst, wie lange du schon krank bist."),
                            german: "Ich habe seit drei Tagen Fieber.", answer: "Tagen", options: ["Tagen", "Tage", "Tag"]),
                TrainerTask(kind: .order, prompt: text(uk: "Мені потрібен лікарняний.", en: "I need a sick note.", de: "Du brauchst etwas für die Arbeit."),
                            german: "Ich brauche eine Krankschreibung.", answer: "Ich brauche eine Krankschreibung.", options: ["eine", "Ich", "Krankschreibung", "brauche"]),
                TrainerTask(kind: .speak, prompt: text(uk: "Мені потрібен лікарняний.", en: "I need a sick note.", de: ""), german: "Ich brauche eine Krankschreibung.", answer: "Ich brauche eine Krankschreibung.")
            ],
            interviewScore: isInterview ? 72 : nil
        )
    }

    static var words: [TrainerWord] {
        [
            TrainerWord(german: "die Krankschreibung", meaning: text(uk: "лікарняний", en: "sick note", de: "Attest für die Arbeit"), example: "Ich brauche eine Krankschreibung.", due: ""),
            TrainerWord(german: "die Untersuchung", meaning: text(uk: "огляд", en: "examination", de: "Check beim Arzt"), example: "Die Untersuchung dauert zehn Minuten.", due: ""),
            TrainerWord(german: "Gute Besserung!", meaning: text(uk: "Одужуй!", en: "Get well soon!", de: "Wunsch für Kranke"), example: "Gute Besserung und bis bald!", due: ""),
            TrainerWord(german: "der Husten", meaning: text(uk: "кашель", en: "cough", de: "Wenn der Hals kratzt"), example: "Der Husten ist schlimmer geworden.", due: "")
        ]
    }

    static func conversation(isFinished: Bool, at now: Date = Date()) -> SavedConversation {
        var saved = SavedConversation(topic: TrainerTopic(scene: .doctor, level: .a2), startedAt: now.addingTimeInterval(-7 * 60))
        saved.messages = [
            TrainerContent.shared.opening(saved.topic),
            TrainerMessage(role: .learner, text: "Ich habe seit drei Tage Fieber und Husten.",
                           correction: TrainerCorrection(better: "Ich habe seit drei Tagen Fieber und Husten.", why: text(uk: "Після «seit» іде Dativ: drei Tagen.", en: "After \"seit\" comes the dative: drei Tagen.", de: "Nach «seit» steht der Dativ: drei Tagen.")),
                           isAnswered: true),
            TrainerMessage(role: .partner, text: "Das tut mir leid. Nehmen Sie schon Medikamente?", translation: text(uk: "Мені шкода. Ви вже приймаєте якісь ліки?", en: "I'm sorry to hear that. Are you taking any medicine yet?", de: "")),
            TrainerMessage(role: .learner, text: "Nein, ich nehme keine Medikamente.", isAnswered: true),
            TrainerMessage(role: .partner, text: "Gut. Brauchen Sie etwas für die Arbeit?", translation: text(uk: "Добре. Вам потрібне щось для роботи?", en: "Good. Do you need anything for work?", de: ""))
        ]
        if isFinished {
            saved.finishedAt = now
            saved.summary = summary()
        }
        return saved
    }

    /// Somebody who has practised for a week.
    @MainActor static func progress(store: TrainerStore, isFinished: Bool = true) -> TrainerProgress {
        var progress = TrainerProgress()
        progress.level = .a2
        progress.practisedDays = store.week.prefix { !$0.isToday }.map(\.id).enumerated().filter { $0.offset != 1 }.map(\.element) + [store.today]
        progress.finished = ["doctor.A2": 2, "shop.A2": 1]
        progress.words = words
        for index in progress.words.indices { progress.words[index].due = index < 3 ? store.today : "2099-01-01" }
        progress.words[3].box = TrainerWord.learnedBox
        progress.pendingTasks = summary().tasks
        progress.last = conversation(isFinished: isFinished)
        return progress
    }
}
#endif
