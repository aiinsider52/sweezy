import SwiftUI
import UIKit

// Checklists live inside the guide library as "step-by-step plans": a carousel in the
// library, a "continue" card for the plan in progress, and the steps right inside the guide.

extension Checklist {
    /// The guide topic a plan belongs to, so one topic filter covers guides and plans.
    var guideTopic: GuideCategory? {
        switch category {
        case .arrival: return .documents
        case .family: return .integration
        default: return GuideCategory(rawValue: category.rawValue)
        }
    }

    var orderedSteps: [ChecklistStep] { steps.sorted { $0.order < $1.order } }
}

/// Which steps of a plan are done. Shared by the library, the guide and the plan screen.
enum JourneyPlanProgress {
    static let versionKey = "checklist_progress_version"

    static func completed(_ checklist: Checklist, defaults: UserDefaults = .standard) -> Set<UUID> {
        let key = AccountScopedStorage.checklistCompletedKey(for: checklist.id)
        let values = defaults.array(forKey: key) as? [String] ?? []
        return Set(values.compactMap(UUID.init(uuidString:))).intersection(checklist.steps.map(\.id))
    }

    /// Moves saved ticks to the new ids of the same steps, for every account on this phone.
    /// `new` holds the same checklists and steps as `old`, in the same order.
    static func moveTicks(from old: [Checklist], to new: [Checklist], defaults: UserDefaults = .standard) {
        let savedKeys = defaults.dictionaryRepresentation().keys.filter { $0.hasSuffix(".completed") }
        var moved = false
        for (before, after) in zip(old, new) {
            let newIDs = Dictionary(zip(before.steps, after.steps).map { ($0.id, $1.id) }, uniquingKeysWith: { first, _ in first })
            let lasting = Set(after.steps.map(\.id))
            for key in savedKeys where key.hasSuffix(".checklist.\(before.id.uuidString).completed") {
                let saved = Set((defaults.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
                // An id that is neither old nor new belongs to an even earlier load; its step is unknown.
                let kept = Set(saved.compactMap { lasting.contains($0) ? $0 : newIDs[$0] })
                guard kept != saved else { continue }
                defaults.set(kept.map(\.uuidString), forKey: key)
                moved = true
            }
        }
        if moved { defaults.set(defaults.integer(forKey: versionKey) &+ 1, forKey: versionKey) }
    }

    static func nextStep(in checklist: Checklist, completed: Set<UUID>) -> ChecklistStep? {
        checklist.orderedSteps.first { !completed.contains($0.id) }
    }

    /// Ticks or unticks one step, saves it, and reports progress the same way everywhere.
    /// Returns the new set of completed steps.
    @MainActor
    @discardableResult
    static func toggle(_ step: ChecklistStep, in checklist: Checklist, appContainer: AppContainer) -> Set<UUID> {
        var done = completed(checklist)
        let wasDone = done.contains(step.id)
        if wasDone { done.remove(step.id) } else { done.insert(step.id) }

        let defaults = UserDefaults.standard
        defaults.set(done.map(\.uuidString), forKey: AccountScopedStorage.checklistCompletedKey(for: checklist.id))
        defaults.set(defaults.integer(forKey: versionKey) &+ 1, forKey: versionKey)
        appContainer.userStats.setChecklistActive(id: checklist.id, active: !done.isEmpty)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        guard !wasDone else { return done }
        EventBus.shared.emit(
            GamEvent(type: .checklistStepCompleted, metadata: ["entityId": step.id.uuidString, "stepId": step.id.uuidString])
        )
        appContainer.analytics.track("checklist_step_completed", properties: [
            "checklist_id": checklist.id.uuidString,
            "step_id": step.id.uuidString,
            "category": checklist.category.rawValue
        ])
        if done.count == checklist.steps.count {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            AppReviewManager.recordChecklistCompleted()
            EventBus.shared.emit(
                GamEvent(type: .checklistCompleted, metadata: ["entityId": checklist.id.uuidString, "checklistId": checklist.id.uuidString])
            )
            appContainer.analytics.track("checklist_completed", properties: [
                "checklist_id": checklist.id.uuidString,
                "category": checklist.category.rawValue
            ])
        }
        return done
    }
}

/// One capsule per step: the plan's progress at a glance.
struct JourneyPlanSegments: View {
    let total: Int
    let done: Int
    var onDark = false
    var height: CGFloat = 6

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<max(total, 1), id: \.self) { index in
                Capsule()
                    .fill(index < done ? doneColor : restColor)
                    .frame(height: height)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: done)
        // Every place that draws the segments also prints "x of y steps", which VoiceOver reads.
        .accessibilityHidden(true)
    }

    private var doneColor: Color { onDark ? JourneyVisual.lime : JourneyVisual.primaryText }
    private var restColor: Color { onDark ? Color.white.opacity(0.18) : JourneyVisual.softBorder }
}

/// Plan card for the library carousel. The plan in progress turns dark so it stands out.
struct JourneyPlanCard: View {
    let checklist: Checklist
    let done: Int
    let action: () -> Void

    private var total: Int { checklist.steps.count }
    private var nextStep: ChecklistStep? { JourneyPlanProgress.nextStep(in: checklist, completed: JourneyPlanProgress.completed(checklist)) }
    private var isActive: Bool { done > 0 && done < total }
    private var isComplete: Bool { total > 0 && done >= total }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    JourneyCategoryIcon(symbol: checklist.category.iconName, swatch: checklist.category.swatch, size: 40)
                    Spacer(minLength: 8)
                    statusChip
                }

                Spacer(minLength: 10)

                if let next = nextStep, !isComplete {
                    Label(next.title, systemImage: "arrow.turn.down.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isActive ? JourneyVisual.lime : JourneyVisual.kicker)
                        .lineLimit(1)
                        .padding(.bottom, 6)
                }

                Text(checklist.title)
                    .font(.system(size: 18, weight: .bold))
                    .tracking(-0.2)
                    .foregroundColor(isActive ? .white : JourneyVisual.primaryText)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                Text("journey.directory.checklists.steps_count".localized(with: done, total))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(isActive ? .white.opacity(0.62) : JourneyVisual.secondaryText)
                    .padding(.top, 6)

                JourneyPlanSegments(total: total, done: done, onDark: isActive)
                    .padding(.top, 12)
            }
            .padding(16)
            .frame(width: 250, height: 212, alignment: .topLeading)
            .background(isActive ? JourneyVisual.black : Theme.Colors.card, in: shape)
            .overlay(shape.stroke(isActive ? Color.white.opacity(0.08) : JourneyVisual.softBorder, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("directory.plan.\(checklist.id.uuidString)")
    }

    @ViewBuilder
    private var statusChip: some View {
        if isComplete {
            Label("journey.plan.complete_short".localized, systemImage: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.black)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(JourneyVisual.lime, in: Capsule())
        } else if isActive {
            Text("journey.directory.plans.in_progress".localized)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.black)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(JourneyVisual.lime, in: Capsule())
        } else {
            Label(checklist.estimatedDuration, systemImage: "clock")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
        }
    }
}

/// "Continue your plan": the next step of the plan in progress, one tap away.
struct JourneyContinuePlanCard: View {
    let checklist: Checklist
    let nextStep: ChecklistStep
    let done: Int
    let action: () -> Void

    private var total: Int { checklist.steps.count }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.14), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: total == 0 ? 0 : Double(done) / Double(total))
                        .stroke(JourneyVisual.lime, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(done)/\(total)")
                        .font(.system(size: 13, weight: .heavy).monospacedDigit())
                        .foregroundColor(.white)
                }
                .frame(width: 56, height: 56)

                VStack(alignment: .leading, spacing: 4) {
                    Text("journey.directory.plans.continue".localized.uppercased())
                        .font(.system(size: 10, weight: .black))
                        .tracking(0.9)
                        .foregroundColor(JourneyVisual.lime)
                    Text(nextStep.title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(checklist.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.6))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "arrow.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 40, height: 40)
                    .background(JourneyVisual.lime, in: Circle())
            }
            .padding(16)
            .background(JourneyVisual.black, in: shape)
            .overlay(shape.stroke(Color.white.opacity(0.08), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("directory.continuePlan")
    }
}

/// The plan inside a guide: tick steps while reading, or open the full plan.
struct JourneyInlinePlan: View {
    let checklist: Checklist

    @EnvironmentObject private var appContainer: AppContainer
    @AppStorage(JourneyPlanProgress.versionKey) private var progressVersion = 0
    @State private var completed: Set<UUID> = []

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    var body: some View {
        let steps = checklist.orderedSteps
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "checklist.checked")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JourneyVisual.lime)
                Text("journey.guide.plan.title".localized.uppercased())
                    .font(.system(size: 11, weight: .black))
                    .tracking(0.9)
                    .foregroundColor(JourneyVisual.lime)
                Spacer(minLength: 8)
                Text("\(completed.count)/\(steps.count)")
                    .font(.system(size: 13, weight: .heavy).monospacedDigit())
                    .foregroundColor(.white)
                    .contentTransition(.numericText(value: Double(completed.count)))
            }

            Text(checklist.title)
                .font(.system(size: 21, weight: .heavy))
                .tracking(-0.3)
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            Text("journey.guide.plan.subtitle".localized)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.62))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)

            JourneyPlanSegments(total: steps.count, done: completed.count, onDark: true)
                .padding(.top, 14)

            VStack(spacing: 0) {
                ForEach(steps) { step in
                    let isDone = completed.contains(step.id)
                    Button {
                        completed = JourneyPlanProgress.toggle(step, in: checklist, appContainer: appContainer)
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            ZStack {
                                Circle()
                                    .fill(isDone ? JourneyVisual.lime : Color.clear)
                                Circle()
                                    .stroke(isDone ? JourneyVisual.lime : Color.white.opacity(0.32), lineWidth: 2)
                                if isDone {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .black))
                                        .foregroundColor(.black)
                                }
                            }
                            .frame(width: 26, height: 26)

                            VStack(alignment: .leading, spacing: 3) {
                                Text(step.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(isDone ? .white.opacity(0.5) : .white)
                                    .strikethrough(isDone, color: .white.opacity(0.5))
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let time = step.estimatedTime, !isDone {
                                    Label(time, systemImage: "clock")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(.white.opacity(0.5))
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isDone ? .isSelected : [])

                    if step.id != steps.last?.id {
                        Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1).padding(.leading, 38)
                    }
                }
            }
            .padding(.top, 8)

            NavigationLink(destination: ChecklistDetailView(checklist: checklist)) {
                HStack(spacing: 8) {
                    Text("journey.guide.plan.open".localized)
                    Image(systemName: "arrow.right")
                }
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(JourneyVisual.lime, in: Capsule())
                .festiveSnow(cornerRadius: 25)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
            .padding(.top, 10)
        }
        .padding(18)
        .background(JourneyVisual.black, in: shape)
        .overlay(shape.stroke(Color.white.opacity(0.08), lineWidth: 1))
        .onAppear { completed = JourneyPlanProgress.completed(checklist) }
        .onChange(of: progressVersion) { _, _ in completed = JourneyPlanProgress.completed(checklist) }
        .accessibilityIdentifier("guide.inlinePlan")
    }
}

/// Hides the floating tab bar while a detail page is open. Pages can stack (a plan opened from a guide,
/// a place opened from a place), and the next page appears before the last one disappears, so a count
/// decides when the bar comes back instead of each page showing it on its own way out.
@MainActor
enum JourneyBottomBarVisibility {
    private static var hidingPages = 0

    static func pageAppeared() {
        hidingPages += 1
        NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: true)
    }

    static func pageDisappeared() {
        hidingPages = max(0, hidingPages - 1)
        NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: hidingPages > 0)
    }
}

extension View {
    func hidesJourneyBottomBar() -> some View {
        onAppear { JourneyBottomBarVisibility.pageAppeared() }
            .onDisappear { JourneyBottomBarVisibility.pageDisappeared() }
    }
}
