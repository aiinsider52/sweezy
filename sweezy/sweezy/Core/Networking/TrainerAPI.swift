import Foundation

/// The next line of the partner, with at most one correction of the last answer.
struct TrainerTurn: Equatable {
    var reply: String
    var translation = ""
    var correction: TrainerCorrection?
    var tip: String?
    var hints: [String] = []
    var notice = TrainerNotice.none
    var isDone = false
    var quota: TrainerQuota?
}

protocol TrainerServing {
    /// Also wakes the server while the person is still choosing a scene.
    func quota() async throws -> TrainerQuota
    /// Asked without an account: is the trainer switched off?
    func isClosedForEverybody() async -> Bool
    func turn(_ conversation: SavedConversation) async throws -> TrainerTurn
    func summary(_ conversation: SavedConversation) async throws -> TrainerSummary
}

extension TrainerServing {
    func isClosedForEverybody() async -> Bool { false }
}

/// Speaking trainer. The server keeps counters only, so the phone sends the whole conversation every time.
struct TrainerAPI: TrainerServing {
    static let longestAnswer = 1200
    static let longestPartnerLine = 600

    // MARK: What is sent

    struct Request: Encodable {
        struct Message: Encodable, Equatable {
            let role: String
            let content: String
        }
        struct Job: Encodable {
            let title: String
            let company: String?
            let description: String
        }

        let session_id: String
        let scene: String
        let level: String
        let spoken_language: String
        let language: String
        let country: String
        let history: [Message]
        let uncertain: [String]
        let job: Job?
        let cv_summary: String

        /// `forSummary`: an answer that never got through is left out, and the words of all answers count, not only of the last one.
        init(_ conversation: SavedConversation, forSummary: Bool = false,
             language: AppLanguage = .current, country: String = APIClient.countryCode) {
            let topic = conversation.topic
            var messages = conversation.messages
            if forSummary, messages.last?.role == .learner, messages.last?.isAnswered == false { messages.removeLast() }
            session_id = conversation.sessionID.uuidString.lowercased()
            scene = topic.scene.rawValue
            level = topic.level.rawValue
            spoken_language = topic.language
            self.language = language.rawValue
            self.country = country
            history = messages.map {
                Message(role: $0.role.rawValue, content: $0.text.trimmed.cutAtWord($0.role == .learner ? TrainerAPI.longestAnswer : TrainerAPI.longestPartnerLine))
            }
            let answers = messages.filter { $0.role == .learner }
            uncertain = Array((forSummary ? answers : Array(answers.suffix(1))).flatMap(\.uncertain).map { $0.cutAtWord(100) }.filter { !$0.isEmpty }.suffix(200))
            if topic.scene == .interview, let job = topic.job {
                self.job = Job(title: job.title, company: job.company, description: job.description)
                cv_summary = topic.cvSummary.trimmed.cutAtWord(1500)
            } else {
                job = nil
                cv_summary = ""
            }
        }
    }

    // MARK: What comes back

    private struct QuotaAnswer: Decodable {
        let is_plus: Bool
        let limit: Int
        let left: Int
        let plus_daily: Int
        let resets_at: String

        var quota: TrainerQuota {
            TrainerQuota(isPlus: is_plus, limit: limit, left: left, plusDaily: plus_daily, resetsAt: ServerDate.parse(resets_at))
        }
    }

    private struct StatusAnswer: Decodable { let quota: QuotaAnswer }

    private struct TurnAnswer: Decodable {
        let reply: String
        let reply_translation: String
        let correction: TrainerCorrection?
        let tip: String?
        let hints: [String]
        let notice: String
        let done: Bool
        let quota: QuotaAnswer
    }

    private struct SummaryAnswer: Decodable {
        struct Word: Decodable { let language, german, meaning, example: String }
        struct Task: Decodable {
            let kind, language, prompt, german, answer: String
            let options, accepted: [String]
        }

        let went_well: [String]
        let practise: [TrainerSummary.Point]
        let words: [Word]
        let tasks: [Task]
        let interview_score: Int?
    }

    static func turn(from data: Data) throws -> TrainerTurn {
        let answer = try JSONDecoder().decode(TurnAnswer.self, from: data)
        return TrainerTurn(
            reply: answer.reply, translation: answer.reply_translation, correction: answer.correction,
            tip: answer.tip.flatMap { $0.isEmpty ? nil : $0 }, hints: answer.hints, notice: TrainerNotice(rawValue: answer.notice) ?? .none,
            isDone: answer.done, quota: answer.quota.quota
        )
    }

    static func summary(from data: Data) throws -> TrainerSummary {
        let answer = try JSONDecoder().decode(SummaryAnswer.self, from: data)
        return TrainerSummary(
            wentWell: answer.went_well,
            practise: answer.practise,
            words: answer.words.map { TrainerWord(language: $0.language, german: $0.german, meaning: $0.meaning, example: $0.example, due: "") },
            tasks: answer.tasks.compactMap { task in
                TrainerTask.Kind(rawValue: task.kind).map {
                    TrainerTask(kind: $0, language: task.language, prompt: task.prompt, german: task.german, answer: task.answer,
                                options: task.options, accepted: task.accepted)
                }
            },
            interviewScore: answer.interview_score
        )
    }

    static func error(status: Int, data: Data?) -> TrainerError {
        let detail = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["detail"] as? [String: Any]
        let resetsAt = (detail?["resets_at"] as? String).flatMap(ServerDate.parse)
        switch (status, APIErrorText.code(from: data)) {
        case (402, _): return .plusRequired(resetsAt: resetsAt)
        case (429, "trainer_daily_limit"): return .dayUsedUp(resetsAt: resetsAt)
        case (409, _): return .closed
        // Switched off, or a server that does not know the trainer yet.
        case (503, "ai_unavailable"), (404, _): return .unavailable
        default: return .failed
        }
    }

    static func error(_ error: Error) -> TrainerError {
        if let error = error as? TrainerError { return error }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost, .dnsLookupFailed:
            return .offline
        default:
            return .failed
        }
    }

    // MARK: Requests

    func quota() async throws -> TrainerQuota {
        // A sleeping server needs up to a minute.
        let data = try await send(URLRequest(url: APIClient.url("ai/trainer"), timeoutInterval: 75), context: "trainer")
        return try JSONDecoder().decode(StatusAnswer.self, from: data).quota.quota
    }

    /// Without an account. The server answers 503 while the trainer is switched off and 401 otherwise.
    func isClosedForEverybody() async -> Bool {
        let request = URLRequest(url: APIClient.url("ai/trainer"), timeoutInterval: 20)
        guard let (data, response) = try? await URLSession.shared.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode else { return false }
        return !(200..<300).contains(status) && Self.error(status: status, data: data) == .unavailable
    }

    func turn(_ conversation: SavedConversation) async throws -> TrainerTurn {
        try Self.turn(from: await post("ai/trainer/turn", Request(conversation)))
    }

    func summary(_ conversation: SavedConversation) async throws -> TrainerSummary {
        try Self.summary(from: await post("ai/trainer/summary", Request(conversation, forSummary: true)))
    }

    private func post(_ path: String, _ body: Request) async throws -> Data {
        var request = URLRequest(url: APIClient.url(path), timeoutInterval: 75)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await send(request, context: "trainer")
    }

    private func send(_ request: URLRequest, context: String) async throws -> Data {
        let (data, response) = try await APIClient.authorizedData(for: request, context: context)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.error(status: status, data: data) }
        return data
    }
}
