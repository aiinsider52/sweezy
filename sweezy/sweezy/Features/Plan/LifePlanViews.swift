import SwiftUI

/// "My situations" block inside My Plan: followed situations with progress, plus "add a situation".
struct LifePlansSection: View {
    let country: ResidenceCountry
    @ObservedObject private var store = LifePlanStore.shared
    @State private var showPicker = false
    @State private var openPlan: LifePlan?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            EditorialSectionHeader(
                title: "lifeplan.section".localized,
                actionTitle: "lifeplan.add".localized
            ) { showPicker = true }

            let plans = store.activePlans(for: country)
            if plans.isEmpty {
                Button { showPicker = true } label: {
                    EditorialRow(
                        icon: "plus",
                        title: "lifeplan.empty.title".localized,
                        subtitle: "lifeplan.empty.subtitle".localized,
                        showsDivider: false
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("lifeplan.add.empty")
            } else {
                ForEach(Array(plans.enumerated()), id: \.element.id) { index, plan in
                    let progress = store.progress(plan, country: country)
                    Button { openPlan = plan } label: {
                        EditorialRow(
                            icon: plan.icon,
                            title: plan.title.current,
                            subtitle: "lifeplan.progress".localized(with: progress.done, progress.total),
                            badge: progress.total > 0 && progress.done == progress.total ? "✓" : nil,
                            showsDivider: index < plans.count - 1
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lifeplan.row.\(plan.id)")
                }
            }
        }
        .navigationDestination(item: $openPlan) { plan in
            LifePlanDetailView(plan: plan, country: country)
        }
        .sheet(isPresented: $showPicker) {
            NavigationStack {
                LifePlanPickerView(country: country) { plan in
                    store.add(plan)
                    showPicker = false
                    openPlan = plan
                }
            }
        }
    }
}

/// All situations for the country; tapping one adds it to the user's plan.
struct LifePlanPickerView: View {
    let country: ResidenceCountry
    let onPick: (LifePlan) -> Void
    @ObservedObject private var store = LifePlanStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("lifeplan.picker.title".localized)
                    .font(Editorial.display(28))
                    .foregroundColor(JourneyVisual.primaryText)
                Text("lifeplan.picker.subtitle".localized)
                    .font(.system(size: 15))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .padding(.top, 6)
                    .padding(.bottom, 12)

                let plans = LifePlanCatalog.plans(for: country)
                ForEach(Array(plans.enumerated()), id: \.element.id) { index, plan in
                    Button { onPick(plan) } label: {
                        EditorialRow(
                            icon: plan.icon,
                            title: plan.title.current,
                            subtitle: plan.subtitle.current,
                            badge: store.isActive(plan) ? "lifeplan.active".localized : nil,
                            showsDivider: index < plans.count - 1
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("lifeplan.pick.\(plan.id)")
                }
            }
            .padding(Editorial.pagePadding)
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("common.close".localized) { dismiss() }
            }
        }
    }
}

/// One situation: tick steps off, remove the ones that don't apply, bring them back.
struct LifePlanDetailView: View {
    let plan: LifePlan
    let country: ResidenceCountry
    @ObservedObject private var store = LifePlanStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove = false

    private var steps: [LifePlan.Step] { store.visibleSteps(plan, country: country) }
    private var hiddenCount: Int { plan.steps(for: country).count - steps.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                EditorialKicker(text: "lifeplan.section".localized)
                Text(plan.title.current)
                    .font(Editorial.display(28))
                    .foregroundColor(JourneyVisual.primaryText)
                    .padding(.top, 6)
                Text(plan.subtitle.current)
                    .font(.system(size: 15))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .padding(.top, 4)

                let progress = store.progress(plan, country: country)
                HStack(spacing: 12) {
                    Text("lifeplan.progress".localized(with: progress.done, progress.total))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize()
                    EditorialProgressBar(value: progress.total == 0 ? 0 : Double(progress.done) / Double(progress.total))
                }
                .padding(.top, 14)
                .padding(.bottom, 8)

                ForEach(steps) { step in
                    stepRow(step)
                }

                if hiddenCount > 0 {
                    Button {
                        store.restoreHidden(in: plan)
                    } label: {
                        Label("lifeplan.restore".localized(with: hiddenCount), systemImage: "arrow.uturn.backward")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .frame(minHeight: 44)
                    }
                    .padding(.top, 8)
                    .accessibilityIdentifier("lifeplan.restore")
                }

                Text("lifeplan.disclaimer".localized)
                    .font(.system(size: 12))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .padding(.top, 20)
            }
            .padding(Editorial.pagePadding)
            .padding(.bottom, 120)
        }
        .background(JourneyVisual.pageBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("lifeplan.remove_plan".localized, systemImage: "trash", role: .destructive) {
                        confirmRemove = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("common.more".localized)
            }
        }
        .confirmationDialog("lifeplan.remove_plan.confirm".localized, isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("lifeplan.remove_plan".localized, role: .destructive) {
                store.remove(plan)
                dismiss()
            }
        }
        .accessibilityIdentifier("lifeplan.detail")
    }

    private func stepRow(_ step: LifePlan.Step) -> some View {
        let done = store.isDone(step)
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    withAnimation(.snappy) { store.toggleDone(step) }
                } label: {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundColor(done ? JourneyVisual.accentStrong : JourneyVisual.secondaryText.opacity(0.6))
                        .frame(width: 44, height: 44, alignment: .topLeading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(step.title.current)
                .accessibilityValue(done ? "lifeplan.done".localized : "lifeplan.todo".localized)
                .accessibilityIdentifier("lifeplan.step.\(step.id)")

                VStack(alignment: .leading, spacing: 4) {
                    Text(step.title.current)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .strikethrough(done, color: JourneyVisual.secondaryText)
                    if let when = step.when?.current {
                        Text(when.uppercased())
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.6)
                            .foregroundColor(JourneyVisual.kicker)
                    }
                    Text(step.detail.current)
                        .font(.system(size: 14))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let url = step.url {
                        Link(destination: url) {
                            Label(url.host() ?? url.absoluteString, systemImage: "arrow.up.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(JourneyVisual.primaryText)
                        }
                        .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                Menu {
                    Button("lifeplan.hide_step".localized, systemImage: "eye.slash") {
                        withAnimation(.snappy) { store.hide(step) }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("lifeplan.hide_step".localized)
            }
            .padding(.vertical, 12)
            Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
        }
    }
}
