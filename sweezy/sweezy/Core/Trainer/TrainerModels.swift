import Foundation

enum TrainerLevel: String, Codable, CaseIterable, Identifiable {
    case a1 = "A1", a2 = "A2", b1 = "B1", b2 = "B2"

    var id: String { rawValue }
    var explanation: String { "trainer.level.\(rawValue.lowercased())".trainer }
    /// Beginners read their answer first and send it themselves. The others get a short countdown.
    var sendsOnlyOnTap: Bool { self == .a1 || self == .a2 }

    /// The chosen level, on the first visit the one from the CV.
    @MainActor static func current(email: String) -> TrainerLevel {
        TrainerStore.shared.progress.level ?? TrainerLevel(cv: CVDraft.saved(email: email)) ?? .a1
    }

    /// The German in the CV. The trainer goes up to B2.
    init?(cv: CVResume?) {
        guard let german = cv?.languages.first(where: { CVLanguageCatalog.code(for: $0.name) == "de" }), let level = CVLanguageLevel(german.level) else { return nil }
        switch level {
        case .a1: self = .a1
        case .a2: self = .a2
        case .b1: self = .b1
        case .b2, .c1, .c2, .native: self = .b2
        }
    }
}

enum TrainerScene: String, Codable, CaseIterable, Identifiable {
    case doctor, landlord, office, work, shop, school, phone, interview

    /// Everyday scenes. The interview has its own door.
    static let everyday: [TrainerScene] = [.doctor, .landlord, .office, .work, .shop, .school, .phone]

    var id: String { rawValue }

    func title(country: ResidenceCountry) -> String {
        switch self {
        case .office: return "trainer.scene.office.\(country.rawValue.lowercased())".trainer
        case .interview: return "trainer.tool.interview.title".trainer
        default: return "trainer.scene.\(rawValue)".trainer
        }
    }

    var picture: String {
        switch self {
        case .doctor: return "business-cover-health"
        case .landlord: return "story-housing"
        case .office: return "story-registration"
        case .work: return "journey-place-employment"
        case .shop: return "business-cover-retail"
        case .school: return "business-cover-education"
        case .phone: return "story-chat"
        case .interview: return "story-jobs"
        }
    }
}

/// The vacancy or the kind of work an interview is about.
struct TrainerJob: Codable, Hashable {
    var title: String
    var company: String?
    var description = ""

    /// Cut to what the server accepts.
    init(title: String, company: String? = nil, description: String = "") {
        self.title = title.trimmed.cutAtWord(300)
        let company = (company ?? "").trimmed.cutAtWord(250)
        self.company = company.isEmpty ? nil : company
        self.description = description.trimmed.cutAtWord(8000)
    }

    init(_ item: APIClient.JobItem) {
        self.init(title: item.title, company: item.company, description: item.description ?? item.snippet ?? "")
    }
}

/// What a conversation is about. Nothing in it changes while people talk.
struct TrainerTopic: Codable, Hashable {
    var scene: TrainerScene
    var level: TrainerLevel
    var language = "de"
    var job: TrainerJob?
    var cvSummary = ""

    /// A person who practises in the language of the app needs no translations and no words to learn.
    func isInAppLanguage(_ appLanguage: AppLanguage = .current) -> Bool { language == appLanguage.rawValue }
}

struct TrainerCorrection: Codable, Hashable {
    let better: String
    let why: String
    var kind = "grammar"
}

struct TrainerMessage: Codable, Hashable, Identifiable {
    enum Role: String, Codable { case partner, learner }

    var id = UUID()
    let role: Role
    var text: String
    var translation = ""
    var correction: TrainerCorrection?
    var tip: String?
    /// True once the server has answered this message. Only then "Well said" may be shown.
    var isAnswered = false
    /// The person said that the correction is wrong.
    var isFlagged = false
    /// Words the phone was not sure about. Empty for typed text.
    var uncertain: [String] = []
}

enum TrainerNotice: String, Codable { case none, advice, emergency }

struct TrainerQuota: Codable, Hashable {
    let isPlus: Bool
    let limit: Int
    let left: Int
    let plusDaily: Int
    let resetsAt: Date?
}

/// A word or a short phrase to repeat.
struct TrainerWord: Codable, Identifiable, Hashable {
    static let learnedBox = 5

    var id = UUID()
    /// The language of `german`: an interview can be in another one.
    var language = "de"
    let german: String
    let meaning: String
    var example = ""
    /// 0 to 4, then learned.
    var box = 0
    /// Day in the person's time zone, "2026-12-27".
    var due: String

    var isLearned: Bool { box >= Self.learnedBox }
}

struct TrainerTask: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable { case quiz, gap, order, speak }

    var id = UUID()
    let kind: Kind
    var language = "de"
    /// The meaning in the language of the app, in the German app a short situation.
    var prompt = ""
    /// The whole right sentence.
    let german: String
    let answer: String
    var options: [String] = []
    /// `order` only: other right orders of the same words.
    var accepted: [String] = []
    var wordID: UUID?
}

struct TrainerSummary: Codable, Hashable {
    struct Point: Codable, Hashable {
        let title: String
        let example: String
        let why: String
    }

    var wentWell: [String] = []
    var practise: [Point] = []
    var words: [TrainerWord] = []
    var tasks: [TrainerTask] = []
    var interviewScore: Int?
}

/// The running or the last conversation. It stays on this phone.
struct SavedConversation: Codable, Hashable {
    static let maxAge: TimeInterval = 3 * 60 * 60
    static let answersTotal = 10

    var sessionID = UUID()
    var topic: TrainerTopic
    var messages: [TrainerMessage] = []
    var startedAt: Date
    var finishedAt: Date?
    var summary: TrainerSummary?
    /// The partner has said goodbye.
    var isDone = false

    var answers: [TrainerMessage] { messages.filter { $0.role == .learner && $0.isAnswered } }
    var corrections: [TrainerCorrection] { answers.filter { !$0.isFlagged }.compactMap(\.correction) }
    var cleanAnswers: Int { answers.filter { $0.correction == nil || $0.isFlagged }.count }
    var minutes: Int {
        max(1, Int(((finishedAt ?? startedAt).timeIntervalSince(startedAt) / 60).rounded()))
    }

    /// The server closes a conversation after three hours.
    func canContinue(at now: Date) -> Bool {
        finishedAt == nil && !answers.isEmpty && now.timeIntervalSince(startedAt) < Self.maxAge && now >= startedAt
    }
}

struct TrainerProgress: Codable, Equatable {
    var level: TrainerLevel?
    /// The last 60 days with practice.
    var practisedDays: [String] = []
    /// "doctor.A2": 2
    var finished: [String: Int] = [:]
    var words: [TrainerWord] = []
    /// From the last summary, and what went wrong in the last round.
    var pendingTasks: [TrainerTask] = []
    var last: SavedConversation?
    var hasSeenVoiceHint = false
    var isVoiceOff = false

    init() {}

    /// Every field is read by itself: one that a newer version wrote differently must not cost the person all the others.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        level = try? values.decodeIfPresent(TrainerLevel.self, forKey: .level)
        practisedDays = (try? values.decode([String].self, forKey: .practisedDays)) ?? []
        finished = (try? values.decode([String: Int].self, forKey: .finished)) ?? [:]
        words = (try? values.decode([TrainerWord].self, forKey: .words)) ?? []
        pendingTasks = (try? values.decode([TrainerTask].self, forKey: .pendingTasks)) ?? []
        last = try? values.decodeIfPresent(SavedConversation.self, forKey: .last)
        hasSeenVoiceHint = (try? values.decode(Bool.self, forKey: .hasSeenVoiceHint)) ?? false
        isVoiceOff = (try? values.decode(Bool.self, forKey: .isVoiceOff)) ?? false
    }
}

enum TrainerError: Error, Equatable {
    /// The free conversations of this week are used up.
    case plusRequired(resetsAt: Date?)
    case dayUsedUp(resetsAt: Date?)
    /// The server has closed this conversation.
    case closed
    case offline
    case unavailable
    case failed
}
