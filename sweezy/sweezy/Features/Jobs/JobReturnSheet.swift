import SwiftUI

/// Asked after the page of an employer. The app never says "sent" by itself.
struct JobReturnSheet: View {
    @ObservedObject var store: JobsStore
    var onAnswer: (JobsStore.PendingAnswer) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 420
    @State private var isAnswering = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 8) {
                    Text("jobs.return.title".localized).jobsTitle(30)
                    Spacer(minLength: 0)
                    PaperworkMascot(pose: .welcome, size: 84)
                }
                if let pending = store.pendingOutside {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pending.title).jobsFont(18, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText)
                        if let company = pending.company, !company.isEmpty {
                            Text(company).jobsFont(16, .medium).foregroundColor(JourneyVisual.secondaryText)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("jobs.return.text".localized).jobsFont(15, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
                VStack(spacing: 10) {
                    Button { answer(.sent) } label: { JobMainLabel(title: "jobs.return.yes".localized, icon: "checkmark", isWorking: isAnswering) }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                        .accessibilityIdentifier("jobs.return.yes")
                    Button { answer(.notYet) } label: { JobSecondLabel(title: "jobs.return.no".localized) }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                        .accessibilityIdentifier("jobs.return.no")
                    Button { answer(.closed) } label: {
                        Text("jobs.return.closed".localized)
                            .jobsFont(16, .bold, relativeTo: .subheadline)
                            .foregroundColor(JourneyVisual.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("jobs.return.closed")
                }
                .disabled(isAnswering)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 30)
            .padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .jobNotices(store)
        .presentationDetents([.height(height), .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isAnswering)
    }

    private func answer(_ answer: JobsStore.PendingAnswer) {
        isAnswering = true
        Task {
            await store.answerPending(answer)
            isAnswering = false
            // Still there: the server did not take it. The notice says why, and the person can tap again.
            guard store.pendingOutside == nil else { return }
            onAnswer(answer)
            dismiss()
        }
    }
}
