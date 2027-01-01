//
//  RoadmapSyncService.swift
//  sweezy
//
//  Keeps Roadmap progress in sync with user activity (guides, checklists),
//  persists updates to UserDefaults and broadcasts lightweight notifications
//  so UI can refresh without heavy bindings.
//

import Foundation
import Combine
import SwiftUI

extension Notification.Name {
    static let roadmapProgressUpdated = Notification.Name("roadmap.progress.updated")
}

@MainActor
final class RoadmapSyncService: ObservableObject {
    private unowned let app: AppContainer
    private var cancellables = Set<AnyCancellable>()
    
    init(app: AppContainer) {
        self.app = app
        setupBindings()
        
        // Initial sync on launch (after content loads lazily)
        // Delay a bit to avoid doing work during first frame
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            Task { @MainActor in
                await self?.recalculateProgress()
            }
        }
    }
    
    private func setupBindings() {
        // React to gamification events
        EventBus.shared.publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                guard let self else { return }
                switch event.type {
                case .guideReadCompleted, .checklistCompleted:
                    self.scheduleRecalc()
                default:
                    break
                }
            }
            .store(in: &cancellables)
        
        // React to UserStats changes (debounced)
        app.userStats.$lastUpdated
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.scheduleRecalc()
            }
            .store(in: &cancellables)
    }
    
    private var pendingWork: DispatchWorkItem?
    private func scheduleRecalc() {
        pendingWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                await self?.recalculateProgress()
            }
        }
        pendingWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }
    
    private func broadcastUpdate() {
        NotificationCenter.default.post(name: .roadmapProgressUpdated, object: nil)
    }
    
    // MARK: - Recalc
    private func recalculateProgress() async {
        // The page keeps its own copy of the service; both read and write the same saved progress.
        RoadmapService().apply(RoadmapTaskBook(app: app), isPremium: SubscriptionManager.shared.hasFreeExtras)
        
        // Notify UI to refresh its local in-memory copy
        broadcastUpdate()
    }
}


