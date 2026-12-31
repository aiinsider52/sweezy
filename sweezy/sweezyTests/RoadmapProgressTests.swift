import XCTest
@testable import sweezy

@MainActor
final class RoadmapProgressTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "RoadmapProgressTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func makeBook(guides: [Guide] = [], read: Set<String> = []) -> RoadmapTaskBook {
        RoadmapTaskBook(guides: guides, checklists: [], readGuideIDs: read, defaults: defaults)
    }

    func testEveryLevelCanBeFinishedByTickingItsTasks() {
        let book = makeBook()
        var progress = RoadmapProgress.empty
        for level in RoadmapLevel.allLevels {
            XCTAssertNotEqual(progress.status(for: level.id, isPremium: false), .locked, "level \(level.id) stays closed")
            for task in level.tasks where !task.isPremiumOnly { book.set(true, for: task) }
            progress.record(book.progress(of: level, isPremium: false), for: level.id, of: 10)
            XCTAssertEqual(progress.status(for: level.id, isPremium: false), .completed)
        }
    }

    func testFourFifthsOpenTheNextLevelAndATickCanBeTakenBack() {
        var progress = RoadmapProgress.empty
        progress.record(5.0 / 6, for: 1, of: 10)
        XCTAssertEqual(progress.currentLevel, 2)
        XCTAssertEqual(progress.status(for: 1, isPremium: false), .available)

        progress.record(1, for: 1, of: 10)
        XCTAssertEqual(progress.status(for: 1, isPremium: false), .completed)

        progress.takeBack(4.0 / 6, for: 1, wasDone: true)
        XCTAssertEqual(progress.status(for: 1, isPremium: false), .inProgress)
        // What was open stays open.
        XCTAssertEqual(progress.status(for: 2, isPremium: false), .available)
    }

    func testLevelsFinishedByTheFirstQuestionsAreNotLowered() {
        var progress = RoadmapProgress.empty
        progress.completedLevels = [1, 2]
        progress.currentLevel = 3
        progress.record(0, for: 1, of: 10)
        XCTAssertEqual(progress.status(for: 1, isPremium: false), .completed)
        XCTAssertEqual(progress.progress(for: 1), 1)
    }

    func testAnAnswerByHandWinsOverWhatTheAppSaw() {
        let level = RoadmapLevel.allLevels[0]
        let task = level.tasks.first { $0.type == .guideCategory }!
        let guide = Guide(title: "G", bodyMarkdown: "", category: GuideCategory(rawValue: task.targetId!)!)
        let book = makeBook(guides: [guide], read: [guide.id.uuidString])
        XCTAssertTrue(book.isDone(task, in: level))

        book.keepWhatHappened(in: level)
        XCTAssertTrue(self.makeBook().isDone(task, in: level), "the tick outlives the guide list")

        book.set(false, for: task)
        XCTAssertFalse(book.isDone(task, in: level))
    }

    func testEveryTaskLeadsSomewhere() {
        let book = makeBook()
        for language in ["uk", "en", "de"] {
            for task in RoadmapLevel.allLevels.flatMap(\.tasks) where task.targetId != "share-story" {
                XCTAssertNotNil(book.destination(of: task, language: language), "\(task.id) in \(language)")
            }
        }
    }
}
