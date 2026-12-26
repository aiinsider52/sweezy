import Foundation

struct TrainerPhrase: Decodable, Hashable {
    let de: String
    /// The word that the gap task hides.
    let gap: String
    let uk: String
    let en: String
    /// Stands in for the meaning in the German app.
    let situation: String
    /// Other right orders of the same words.
    let orders: [String]?
    /// False for sentences that make no good "put in order" task.
    let order: Bool?
    /// Gap words of the same level that would fit here too.
    let not: [String]?

    /// Empty in the German app, where nobody needs a translation.
    func meaning(_ language: AppLanguage) -> String {
        switch language {
        case .uk: return uk
        case .en: return en
        case .de: return ""
        }
    }

    func prompt(_ language: AppLanguage) -> String { language == .de ? situation : meaning(language) }
}

/// The scenes that come with the app: opening lines, goals and phrases. They work without internet and without the server.
struct TrainerContent: Decodable {
    struct Level: Decodable {
        let level: TrainerLevel
        let open: [String: String]
        let goal: [String: String]
        let phrases: [TrainerPhrase]
    }
    struct Scene: Decodable {
        let id: TrainerScene
        let levels: [Level]
    }

    let scenes: [Scene]
    private let interviewOpenings: [String: [String: String]]

    enum CodingKeys: String, CodingKey {
        case scenes
        case interviewOpenings = "interview_openings"
    }

    static let shared: TrainerContent = {
        guard let url = Bundle.main.url(forResource: "trainer_scenes", withExtension: "json", subdirectory: "AppContent/seeds")
                ?? Bundle.main.url(forResource: "trainer_scenes", withExtension: "json"),
              let data = try? Data(contentsOf: url), let content = try? JSONDecoder().decode(TrainerContent.self, from: data) else {
            assertionFailure("trainer_scenes.json is missing or broken")
            return TrainerContent(scenes: [], interviewOpenings: [:])
        }
        return content
    }()

    private init(scenes: [Scene], interviewOpenings: [String: [String: String]]) {
        self.scenes = scenes
        self.interviewOpenings = interviewOpenings
    }

    private func content(_ scene: TrainerScene, _ level: TrainerLevel) -> Level? {
        scenes.first { $0.id == scene }?.levels.first { $0.level == level }
    }

    func phrases(_ scene: TrainerScene, _ level: TrainerLevel) -> [TrainerPhrase] { content(scene, level)?.phrases ?? [] }

    func goal(_ scene: TrainerScene, _ level: TrainerLevel, language: AppLanguage = .current) -> String {
        content(scene, level)?.goal[language.rawValue] ?? ""
    }

    /// What the partner says first. It is in the app, so the conversation starts at once.
    func opening(_ topic: TrainerTopic, language: AppLanguage = .current) -> TrainerMessage {
        if topic.language != "de", let opening = interviewOpenings[topic.language] {
            return TrainerMessage(role: .partner, text: opening["text"] ?? "", translation: topic.language == language.rawValue ? "" : opening[language.rawValue] ?? "")
        }
        let open = content(topic.scene, topic.level)?.open ?? [:]
        return TrainerMessage(role: .partner, text: open["de"] ?? "", translation: language == .de ? "" : open[language.rawValue] ?? "")
    }
}
