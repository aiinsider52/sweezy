import Testing
import UIKit
@testable import sweezy

/// The same picture on every second card makes the app look unfinished.
struct GuideCoverTests {
    @Test func everyCoverExistsAndAppearsOncePerCategory() {
        for category in GuideCategory.allCases {
            let pool = category.coverPool
            #expect(pool.count >= 7, "\(category)")
            #expect(Set(pool).count == pool.count, "\(category)")
            for name in pool { #expect(UIImage(named: name) != nil, "\(name)") }
        }
    }

    @Test func aCoverBelongsToTwoCategoriesAtMost() {
        let uses = Dictionary(grouping: GuideCategory.allCases.flatMap(\.coverPool), by: { $0 })
        let worn = uses.filter { $0.value.count > 2 }.keys.sorted()
        #expect(worn.isEmpty, "\(worn)")
    }

    @Test func categoriesStartWithDifferentPictures() {
        let first = GuideCategory.allCases.compactMap(\.coverPool.first)
        #expect(Set(first).count == first.count)
    }

    @Test func eventsAndConversationsHaveTheirOwnPictures() {
        let events = EventCategory.allCases.map { EventCoverImage.pictureName(for: $0) }
        let scenes = TrainerScene.allCases.map(\.picture)
        #expect(Set(events).count == events.count)
        #expect(Set(scenes).count == scenes.count)
        #expect(Set(events).isDisjoint(with: scenes))
        for name in events + scenes { #expect(UIImage(named: name) != nil, "\(name)") }
    }
}
