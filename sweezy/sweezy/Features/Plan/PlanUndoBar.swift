import SwiftUI

/// "Done: … / Undo" shown for a few seconds after a tick, so a wrong tap costs nothing.
struct PlanUndo: Identifiable {
    let id = UUID()
    let text: String
    let undo: () -> Void
}

private struct PlanUndoBar: ViewModifier {
    @Binding var notice: PlanUndo?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let notice {
                    HStack(spacing: 14) {
                        Text(notice.text)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button {
                            notice.undo()
                            self.notice = nil
                        } label: {
                            Text("jobs.fit.undo".localized)
                                .font(.system(size: 15, weight: .heavy))
                                .foregroundColor(JourneyVisual.lime)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityIdentifier("plan.undo")
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
                    .frame(minHeight: 54)
                    .background(JourneyVisual.black, in: RoundedRectangle(cornerRadius: 27, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 27, style: .continuous).strokeBorder(Color.white.opacity(0.14), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .task(id: notice.id) {
                        UIAccessibility.post(notification: .announcement, argument: notice.text)
                        // With VoiceOver it takes longer to reach the button.
                        try? await Task.sleep(for: .seconds(UIAccessibility.isVoiceOverRunning ? 15 : 6))
                        guard !Task.isCancelled, self.notice?.id == notice.id else { return }
                        self.notice = nil
                    }
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: notice?.id)
    }
}

extension View {
    func planUndoBar(_ notice: Binding<PlanUndo?>) -> some View { modifier(PlanUndoBar(notice: notice)) }
}

extension AppContainer {
    /// Ticks a line of the plan and returns what takes the tick back.
    func complete(_ deadline: LifeDeadline) -> PlanUndo {
        if let taskID = LifeAdminService.firstWeekTaskID(from: deadline.id) {
            firstWeekService.toggle(taskID)
        } else {
            lifeAdmin.setDeadlineCompleted(deadline.id, completed: true)
        }
        return PlanUndo(text: "plan.done.notice".localized(with: deadline.title)) { [weak self] in
            guard let self else { return }
            guard let taskID = LifeAdminService.firstWeekTaskID(from: deadline.id) else {
                return self.lifeAdmin.setDeadlineCompleted(deadline.id, completed: false)
            }
            if self.firstWeekService.tasks.contains(where: { $0.id == taskID && $0.isDone }) { self.firstWeekService.toggle(taskID) }
        }
    }
}
