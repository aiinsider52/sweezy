import Foundation
import Testing
@testable import sweezy

@MainActor
@Suite struct TrainerWordPickTests {
    private let text = "Guten Tag. Schön, dass Sie da sind – „herzlich“ willkommen!"

    @Test func theTextStaysTheSame() {
        #expect(String(TrainerTapText.linked(text).characters) == text)
    }

    @Test func everyWordLeadsBackToItself() throws {
        let words = TrainerTapText.linked(text).runs.compactMap(\.link).compactMap { TrainerTapText.word(of: $0, in: text) }
        #expect(words == ["Guten", "Tag", "Schön", "dass", "Sie", "da", "sind", "herzlich", "willkommen"])
        #expect(TrainerTapText.word(of: try #require(URL(string: "sweezy-word:99")), in: text) == nil)
        #expect(TrainerTapText.word(of: try #require(URL(string: "https://sweezy.world")), in: text) == nil)
    }

    @Test func rightAnswersInARowAreCounted() {
        func task(_ index: Int) -> TrainerTask { TrainerTask(kind: .quiz, german: "Satz \(index)", answer: "a", options: ["a", "b"]) }
        let account = Account()
        defer { account.clean() }
        let session = TrainerTaskSession(tasks: (0..<5).map(task), store: account.store())
        var streaks: [Int] = []
        for result in [TrainerTask.Result.right, .right, .possible, .wrong, .right] {
            session.answer(result)
            streaks.append(session.streak)
            session.next()
        }
        #expect(streaks == [1, 2, 2, 0, 1])
    }
}
