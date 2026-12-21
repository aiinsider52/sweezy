//
//  ChecklistsView.swift
//  sweezy
//
//  Redesigned: Hero progress, gamification, today's focus, timeline view, celebrations

import SwiftUI

struct ChecklistsView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @AppStorage("checklist_progress_version") private var checklistProgressVersion = 0
    @State private var selectedCategory: ChecklistCategory?
    @State private var viewMode: ViewMode = .list
    @Namespace private var animation
    
    enum ViewMode: String, CaseIterable {
        case list = "list"
        case timeline = "timeline"
        
        var icon: String {
            switch self {
            case .list: return "list.bullet"
            case .timeline: return "point.topleft.down.to.point.bottomright.curvepath"
            }
        }
    }
    
    private var allChecklists: [Checklist] {
        let locale = appContainer.currentLocale.identifier
        return appContainer.contentService.getChecklistsForLocale(locale)
    }
    
    private var filteredChecklists: [Checklist] {
        let all = allChecklists
        if let category = selectedCategory { return all.filter { $0.category == category } }
        return all
    }
    
    // Overall progress across all checklists
    private var overallProgress: (completed: Int, total: Int, percentage: Double) {
        var totalSteps = 0
        var completedSteps = 0
        for checklist in allChecklists {
            totalSteps += checklist.steps.count
            let key = AccountScopedStorage.checklistCompletedKey(for: checklist.id)
            if let saved = UserDefaults.standard.array(forKey: key) as? [String] {
                completedSteps += saved.count
            }
        }
        let percentage = totalSteps > 0 ? Double(completedSteps) / Double(totalSteps) : 0
        return (completedSteps, totalSteps, percentage)
    }
    
    // Today's recommended task
    private var todaysFocus: (checklist: Checklist, step: ChecklistStep)? {
        for checklist in allChecklists {
            let key = AccountScopedStorage.checklistCompletedKey(for: checklist.id)
            let completed = Set((UserDefaults.standard.array(forKey: key) as? [String] ?? []).compactMap { UUID(uuidString: $0) })
            if let nextStep = checklist.steps.sorted(by: { $0.order < $1.order }).first(where: { !completed.contains($0.id) }) {
                return (checklist, nextStep)
            }
        }
        return nil
    }
    
    // Streak calculation — використовуємо глобальний login-streak з GamificationService
    private var currentStreak: Int {
        appContainer.gamification.currentStreak()
    }
    
    var body: some View {
        let _ = checklistProgressVersion
        NavigationStack {
            ZStack {
                JourneyPhotoBackground(imageName: JourneyBackdrop.alpine.rawValue, blurRadius: 7, darkness: 0.66)
                
                ScrollView(showsIndicators: false) {
                    VStack(spacing: Theme.Spacing.lg) {
                        // Hero progress card
                        heroProgressCard
                        
                        // Streak & gamification bar
                        if currentStreak > 0 || appContainer.gamification.totalXP > 0 {
                            gamificationBar
                        }
                        
                        // Today's focus
                        if let focus = todaysFocus {
                            todaysFocusCard(focus.checklist, step: focus.step)
                        }
                        
                        // View mode toggle + category filters
                        filtersSection
                        
                        // Content based on view mode
                        if viewMode == .list {
                            listContent
                        } else {
                            timelineContent
                        }
                    }
                    .padding(.bottom, 100)
                }
            }
            .navigationTitle("Чек-листи".localized)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        ForEach(ViewMode.allCases, id: \.self) { mode in
                            Button {
                                withAnimation(.spring(response: 0.3)) { viewMode = mode }
                                haptic(.light)
                            } label: {
                                Label(mode == .list ? "Список".localized : "Timeline", systemImage: mode.icon)
                            }
                        }
                    } label: {
                        Image(systemName: viewMode.icon)
                            .foregroundColor(JourneyVisual.accentStrong)
                    }
                }
            }
            .refreshable {
                await appContainer.contentService.refreshContent()
                haptic(.light)
            }
        }
        .journeyScreen(.alpine, darkness: 0.66)
    }
    
    // MARK: - Hero Progress Card
    private var heroProgressCard: some View {
        let progress = overallProgress
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text("Ваш прогрес інтеграції".localized)
                    .font(.headline)
                Spacer(minLength: 12)
                Text("\(Int(progress.percentage * 100))%")
                    .font(.title.bold()).monospacedDigit()
            }
            ProgressView(value: progress.percentage)
                .tint(JourneyVisual.accentStrong)
            Text(progress.total == 0
                 ? "Обери чек-лист, щоб почати свій план".localized
                 : "%@ з %@ задач виконано".localized(with: "\(progress.completed)", "\(progress.total)"))
                .font(.subheadline)
                .foregroundStyle(JourneyVisual.secondaryText)
            if progress.total > 0 && progress.completed == progress.total {
                Label("Всі задачі виконано!".localized, systemImage: "checkmark.seal.fill")
                    .font(.subheadline.bold()).foregroundStyle(JourneyVisual.accentText)
            }
        }
        .foregroundStyle(JourneyVisual.primaryText)
        .padding(20)
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(JourneyVisual.softBorder))
        .padding(.horizontal, Theme.Spacing.md)
    }

    private var gamificationBar: some View {
        HStack(spacing: 16) {
            // Streak
            if currentStreak > 0 {
                HStack(spacing: 8) {
                    Text("🔥")
                        .font(.system(size: 20))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(currentStreak)")
                            .font(.system(size: 16, weight: .bold, design: .default))
                            .foregroundColor(Theme.Colors.textPrimary)
                        Text("днів".localized)
                            .font(.system(size: 10))
                            .foregroundColor(Theme.Colors.textSecondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
                .cornerRadius(16)
            }
            
            // XP
            HStack(spacing: 8) {
                Text("⭐")
                    .font(.system(size: 20))
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(appContainer.gamification.totalXP)")
                        .font(.system(size: 16, weight: .bold, design: .default))
                        .foregroundColor(Theme.Colors.textPrimary)
                    Text("XP")
                        .font(.system(size: 10))
                        .foregroundColor(Theme.Colors.textSecondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
            .cornerRadius(16)
            
            // Level
            HStack(spacing: 8) {
                Text("🏆")
                    .font(.system(size: 20))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Рівень %@".localized(with: "\(appContainer.gamification.level())"))
                        .font(.system(size: 14, weight: .bold, design: .default))
                        .foregroundColor(Theme.Colors.textPrimary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial)
            .cornerRadius(16)
            
            Spacer()
        }
        .padding(.horizontal, Theme.Spacing.md)
    }
    
    // MARK: - Today's Focus Card
    private func todaysFocusCard(_ checklist: Checklist, step: ChecklistStep) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "target")
                    .foregroundColor(JourneyVisual.accentStrong)
                Text("Фокус на сьогодні".localized)
                    .font(Theme.Typography.headline)
                    .foregroundColor(Theme.Colors.textPrimary)
                Spacer()
                Text("+10 XP")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.orange)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.15))
                    .cornerRadius(10)
            }
            
            HStack(spacing: 14) {
                // Icon
                ZStack {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(checklist.category.swiftUIColor.opacity(0.15))
                        .frame(width: 56, height: 56)
                    Image(systemName: checklist.category.iconName)
                        .font(.system(size: 24))
                        .foregroundColor(checklist.category.swiftUIColor)
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(step.title)
                        .font(Theme.Typography.subheadline)
                        .fontWeight(.semibold)
                        .foregroundColor(Theme.Colors.textPrimary)
                        .lineLimit(2)
                    
                    HStack(spacing: 8) {
                        Text(checklist.title)
                            .font(Theme.Typography.caption)
                            .foregroundColor(Theme.Colors.textSecondary)
                        
                        if let time = step.estimatedTime {
                            HStack(spacing: 4) {
                                Image(systemName: "clock")
                                    .font(.system(size: 10))
                                Text(time)
                                    .font(.system(size: 11))
                            }
                            .foregroundColor(Theme.Colors.textTertiary)
                        }
                    }
                }
                
                Spacer()
                
                // Complete button
                Button {
                    completeTask(checklist: checklist, step: step)
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 36))
                        .foregroundColor(JourneyVisual.accentStrong)
                }
                .accessibilityLabel("Позначити крок виконаним".localized)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial)
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(
                    LinearGradient(
                        colors: [Theme.Colors.accent.opacity(0.3), Theme.Colors.accentTurquoise.opacity(0.3)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        )
        .padding(.horizontal, Theme.Spacing.md)
    }
    
    // MARK: - Filters Section
    private var filtersSection: some View {
        VStack(spacing: 12) {
            // Category chips with counters
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    categoryChip(nil, count: allChecklists.count)
                    ForEach(ChecklistCategory.allCases, id: \.self) { cat in
                        let count = allChecklists.filter { $0.category == cat }.count
                        if count > 0 {
                            categoryChip(cat, count: count)
                        }
                    }
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
        }
    }
    
    private func categoryChip(_ category: ChecklistCategory?, count: Int) -> some View {
        let isSelected = selectedCategory == category
        let color = category?.swiftUIColor ?? JourneyVisual.accentText
        
        return Button {
            withAnimation(.spring(response: 0.3)) {
                selectedCategory = category
            }
            haptic(.light)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: category?.iconName ?? "square.grid.2x2")
                    .font(.system(size: 14, weight: .semibold))
                Text(category?.localizedName ?? "common.all".localized)
                    .font(Theme.Typography.subheadline)
                    .fontWeight(isSelected ? .semibold : .regular)
                
                // Counter badge
                Text("\(count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(isSelected ? color : Theme.Colors.textTertiary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(isSelected ? color.opacity(0.2) : Theme.Colors.chipBackground)
                    .cornerRadius(8)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(isSelected ? color.opacity(0.15) : Color.clear)
            .foregroundColor(isSelected ? color : Theme.Colors.textSecondary)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? color : Theme.Colors.chipBorder, lineWidth: isSelected ? 2 : 1)
            )
            .cornerRadius(14)
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - List Content
    private var listContent: some View {
        LazyVStack(spacing: 14) {
            if filteredChecklists.isEmpty {
                emptyState
            } else {
                ForEach(filteredChecklists) { checklist in
                    NavigationLink(destination: ChecklistDetailView(checklist: checklist)) {
                        ChecklistProgressCard(checklist: checklist)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
    }
    
    // MARK: - Timeline Content
    private var timelineContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(filteredChecklists.enumerated()), id: \.element.id) { index, checklist in
                TimelineChecklistRow(
                    checklist: checklist,
                    isFirst: index == 0,
                    isLast: index == filteredChecklists.count - 1
                )
            }
        }
        .padding(.horizontal, Theme.Spacing.md)
    }
    
    private var emptyState: some View {
        MascotEmptyState(
            title: "Немає чек-листів".localized,
            subtitle: "Спробуйте змінити фільтр категорії".localized,
            spot: .noResults
        )
        .padding(.vertical, 20)
    }
    
    // MARK: - Helpers
    private func completeTask(checklist: Checklist, step: ChecklistStep) {
        let key = AccountScopedStorage.checklistCompletedKey(for: checklist.id)
        var completed = Set((UserDefaults.standard.array(forKey: key) as? [String] ?? []))
        completed.insert(step.id.uuidString)
        UserDefaults.standard.set(Array(completed), forKey: key)
        checklistProgressVersion += 1
        
        // Gamification
        EventBus.shared.emit(GamEvent(type: .checklistStepCompleted, metadata: ["stepId": step.id.uuidString]))
        
        haptic(.success)
    }
    
    private func haptic(_ style: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(style)
    }
    
    private func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

// MARK: - Checklist Progress Card

private struct ChecklistProgressCard: View {
    let checklist: Checklist
    @AppStorage("checklist_progress_version") private var checklistProgressVersion = 0
    @State private var completedSteps: Set<UUID> = []
    @State private var isPressed = false
    
    private var storageKey: String { AccountScopedStorage.checklistCompletedKey(for: checklist.id) }
    
    init(checklist: Checklist) {
        self.checklist = checklist
        if let saved = UserDefaults.standard.array(forKey: storageKey) as? [String] {
            _completedSteps = State(initialValue: Set(saved.compactMap { UUID(uuidString: $0) }))
        }
    }
    
    private var completion: Double {
        guard !checklist.steps.isEmpty else { return 0 }
        return Double(completedSteps.count) / Double(checklist.steps.count)
    }
    
    private var isCompleted: Bool { completion >= 1.0 }
    private var isNotStarted: Bool { completedSteps.isEmpty }
    
    private var statusColor: Color {
        if isCompleted { return .green }
        if !isNotStarted { return checklist.category.swiftUIColor }
        return Color.gray.opacity(0.3)
    }

    var body: some View {
        let _ = checklistProgressVersion
        HStack(spacing: 0) {
            // Left status strip
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(statusColor)
                .frame(width: 5)
                .padding(.vertical, 8)
                .padding(.leading, 6)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    // Icon with status
                    ZStack {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(isCompleted ? Color.green.opacity(0.12) : checklist.category.swiftUIColor.opacity(0.12))
                            .frame(width: 54, height: 54)

                        if isCompleted {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 26))
                                .foregroundColor(.green)
                        } else {
                            Image(systemName: checklist.category.iconName)
                                .font(.system(size: 24))
                                .foregroundColor(checklist.category.swiftUIColor)
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(checklist.title)
                                .font(.system(size: 16, weight: .semibold, design: .default))
                                .foregroundColor(Theme.Colors.textPrimary)
                                .lineLimit(2)

                            Spacer()

                            if isCompleted {
                                completedBadge
                            } else if checklist.isNew {
                                newBadge
                            }
                        }

                        Text(checklist.description)
                            .font(Theme.Typography.caption)
                            .foregroundColor(Theme.Colors.textSecondary)
                            .lineLimit(2)

                        HStack(spacing: 12) {
                            Label(checklist.estimatedDuration, systemImage: "clock")
                            Label(checklist.difficulty.localizedName, systemImage: "speedometer")
                        }
                        .font(.system(size: 11))
                        .foregroundColor(Theme.Colors.textTertiary)
                    }
                }

                // Progress bar with glow
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(checklist.category.swiftUIColor.opacity(0.15))
                            .frame(height: 7)

                        RoundedRectangle(cornerRadius: 4)
                            .fill(
                                LinearGradient(
                                    colors: isCompleted
                                        ? [.green, .green.opacity(0.7)]
                                        : [checklist.category.swiftUIColor, checklist.category.swiftUIColor.opacity(0.7)],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: geo.size.width * completion, height: 7)
                            .shadow(color: (isCompleted ? Color.green : checklist.category.swiftUIColor).opacity(0.45), radius: 4, x: 0, y: 0)
                            .animation(.spring(response: 0.5), value: completion)
                    }
                }
                .frame(height: 7)

                // Bottom stats
                HStack {
                    HStack(spacing: 5) {
                        Image(systemName: isCompleted ? "checkmark.circle.fill" : "chart.bar.fill")
                            .font(.system(size: 12))
                            .foregroundColor(isCompleted ? .green : checklist.category.swiftUIColor)
                        Text(isCompleted ? "Завершено".localized : "\(Int(completion * 100))%")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(isCompleted ? .green : Theme.Colors.textSecondary)
                    }

                    Spacer()

                    Text("%@/%@ кроків".localized(with: "\(completedSteps.count)", "\(checklist.steps.count)"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.Colors.textSecondary)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.Colors.textTertiary)
                        .padding(.leading, 6)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
        }
        .background(.ultraThinMaterial)
        .cornerRadius(18)
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(
                    isCompleted
                        ? Color.green.opacity(0.35)
                        : (isNotStarted ? Theme.Colors.chipBorder : checklist.category.swiftUIColor.opacity(0.25)),
                    lineWidth: isCompleted ? 1.5 : 1
                )
        )
        .scaleEffect(isPressed ? 0.97 : 1)
        .animation(.spring(response: 0.3), value: isPressed)
        .onLongPressGesture(minimumDuration: .infinity, pressing: { isPressed = $0 }, perform: {})
        .onAppear { reloadCompletedSteps() }
        .onChange(of: checklistProgressVersion) { _, _ in reloadCompletedSteps() }
        .onReceive(EventBus.shared.publisher) { event in
            switch event.type {
            case .checklistStepCompleted, .checklistCompleted:
                reloadCompletedSteps()
            default:
                break
            }
        }
    }

    private func reloadCompletedSteps() {
        if let saved = UserDefaults.standard.array(forKey: storageKey) as? [String] {
            completedSteps = Set(saved.compactMap { UUID(uuidString: $0) })
        } else {
            completedSteps = []
        }
    }
    
    private var completedBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.seal.fill")
            Text("Готово".localized)
        }
        .font(.system(size: 10, weight: .bold))
        .foregroundColor(JourneyVisual.primaryText)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.green)
        .cornerRadius(8)
    }
    
    private var newBadge: some View {
        Text("NEW")
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(JourneyVisual.primaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.red)
            .cornerRadius(8)
    }
}

// MARK: - Timeline Checklist Row

private struct TimelineChecklistRow: View {
    let checklist: Checklist
    let isFirst: Bool
    let isLast: Bool
    @AppStorage("checklist_progress_version") private var checklistProgressVersion = 0
    @State private var completedSteps: Set<UUID> = []
    private var storageKey: String { AccountScopedStorage.checklistCompletedKey(for: checklist.id) }
    
    init(checklist: Checklist, isFirst: Bool, isLast: Bool) {
        self.checklist = checklist
        self.isFirst = isFirst
        self.isLast = isLast
        if let saved = UserDefaults.standard.array(forKey: storageKey) as? [String] {
            _completedSteps = State(initialValue: Set(saved.compactMap { UUID(uuidString: $0) }))
        }
    }
    
    private var completion: Double {
        guard !checklist.steps.isEmpty else { return 0 }
        return Double(completedSteps.count) / Double(checklist.steps.count)
    }
    
    private var isCompleted: Bool { completion >= 1.0 }
    private var isInProgress: Bool { !completedSteps.isEmpty && completion < 1.0 }
    
    var body: some View {
        let _ = checklistProgressVersion
        HStack(alignment: .top, spacing: 16) {
            // Timeline line + dot
            VStack(spacing: 0) {
                if !isFirst {
                    Rectangle()
                        .fill(isCompleted || isInProgress ? Theme.Colors.accentTurquoise : Theme.Colors.chipBorder)
                        .frame(width: 3, height: 20)
                }
                
                ZStack {
                    Circle()
                        .fill(isCompleted ? Color.green : (isInProgress ? Theme.Colors.accentTurquoise : Theme.Colors.chipBackground))
                        .frame(width: 24, height: 24)
                    
                    if isCompleted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                    } else if isInProgress {
                        Circle()
                            .fill(.white)
                            .frame(width: 8, height: 8)
                    } else {
                        Circle()
                            .stroke(Theme.Colors.chipBorder, lineWidth: 2)
                            .frame(width: 20, height: 20)
                    }
                }
                
                if !isLast {
                    Rectangle()
                        .fill(isCompleted ? Theme.Colors.accentTurquoise : Theme.Colors.chipBorder)
                        .frame(width: 3)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 24)
            
            // Content card
            NavigationLink(destination: ChecklistDetailView(checklist: checklist)) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(checklist.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Theme.Colors.textPrimary)
                        
                        Spacer()
                        
                        Text("\(completedSteps.count)/\(checklist.steps.count)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(isCompleted ? .green : Theme.Colors.textSecondary)
                    }
                    
                    Text(checklist.description)
                        .font(Theme.Typography.caption)
                        .foregroundColor(Theme.Colors.textSecondary)
                        .lineLimit(2)
                    
                    // Mini progress bar
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Theme.Colors.chipBorder)
                                .frame(height: 4)
                            
                            RoundedRectangle(cornerRadius: 2)
                                .fill(isCompleted ? Color.green : checklist.category.swiftUIColor)
                                .frame(width: geo.size.width * completion, height: 4)
                        }
                    }
                    .frame(height: 4)
                }
                .padding(14)
                .background(.ultraThinMaterial)
                .cornerRadius(16)
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .stroke(isInProgress ? checklist.category.swiftUIColor.opacity(0.4) : Theme.Colors.chipBorder, lineWidth: isInProgress ? 2 : 1)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 8)
        .onAppear { reloadCompletedSteps() }
        .onChange(of: checklistProgressVersion) { _, _ in reloadCompletedSteps() }
        .onReceive(EventBus.shared.publisher) { event in
            switch event.type {
            case .checklistStepCompleted, .checklistCompleted:
                reloadCompletedSteps()
            default:
                break
            }
        }
    }

    private func reloadCompletedSteps() {
        if let saved = UserDefaults.standard.array(forKey: storageKey) as? [String] {
            completedSteps = Set(saved.compactMap { UUID(uuidString: $0) })
        } else {
            completedSteps = []
        }
    }
}

// MARK: - Checklist Detail View (step-by-step plan)

struct ChecklistDetailView: View {
    let checklist: Checklist
    @EnvironmentObject private var appContainer: AppContainer
    @Environment(\.dismiss) private var dismiss
    @AppStorage(JourneyPlanProgress.versionKey) private var checklistProgressVersion = 0
    @State private var completedSteps: Set<UUID> = []
    @State private var expandedSteps: Set<UUID> = []
    @State private var showCelebration = false
    @State private var showXPToast = false
    @State private var earnedXP = 0

    private var sortedSteps: [ChecklistStep] { checklist.orderedSteps }
    private var completion: Double {
        guard !checklist.steps.isEmpty else { return 0 }
        return Double(completedSteps.count) / Double(checklist.steps.count)
    }
    private var nextStep: ChecklistStep? { JourneyPlanProgress.nextStep(in: checklist, completed: completedSteps) }

    init(checklist: Checklist) {
        self.checklist = checklist
        _completedSteps = State(initialValue: JourneyPlanProgress.completed(checklist))
    }

    /// The guide that explains this plan: the one that names it, else one on the same topic.
    private var relatedGuide: Guide? {
        let guides = appContainer.contentService.getGuidesForLocale(appContainer.currentLocale.identifier)
        let id = checklist.id.uuidString.lowercased()
        if let named = guides.first(where: { $0.relatedChecklistId?.lowercased() == id }) { return named }
        guard let topic = checklist.guideTopic else { return nil }
        return guides.filter { $0.category == topic }.max { $0.priority < $1.priority }
    }

    var body: some View {
        ZStack(alignment: .top) {
            JourneyVisual.pageBackground.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    topBar
                    heroCard
                    if let nextStep {
                        nextStepCard(nextStep)
                    } else if !checklist.steps.isEmpty {
                        doneCard
                    }
                    stepsSection
                    if let relatedGuide {
                        guideLink(relatedGuide)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 120)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .interactiveSwipeBackEnabled()
        .hidesJourneyBottomBar()
        .onAppear {
            reloadCompletedSteps()
            appContainer.userStats.setChecklistActive(id: checklist.id, active: !completedSteps.isEmpty)
        }
        .onChange(of: checklistProgressVersion) { _, _ in
            reloadCompletedSteps()
        }
        .overlay(alignment: .center) {
            if showCelebration {
                CelebrationOverlay()
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .overlay(alignment: .top) {
            if showXPToast {
                xpToast
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: completion) { old, new in
            guard new >= 1.0 && old < 1.0 else { return }
            earnedXP = GamificationXP.value(for: .checklistCompleted)
            withAnimation(.spring()) { showCelebration = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                withAnimation { showCelebration = false }
            }
        }
        .accessibilityIdentifier("checklist.detail.screen")
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 46, height: 46)
                    .background(Theme.Colors.card, in: Circle())
                    .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("common.back".localized)

            Spacer()

            ShareLink(item: shareText) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(width: 46, height: 46)
                    .background(Theme.Colors.card, in: Circle())
                    .overlay(Circle().stroke(JourneyVisual.softBorder, lineWidth: 1))
            }
            .accessibilityLabel("common.share".localized)
        }
        .padding(.top, 8)
    }

    /// Dark plan cover: topic, title, a big step counter and one capsule per step.
    private var heroCard: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: checklist.category.iconName)
                    .font(.system(size: 11, weight: .bold))
                Text(checklist.category.localizedName.uppercased())
                    .font(.system(size: 11, weight: .black))
                    .tracking(0.8)
                    .lineLimit(1)
            }
            .foregroundColor(JourneyVisual.lime)

            Text(checklist.title)
                .font(.system(size: 28, weight: .heavy))
                .tracking(-0.5)
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            if !checklist.description.isEmpty {
                Text(checklist.description)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white.opacity(0.68))
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(completedSteps.count)")
                    .font(.system(size: 54, weight: .heavy).monospacedDigit())
                    .foregroundColor(JourneyVisual.lime)
                    .contentTransition(.numericText(value: Double(completedSteps.count)))
                Text("/ \(checklist.steps.count)")
                    .font(.system(size: 22, weight: .bold).monospacedDigit())
                    .foregroundColor(.white.opacity(0.5))
                Spacer()
                Text("\(Int(completion * 100))%")
                    .font(.system(size: 15, weight: .heavy).monospacedDigit())
                    .foregroundColor(.white)
                    .contentTransition(.numericText(value: completion))
            }
            .padding(.top, 18)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("journey.directory.checklists.steps_count".localized(with: completedSteps.count, checklist.steps.count))

            JourneyPlanSegments(total: checklist.steps.count, done: completedSteps.count, onDark: true, height: 8)
                .padding(.top, 6)

            HStack(spacing: 8) {
                heroPill(checklist.estimatedDuration, icon: "clock")
                heroPill(checklist.difficulty.localizedName, icon: "speedometer")
            }
            .padding(.top, 16)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.black, in: shape)
        .overlay(shape.stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func heroPill(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white.opacity(0.86))
            .lineLimit(1)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(Color.white.opacity(0.1), in: Capsule())
    }

    /// The one thing to do now, big enough to act on without reading the whole list.
    private func nextStepCard(_ step: ChecklistStep) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let number = (sortedSteps.firstIndex(of: step) ?? 0) + 1
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("journey.plan.next_step".localized.uppercased())
                    .font(.system(size: 11, weight: .black))
                    .tracking(0.9)
                    .foregroundColor(.black.opacity(0.6))
                Spacer()
                Text("\(number)/\(checklist.steps.count)")
                    .font(.system(size: 12, weight: .heavy).monospacedDigit())
                    .foregroundColor(.black.opacity(0.6))
            }

            Text(step.title)
                .font(.system(size: 21, weight: .heavy))
                .tracking(-0.3)
                .foregroundColor(.black)
                .fixedSize(horizontal: false, vertical: true)

            if !step.description.isEmpty {
                Text(step.description)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.black.opacity(0.72))
                    .lineSpacing(2)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button { toggleStep(step) } label: {
                    Label("journey.plan.mark_done".localized, systemImage: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(JourneyVisual.lime)
                        .padding(.horizontal, 20)
                        .frame(height: 48)
                        .background(JourneyVisual.black, in: Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .medium))
                .accessibilityIdentifier("checklist.detail.markNext")

                if let time = step.estimatedTime {
                    Label(time, systemImage: "clock")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.black.opacity(0.62))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.lime, in: shape)
        .transition(.opacity.combined(with: .scale(scale: 0.98)))
        .id(step.id)
    }

    private var doneCard: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return HStack(spacing: 14) {
            Image(systemName: "checkmark")
                .font(.system(size: 20, weight: .black))
                .foregroundColor(JourneyVisual.lime)
                .frame(width: 52, height: 52)
                .background(JourneyVisual.black, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("journey.plan.all_done".localized)
                    .font(.system(size: 19, weight: .heavy))
                    .foregroundColor(.black)
                Text("journey.directory.checklists.steps_count".localized(with: completedSteps.count, checklist.steps.count))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.black.opacity(0.62))
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(JourneyVisual.lime, in: shape)
    }

    private var stepsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("journey.plan.all_steps".localized)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)

                Spacer()

                let stepXP = GamificationXP.value(for: .checklistStepCompleted)
                Text("+%@ XP за крок".localized(with: "\(stepXP)"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(JourneyVisual.lime, in: Capsule())
            }
            .padding(.bottom, 12)

            ForEach(Array(sortedSteps.enumerated()), id: \.element.id) { index, step in
                StepCard(
                    step: step,
                    stepNumber: index + 1,
                    isFirst: index == 0,
                    isLast: index == sortedSteps.count - 1,
                    isCompleted: completedSteps.contains(step.id),
                    isExpanded: expandedSteps.contains(step.id),
                    categoryColor: checklist.category.swiftUIColor,
                    onToggle: { toggleStep(step) },
                    onExpand: {
                        withAnimation(.spring(response: 0.3)) {
                            if expandedSteps.contains(step.id) {
                                expandedSteps.remove(step.id)
                            } else {
                                expandedSteps.insert(step.id)
                            }
                        }
                    }
                )
            }
            .padding(.horizontal, -Theme.Spacing.md)
        }
    }

    private func guideLink(_ guide: Guide) -> some View {
        NavigationLink(destination: GuideDetailView(guide: guide)) {
            HStack(spacing: 14) {
                Color.clear
                    .frame(width: 58, height: 58)
                    .overlay { JourneyRemoteImage(url: guide.coverURL, fallbackAsset: guide.coverAsset) }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text("journey.plan.read_guide".localized.uppercased())
                        .font(.system(size: 10, weight: .black))
                        .tracking(0.8)
                        .foregroundColor(JourneyVisual.kicker)
                    Text(guide.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                    Text("journey.directory.reading_time_minutes".localized(with: guide.estimatedReadingTime))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
            }
            .padding(14)
            .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
    }

    private var shareText: String {
        ([checklist.title] + sortedSteps.enumerated().map { "\($0.offset + 1). \($0.element.title)" })
            .joined(separator: "\n")
    }

    private var xpToast: some View {
        HStack(spacing: 8) {
            Image(systemName: "star.fill")
                .font(.system(size: 16))
                .foregroundColor(.yellow)
            Text("+\(earnedXP) XP")
                .font(.system(size: 15, weight: .bold, design: .default))
                .foregroundColor(Theme.Colors.textPrimary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .cornerRadius(20)
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(
                    LinearGradient(colors: [.yellow.opacity(0.5), .orange.opacity(0.5)], startPoint: .leading, endPoint: .trailing),
                    lineWidth: 1
                )
        )
        .padding(.top, 60)
    }

    private func toggleStep(_ step: ChecklistStep) {
        let wasCompleted = completedSteps.contains(step.id)
        let updated = JourneyPlanProgress.toggle(step, in: checklist, appContainer: appContainer)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
            completedSteps = updated
        }
        guard !wasCompleted else { return }
        earnedXP = GamificationXP.value(for: .checklistStepCompleted)
        withAnimation { showXPToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation { showXPToast = false }
        }
    }

    private func reloadCompletedSteps() {
        completedSteps = JourneyPlanProgress.completed(checklist)
    }
}

// MARK: - Step Card (Timeline style)

private struct StepCard: View {
    let step: ChecklistStep
    let stepNumber: Int
    let isFirst: Bool
    let isLast: Bool
    let isCompleted: Bool
    let isExpanded: Bool
    let categoryColor: Color
    var onToggle: () -> Void
    var onExpand: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // Timeline column
            VStack(spacing: 0) {
                // Top connector line
                Rectangle()
                    .fill(
                        isFirst ? Color.clear
                        : (isCompleted ? categoryColor.opacity(0.5) : Theme.Colors.chipBorder)
                    )
                    .frame(width: 2, height: 18)

                // Step circle (tap to toggle)
                Button(action: onToggle) {
                    ZStack {
                        Circle()
                            .fill(isCompleted ? JourneyVisual.lime : Theme.Colors.card)
                            .frame(width: 34, height: 34)
                            .shadow(color: isCompleted ? JourneyVisual.lime.opacity(0.4) : .clear, radius: 4, x: 0, y: 2)

                        Circle()
                            .stroke(isCompleted ? JourneyVisual.accentStrong : JourneyVisual.softBorder, lineWidth: 2)
                            .frame(width: 34, height: 34)

                        if isCompleted {
                            Image(systemName: "checkmark")
                                .font(.system(size: 13, weight: .black))
                                .foregroundColor(.black)
                        } else {
                            Text("\(stepNumber)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Theme.Colors.textTertiary)
                        }
                    }
                }
                .accessibilityLabel(isCompleted ? "Скасувати виконання".localized : "Виконати крок".localized)
                .accessibilityHint(step.title)

                // Bottom connector line (fills remaining space)
                if !isLast {
                    Rectangle()
                        .fill(isCompleted ? JourneyVisual.lime : JourneyVisual.softBorder)
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                        .padding(.top, 0)
                }
            }
            .frame(width: 34)
            .padding(.leading, Theme.Spacing.md)

            // Card content
            VStack(alignment: .leading, spacing: 0) {
                // Main row
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(isCompleted ? Theme.Colors.textTertiary : Theme.Colors.textPrimary)
                            .strikethrough(isCompleted, color: Theme.Colors.textTertiary)

                        HStack(spacing: 10) {
                            if let time = step.estimatedTime {
                                Label(time, systemImage: "clock")
                                    .foregroundColor(Theme.Colors.textTertiary)
                            }
                            if step.isOptional {
                                Text("Опціонально".localized)
                                    .foregroundColor(JourneyVisual.secondaryText)
                            }
                        }
                        .font(.system(size: 11))
                    }

                    Spacer()

                    if !isCompleted {
                        Text("+\(GamificationXP.value(for: .checklistStepCompleted))")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(JourneyVisual.accentText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(JourneyVisual.lime.opacity(0.18), in: Capsule())
                    }

                    if !step.description.isEmpty || !step.links.isEmpty || !step.tips.isEmpty {
                        Button(action: onExpand) {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(categoryColor)
                                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                                .animation(.spring(response: 0.3), value: isExpanded)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, isExpanded ? 8 : 14)

                // Expanded content
                if isExpanded {
                    VStack(alignment: .leading, spacing: 12) {
                        if !step.description.isEmpty {
                            Text(step.description)
                                .font(Theme.Typography.caption)
                                .foregroundColor(Theme.Colors.textSecondary)
                        }

                        if !step.tips.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Label("Поради".localized, systemImage: "lightbulb.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Theme.Colors.textPrimary)

                                ForEach(step.tips, id: \.self) { tip in
                                    HStack(alignment: .top, spacing: 8) {
                                        Circle()
                                            .fill(categoryColor)
                                            .frame(width: 5, height: 5)
                                            .padding(.top, 5)
                                        Text(tip)
                                            .font(Theme.Typography.caption)
                                            .foregroundColor(Theme.Colors.textSecondary)
                                    }
                                }
                            }
                        }

                        if !step.links.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Корисні посилання".localized, systemImage: "link")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Theme.Colors.textPrimary)

                                ForEach(step.links) { link in
                                    Button {
                                        if let url = URL(string: link.url) {
                                            UIApplication.shared.open(url)
                                        }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Text(link.title)
                                                .font(.system(size: 13))
                                            Spacer()
                                            Image(systemName: "arrow.up.right")
                                                .font(.system(size: 10))
                                        }
                                        .foregroundColor(categoryColor)
                                        .padding(10)
                                        .background(categoryColor.opacity(0.08))
                                        .cornerRadius(10)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        isCompleted ? categoryColor.opacity(0.25) : Theme.Colors.chipBorder,
                        lineWidth: 1
                    )
            )
            .padding(.leading, 14)
            .padding(.trailing, Theme.Spacing.md)
        }
        .padding(.bottom, isLast ? 0 : 4)
    }
}

// MARK: - Celebration Overlay

private struct CelebrationOverlay: View {
    @State private var isAnimating = false
    
    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            
            VStack(spacing: 24) {
                ZStack {
                    // Glow
                    Circle()
                        .fill(Color.green.opacity(0.3))
                        .frame(width: 140, height: 140)
                        .blur(radius: 20)
                        .scaleEffect(isAnimating ? 1.2 : 0.8)
                        .animation(.easeInOut(duration: 1).repeatForever(autoreverses: true), value: isAnimating)
                    
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.green, .green.opacity(0.7)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 100, height: 100)
                        .scaleEffect(isAnimating ? 1 : 0.1)
                        .animation(.spring(response: 0.5, dampingFraction: 0.6), value: isAnimating)
                    
                    Image(systemName: "checkmark")
                        .font(.system(size: 50, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .scaleEffect(isAnimating ? 1 : 0.1)
                        .animation(.spring(response: 0.5, dampingFraction: 0.6).delay(0.1), value: isAnimating)
                }
                
                VStack(spacing: 8) {
                    Text("🎉 Вітаємо!".localized)
                        .font(.system(size: 28, weight: .bold, design: .default))
                        .foregroundColor(JourneyVisual.primaryText)
                    
                    Text("Чек-лист завершено!".localized)
                        .font(Theme.Typography.body)
                        .foregroundColor(JourneyVisual.secondaryText)
                    
                    HStack(spacing: 6) {
                        Text("⭐")
                        Text("+100 XP")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(.yellow)
                    }
                    .padding(.top, 8)
                }
            }
        }
        .onAppear { isAnimating = true }
    }
}

#Preview {
    ChecklistsView()
        .environmentObject(AppContainer())
        .environmentObject(AppLockManager())
}
