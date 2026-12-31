//
//  MountainRoadmapView.swift
//  sweezy
//
//  Mountain-themed roadmap visualization with 10 levels
//

import SwiftUI

/// The road map describes ten steps of life in Switzerland. In Germany and Austria the same buttons open My plan.
struct MountainRoadmapView: View {
    @EnvironmentObject private var appContainer: AppContainer

    private var country: ResidenceCountry {
        appContainer.userProfile?.country ?? ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland
    }

    var body: some View {
        if country == .switzerland { SwissRoadmapView() } else { MyPlanView() }
    }
}

private struct SwissRoadmapView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appContainer: AppContainer
    @StateObject private var roadmapService = RoadmapService()
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    
    @State private var selectedLevel: RoadmapLevel?
    @State private var isInFront = false
    
    private var isPremium: Bool { subscriptionManager.hasFreeExtras }
    
    var body: some View {
        ZStack {
            JourneyPhotoBackground(
                imageName: "swiss-moment-grindelwald",
                blurRadius: 1.5,
                darkness: 0.52
            )

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    topBar
                    headerSection
                    progressOverview
                    currentStageCard

                    HStack(alignment: .firstTextBaseline) {
                        Text("roadmap.chrome.full_route".localized)
                            .font(.system(size: 23, weight: .bold, design: .default))
                            .foregroundColor(JourneyVisual.primaryText)
                        Spacer()
                        Text("roadmap.chrome.stage_count".localized)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(JourneyVisual.secondaryText)
                    }

                    mountainPath
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 46)
            }
        }
        .navigationBarBackButtonHidden(true)
        .interactiveSwipeBackEnabled()
        .sheet(item: $selectedLevel, onDismiss: {
            // Pages opened inside a level show the tab bar again when they close; this page still hides it.
            if isInFront { NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: true) }
        }) { level in
            LevelDetailSheet(level: level, isPremium: isPremium, roadmapService: roadmapService)
                .environmentObject(appContainer)
        }
        // Refresh when background sync updates persisted progress
        .onReceive(NotificationCenter.default.publisher(for: .roadmapProgressUpdated)) { _ in
            roadmapService.refreshFromStorage()
        }
        .featureOnboarding(.roadmap)
        .hidesJourneyBottomBar()
        .onDisappear { isInFront = false }
        .onAppear {
            isInFront = true
            roadmapService.refreshFromStorage()
            roadmapService.apply(RoadmapTaskBook(app: appContainer), isPremium: isPremium)
        }
        .task { await subscriptionManager.load() }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 44, height: 44)
                    .background(.ultraThinMaterial.opacity(0.8))
                    .background(Theme.Colors.card)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
            }
            .accessibilityLabel("Назад".localized)
            .buttonStyle(.plain)

            Spacer()

            Text("roadmap.chrome.your_plan".localized)
                .font(.system(size: 10, weight: .bold))
                .tracking(1.3)
                .foregroundColor(JourneyVisual.secondaryText)

            Spacer()

            Image(systemName: "mountain.2.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.black)
                .frame(width: 40, height: 40)
                .background(JourneyVisual.lime)
                .clipShape(Circle())
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("roadmap.chrome.hero_title".localized)
                .font(.system(size: 35, weight: .bold, design: .default))
                .foregroundColor(JourneyVisual.primaryText)
                .lineSpacing(1)

            Text("roadmap.chrome.hero_subtitle".localized)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .frame(maxWidth: 310, alignment: .leading)
        }
    }

    private var progressOverview: some View {
        JourneyGlassPanel(cornerRadius: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("roadmap.chrome.overall_progress".localized)
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.8)
                            .foregroundColor(JourneyVisual.secondaryText)
                        Text(roadmapService.nextMilestone)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .lineLimit(2)
                    }

                    Spacer(minLength: 10)

                    Text("\(Int(roadmapService.overallProgress * 100))%")
                        .font(.system(size: 31, weight: .bold, design: .default))
                        .foregroundColor(Theme.Colors.textPrimary)
                        .monospacedDigit()
                }

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(JourneyVisual.softBorder)
                        Capsule()
                            .fill(JourneyVisual.lime)
                            .frame(width: max(geometry.size.width * roadmapService.overallProgress, roadmapService.overallProgress > 0 ? 12 : 0))
                    }
                }
                .frame(height: 7)

                HStack {
                    Label("roadmap.level_of_total_format".localized(with: roadmapService.progress.currentLevel), systemImage: "flag.fill")
                    Spacer()
                    Label((roadmapService.currentLevel?.estimatedDays ?? "").localized, systemImage: "clock")
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private var currentStageCard: some View {
        if let level = roadmapService.currentLevel {
            Button { selectedLevel = level } label: {
                ZStack(alignment: .bottomLeading) {
                    Theme.Colors.card

                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("roadmap.chrome.active_stage".localized)
                                .font(.system(size: 9, weight: .bold))
                                .tracking(0.9)
                                .foregroundColor(.black)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(JourneyVisual.lime)
                                .clipShape(Capsule())

                            Spacer()

                            Text("\(Int(roadmapService.levelProgress(for: level.id) * 100))%")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(JourneyVisual.primaryText)
                                .padding(.horizontal, 11)
                                .frame(height: 28)
                                .background(Theme.Colors.card)
                                .clipShape(Capsule())
                        }

                        Spacer()

                        Text("roadmap.chrome.step".localized(with: level.id))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(Theme.Colors.textPrimary)
                            .textCase(.uppercase)

                        Text(level.title.localized)
                            .font(.system(size: 27, weight: .bold, design: .default))
                            .foregroundColor(JourneyVisual.primaryText)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        HStack(spacing: 10) {
                            Label("roadmap.tasks_count_format".localized(with: level.tasks.count), systemImage: "checklist")
                            Label(level.estimatedDays.localized, systemImage: "clock")
                            Spacer()
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .padding(.top, 10)
                    }
                    .padding(16)
                }
                .frame(height: 190)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .stroke(JourneyVisual.softBorder, lineWidth: 1)
                )

            }
            .buttonStyle(.plain)
        }
    }

    private var mountainPath: some View {
        VStack(spacing: 10) {
            ForEach(roadmapService.levels) { level in
                LevelNode(
                    level: level,
                    status: roadmapService.status(for: level, isPremium: isPremium),
                    progress: roadmapService.levelProgress(for: level.id),
                    isPremium: isPremium,
                    isFirst: level.id == 1
                ) {
                    selectedLevel = level
                }
                .id(level.id)
            }
        }
    }
}

// MARK: - Level Node

struct LevelNode: View {
    let level: RoadmapLevel
    let status: LevelStatus
    let progress: Double
    let isPremium: Bool
    let isFirst: Bool
    let onTap: () -> Void

    private var isLocked: Bool { status == .locked }
    private var isActive: Bool { status == .inProgress }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 13) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(nodeFill)
                        .frame(width: 58, height: 64)

                    VStack(spacing: 4) {
                        Image(systemName: nodeIcon)
                            .font(.system(size: 17, weight: .semibold))
                        Text(String(format: "%02d", level.id))
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundColor(nodeForeground)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Text(level.title.localized)
                            .font(.system(size: 16, weight: .bold, design: .default))
                            .foregroundColor(isLocked ? JourneyVisual.primaryText : JourneyVisual.primaryText)
                            .lineLimit(1)

                        if isActive {
                            Text("roadmap.chrome.now".localized)
                                .font(.system(size: 8, weight: .bold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 7)
                                .frame(height: 19)
                                .background(JourneyVisual.lime)
                                .clipShape(Capsule())
                        }
                    }

                    Text(level.subtitle.localized)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.primaryText.opacity(isLocked ? 0.32 : 0.52))
                        .lineLimit(1)

                    HStack(spacing: 8) {
                        Text(statusText)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(statusForeground)

                        if !isLocked && status != .completed {
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(JourneyVisual.softBorder)
                                    Capsule()
                                        .fill(JourneyVisual.lime)
                                        .frame(width: max(geometry.size.width * progress, progress > 0 ? 6 : 0))
                                }
                            }
                            .frame(width: 58, height: 4)
                        }
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: isLocked ? "lock.fill" : "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText.opacity(isLocked ? 0.24 : 0.58))
            }
            .padding(12)
            .background(.ultraThinMaterial.opacity(isActive ? 0.88 : 0.7))
            .background(Color.black.opacity(isActive ? 0.36 : 0.24))
            .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 23, style: .continuous)
                    .stroke(isActive ? JourneyVisual.lime.opacity(0.72) : Color.white.opacity(0.14), lineWidth: isActive ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isLocked)
    }

    private var nodeFill: Color {
        switch status {
        case .completed: return JourneyVisual.lime
        case .inProgress: return Color.white
        case .available: return Color.white.opacity(0.12)
        case .locked: return Color.white.opacity(0.06)
        }
    }

    private var nodeForeground: Color {
        status == .completed || status == .inProgress ? .black : .white.opacity(isLocked ? 0.28 : 0.74)
    }

    private var nodeIcon: String {
        switch status {
        case .completed: return "checkmark"
        case .locked: return "lock.fill"
        case .inProgress, .available: return level.iconName
        }
    }

    private var statusText: String {
        switch status {
        case .completed: return "roadmap.chrome.completed".localized
        case .locked: return "roadmap.chrome.opens_later".localized
        case .inProgress: return "\(Int(progress * 100))% · \(level.estimatedDays.localized)"
        case .available: return "roadmap.chrome.can_start".localized(with: level.estimatedDays.localized)
        }
    }

    private var statusForeground: Color {
        status == .completed || isActive ? JourneyVisual.lime : .white.opacity(isLocked ? 0.28 : 0.5)
    }
}

// MARK: - Level Detail Sheet

/// One level: its tasks, each with a tick of its own, and the page the task leads to.
struct LevelDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @EnvironmentObject private var appContainer: AppContainer
    
    let level: RoadmapLevel
    let isPremium: Bool
    @ObservedObject var roadmapService: RoadmapService
    
    @State private var destination: RoadmapDestination?
    @State private var undo: PlanUndo?
    @State private var showPlusPaywall = false
    @State private var asksToSkip = false
    /// The ticks live in storage; this redraws the list after one changes.
    @State private var revision = 0

    private var status: LevelStatus { roadmapService.status(for: level, isPremium: isPremium) }
    private var book: RoadmapTaskBook { RoadmapTaskBook(app: appContainer) }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    headerSection
                    tasksSection
                    descriptionSection
                    tipsSection
                    actionsSection
                    Spacer(minLength: 40)
                }
                .padding()
            }
            .background(Color.clear)
            .navigationTitle(level.title.localized)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("common.close".localized) { dismiss() }
                }
            }
            .planUndoBar($undo)
            .journeyScreen(.alpine, darkness: 0.74)
            .navigationDestination(item: $destination) { RoadmapDestinationView(destination: $0) }
            // Also after coming back from a guide or a plan, which can finish a task by itself.
            .onAppear {
                roadmapService.apply(book, isPremium: isPremium)
                revision += 1
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .fullScreenCover(isPresented: $showPlusPaywall) { SubscriptionView(source: .home) }
        .alert("roadmap.chrome.skip_level_title".localized, isPresented: $asksToSkip) {
            Button("common.cancel".localized, role: .cancel) {}
            Button("roadmap.chrome.skip".localized) {
                if roadmapService.skipLevel(level.id, isPremium: isPremium) { dismiss() }
            }
        } message: {
            Text("roadmap.chrome.skip_level_message".localized)
        }
    }
    
    // MARK: - Tasks

    private var tasksSection: some View {
        let _ = revision
        let book = self.book
        let openTasks = level.tasks.filter { !isLocked($0) }
        let done = openTasks.filter { book.isDone($0, in: level) }.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("roadmap.chrome.level_tasks".localized)
                    .font(.headline)
                    .foregroundColor(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(done)/\(openTasks.count)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            EditorialProgressBar(value: openTasks.isEmpty ? 0 : Double(done) / Double(openTasks.count))
                .accessibilityHidden(true)
            Text(hint)
                .font(.caption)
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            
            ForEach(level.tasks) { task in
                let target = book.destination(of: task, language: AppLanguage.current.rawValue)
                TaskCard(
                    task: task,
                    isCompleted: book.isDone(task, in: level),
                    isLocked: isLocked(task),
                    opensPage: target != nil,
                    onTick: { tick(task) },
                    onOpen: { if let target { open(target, for: task) } else { tick(task) } },
                    onLockedTap: { showPlusPaywall = true }
                )
            }
        }
        .padding()
        .roadmapPanel()
    }

    /// What the ticks are for: the level is finished, the next one is open, or how much is missing.
    private var hint: String {
        if status == .completed { return "roadmap.level.finished".localized }
        return level.id < roadmapService.levels.count ? "roadmap.level.hint".localized : "roadmap.level.hint.last".localized
    }

    private func isLocked(_ task: LevelTask) -> Bool { task.isPremiumOnly && !isPremium }

    private func tick(_ task: LevelTask) {
        let book = self.book
        let isDone = !book.isDone(task, in: level)
        write(isDone, for: task)
        guard isDone else {
            undo = nil
            return
        }
        undo = PlanUndo(text: "plan.done.notice".localized(with: task.title.localized)) { write(false, for: task) }
        Celebration.fire()
        // Only the first tick is worth points; the plans and guides behind the other tasks bring their own.
        if task.type == .action { EventBus.shared.emit(GamEvent(type: .roadmapStageCompleted, metadata: ["entityId": task.id])) }
        appContainer.telemetry.retention(
            .roadmapTaskCompleted,
            source: "roadmap",
            meta: ["task_id": task.id, "action_id": task.targetId ?? "", "level": String(level.id)]
        )
    }

    private func write(_ isDone: Bool, for task: LevelTask) {
        roadmapService.set(isDone, for: task, in: level, book: book, isPremium: isPremium)
        revision += 1
    }

    private func open(_ target: RoadmapDestination, for task: LevelTask) {
        appContainer.telemetry.retention(
            .nextActionTapped,
            source: "roadmap",
            meta: ["task_id": task.id, "task_type": task.type.rawValue, "level": String(level.id)]
        )
        switch target {
        case .web(let url):
            openURL(url)
        case .places(let type):
            MapDeepLinkRouter.pendingFilter = type
            dismiss()
            // The map comes up under the closing sheet.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NotificationCenter.default.post(name: .switchTab, object: SwitchTabPayload(tab: 2))
            }
        default:
            destination = target
        }
    }
    
    // MARK: - Header
    private var headerSection: some View {
        HStack(spacing: 16) {
            Image(systemName: status == .completed ? "checkmark" : level.iconName)
                .font(.system(size: 30, weight: .semibold))
                .foregroundColor(.black)
                .frame(width: 76, height: 76)
                .background(JourneyVisual.lime, in: Circle())
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("roadmap.chrome.level_n".localized(with: level.id))
                        .font(.caption)
                        .foregroundColor(JourneyVisual.secondaryText)
                    
                    if Sales.isOpen, level.tasks.contains(where: { $0.isPremiumOnly }) {
                        Text("PLUS")
                            .font(.caption2.bold())
                            .foregroundColor(JourneyVisual.accentText)
                    }
                }
                
                Text(level.subtitle.localized)
                    .font(.headline)
                    .foregroundColor(JourneyVisual.primaryText)
                
                Text("roadmap.chrome.altitude".localized(with: level.altitude, level.estimatedDays.localized))
                    .font(.caption)
                    .foregroundColor(JourneyVisual.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
    
    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("roadmap.chrome.description".localized)
                .font(.headline)
                .foregroundColor(JourneyVisual.primaryText)
            
            Text(level.description.localized)
                .font(.body)
                .foregroundColor(JourneyVisual.secondaryText)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .roadmapPanel()
    }
    
    private var tipsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("roadmap.chrome.tips".localized)
                .font(.headline)
                .foregroundColor(JourneyVisual.primaryText)
            
            ForEach(level.tips + level.premiumTips, id: \.self) { tip in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "lightbulb.fill")
                        .foregroundColor(JourneyVisual.accentText)
                        .font(.caption)
                        .accessibilityHidden(true)
                    Text(tip.localized)
                        .font(.subheadline)
                        .foregroundColor(JourneyVisual.primaryText)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .roadmapPanel()
    }
    
    @ViewBuilder
    private var actionsSection: some View {
        let canSkip = isPremium && level.id <= roadmapService.progress.currentLevel + 2
        if canSkip, status == .inProgress || status == .available {
            Button { asksToSkip = true } label: {
                Label("roadmap.chrome.skip_level".localized, systemImage: "forward.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.Colors.card, in: Capsule())
                    .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
            .accessibilityIdentifier("roadmap.skip")
        }
    }
}

private extension View {
    func roadmapPanel() -> some View {
        background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
    }
}

// MARK: - Task Card

/// The circle ticks the task and takes the tick back; the rest of the row opens the page it is about.
struct TaskCard: View {
    let task: LevelTask
    let isCompleted: Bool
    let isLocked: Bool
    let opensPage: Bool
    let onTick: () -> Void
    let onOpen: () -> Void
    /// A Plus task for someone without Plus: show what unlocks it instead of a dead button.
    let onLockedTap: () -> Void
    
    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Button(action: isLocked ? onLockedTap : onTick) {
                Image(systemName: isLocked ? "lock.fill" : (isCompleted ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: isLocked ? 16 : 25, weight: .semibold))
                    .foregroundStyle(isCompleted ? Color.black : JourneyVisual.secondaryText, isCompleted ? JourneyVisual.lime : JourneyVisual.secondaryText)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((isCompleted ? "roadmap.task.untick" : "roadmap.task.tick").localized(with: task.title.localized))
            .accessibilityIdentifier("roadmap.task.\(task.id).tick")

            Button(action: isLocked ? onLockedTap : onOpen) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(task.title.localized)
                                .font(.subheadline.bold())
                                .foregroundColor(isLocked || isCompleted ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
                                .strikethrough(isCompleted, color: JourneyVisual.secondaryText)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            
                            if Sales.isOpen, task.isPremiumOnly {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundColor(JourneyVisual.accentStrong)
                            }
                        }
                        
                        Text(task.description.localized)
                            .font(.caption)
                            .foregroundColor(JourneyVisual.secondaryText)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    
                    Spacer(minLength: 4)
                    
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("+\(task.effectiveXPReward) XP")
                            .font(.caption2.bold())
                            .foregroundColor(JourneyVisual.secondaryText)
                        if opensPage && !isLocked {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundColor(JourneyVisual.secondaryText)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("roadmap.task.\(task.id)")
        }
        .padding(.vertical, 10)
        .padding(.leading, 4)
        .padding(.trailing, 12)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(isLocked ? 0.6 : 1)
    }
}

// MARK: - Preview

#Preview {
    MountainRoadmapView()
        .environmentObject(AppContainer())
}
