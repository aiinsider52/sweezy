//
//  RoadmapService.swift
//  sweezy
//
//  Manages roadmap progress and persistence
//

import SwiftUI
import Combine

@MainActor
class RoadmapService: ObservableObject {
    @Published var progress: RoadmapProgress
    @Published var levels: [RoadmapLevel] = RoadmapLevel.allLevels
    
    private let defaults = UserDefaults.standard
    private var cancellables = Set<AnyCancellable>()
    
    private var storageKey: String { AccountScopedStorage.roadmapProgressKey }
    
    init() {
        // Load saved progress or create new
        let initialStorageKey = AccountScopedStorage.roadmapProgressKey
        if let data = defaults.data(forKey: initialStorageKey),
           let saved = try? JSONDecoder().decode(RoadmapProgress.self, from: data) {
            self.progress = saved
        } else {
            self.progress = .empty
        }
        
        NotificationCenter.default.publisher(for: .accountScopeDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reloadForCurrentScope()
            }
            .store(in: &cancellables)
    }
    
    /// Reloads progress from persistent storage if it changed externally.
    func refreshFromStorage() {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(RoadmapProgress.self, from: data) else { return }
        // Update only if different to avoid unnecessary UI work
        if saved != progress { progress = saved }
    }
    
    // MARK: - Public API
    
    func status(for level: RoadmapLevel, isPremium: Bool) -> LevelStatus {
        progress.status(for: level.id, isPremium: isPremium)
    }
    
    func levelProgress(for levelId: Int) -> Double {
        progress.progress(for: levelId)
    }
    
    /// Brings every level in line with the tasks done so far.
    func apply(_ book: RoadmapTaskBook, isPremium: Bool) {
        var updated = progress
        for level in levels {
            book.keepWhatHappened(in: level)
            updated.record(book.progress(of: level, isPremium: isPremium), for: level.id, of: levels.count)
        }
        guard updated != progress else { return }
        progress = updated
        save()
    }

    /// Ticks a task or takes the tick back.
    func set(_ isDone: Bool, for task: LevelTask, in level: RoadmapLevel, book: RoadmapTaskBook, isPremium: Bool) {
        let before = book.progress(of: level, isPremium: isPremium)
        book.set(isDone, for: task)
        let after = book.progress(of: level, isPremium: isPremium)
        if isDone {
            progress.record(after, for: level.id, of: levels.count)
        } else {
            progress.takeBack(after, for: level.id, wasDone: before >= 1)
        }
        save()
    }
    
    func skipLevel(_ levelId: Int, isPremium: Bool) -> Bool {
        guard isPremium else { return false }
        guard levelId <= progress.currentLevel + 2 else { return false }
        
        progress.skippedLevels.insert(levelId)
        progress.completedAt[levelId] = Date()
        progress.open(levelId + 1, of: levels.count)
        
        save()
        return true
    }
    
    func seedFromOnboardingProfile(_ profile: UserProfile, firstWeekProgress: Double) -> Int {
        guard !defaults.bool(forKey: AccountScopedStorage.roadmapOnboardingSeededKey) else {
            return progress.currentLevel
        }

        let focusLevel = recommendedStartingLevel(for: profile)
        let hasMeaningfulProgress = !progress.completedLevels.isEmpty || overallProgress > 0.05

        if !hasMeaningfulProgress, focusLevel > 1 {
            for levelId in 1..<focusLevel {
                progress.completedLevels.insert(levelId)
                progress.completedAt[levelId] = Date()
                progress.levelProgress[levelId] = 1.0
            }
            progress.currentLevel = focusLevel
            progress.unlockedAt[focusLevel] = Date()
            progress.levelProgress[focusLevel] = max(progress.levelProgress[focusLevel] ?? 0, 0)
        } else {
            let onboardingProgress = min(0.35, max(0, firstWeekProgress) * 0.35)
            progress.levelProgress[1] = max(progress.levelProgress[1] ?? 0, onboardingProgress)
        }

        defaults.set(true, forKey: AccountScopedStorage.roadmapOnboardingSeededKey)
        save()
        NotificationCenter.default.post(name: .roadmapProgressUpdated, object: nil)
        return progress.currentLevel
    }
    
    func resetProgress() {
        progress = .empty
        save()
    }
    
    // MARK: - Computed Properties
    
    var currentLevel: RoadmapLevel? {
        levels.first { $0.id == progress.currentLevel }
    }
    
    var overallProgress: Double {
        guard !levels.isEmpty else { return 0 }
        return levels.reduce(0) { $0 + progress.progress(for: $1.id) } / Double(levels.count)
    }
    
    var nextMilestone: String {
        // The last level can be finished while an earlier one still has open tasks.
        let open = levels.filter { !progress.isFinished($0.id) }
        guard let current = open.first(where: { $0.id == progress.currentLevel }) ?? open.first else { return "roadmap.all_done".localized }
        let currentProgress = levelProgress(for: current.id)
        let remaining = Int((1.0 - currentProgress) * 100)
        return "roadmap.percent_to_complete".localized(with: remaining, current.title.localized)
    }
    
    // MARK: - Persistence
    
    private func save() {
        if let data = try? JSONEncoder().encode(progress) {
            defaults.set(data, forKey: storageKey)
        }
    }

    private func recommendedStartingLevel(for profile: UserProfile) -> Int {
        var level = 1

        if let arrivalDate = profile.arrivalDate {
            let days = Calendar.current.dateComponents([.day], from: arrivalDate, to: Date()).day ?? 0
            switch days {
            case 120...:
                level = max(level, 4)
            case 45...:
                level = max(level, 3)
            case 14...:
                level = max(level, 2)
            default:
                break
            }
        }

        if profile.hasChildren {
            level = max(level, 3)
        }
        if profile.goals.contains(.work) {
            level = max(level, 4)
        }

        // Settled residents (1+ year) start near the top of the base roadmap so
        // that the settled branch (taxes/career/family/permit) becomes primary.
        if profile.isSettledResident {
            level = max(level, max(1, levels.count - 1))
        }

        return min(level, levels.count)
    }

    /// Branch hint used by Home / Roadmap UI to choose between the "newcomer" base
    /// flow and the "settled" branch focused on recurring Swiss moments.
    enum Branch: String { case newcomer, settled }

    func activeBranch(for profile: UserProfile?) -> Branch {
        guard let profile else { return .newcomer }
        if profile.isSettledResident { return .settled }
        if !profile.lifeEvents.isEmpty { return .settled }
        if profile.permitType == .c { return .settled }
        return .newcomer
    }

    private func reloadForCurrentScope() {
        if let data = defaults.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(RoadmapProgress.self, from: data) {
            progress = saved
        } else {
            progress = .empty
        }
    }
}
