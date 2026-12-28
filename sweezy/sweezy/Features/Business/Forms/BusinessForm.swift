import SwiftUI

/// One thing a form cannot do without.
struct BusinessFormStep<Field: Hashable>: Equatable {
    let field: Field
    /// As it reads after "Next:".
    let name: String
    let isDone: Bool
    /// Going there opens the keyboard; otherwise the page only scrolls to it.
    var isTyped = true
}

/// What the parts of a form may ask of the page around them.
struct BusinessFormGuide {
    let isSaved: Bool
    /// On to whatever is still missing.
    let next: () -> Void
    /// Brings a part of the form to the middle of the page.
    let show: (AnyHashable) -> Void
}

/// Said before anything is typed: the plan has no room for one more.
struct BusinessPlanNote: Equatable {
    let title: String
    let text: String

    /// `kind` is the first part of the texts, such as "business.service.full".
    init?(_ kind: String, used: Int, limit: Int?) {
        guard let limit, used >= limit else { return nil }
        title = "\(kind).title".localized
        text = Sales.isOpen ? BusinessText.plural("\(kind).text", limit) : "business.full.no_sale".localized(with: "\(limit)")
    }
}

/// The page every form of the business is built on: what is being made as a ticket, its parts below, and one button
/// that names what is still missing and saves at the end.
struct BusinessForm<Field: Hashable, Ticket: View, Sections: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let title: String
    let identifier: String
    let steps: [BusinessFormStep<Field>]
    let submit: String
    let done: String
    /// Something would be lost by closing now.
    let isChanged: Bool
    /// Nothing is different yet, so there is nothing to save.
    var isIdle = false
    /// A page that was pushed and stays after saving, instead of a sheet.
    var isPage = false
    /// The field that is typed on the ticket.
    var onTicket: Field?
    var planNote: BusinessPlanNote?
    var growth: BusinessGrowthModel?
    let focused: FocusState<Field?>.Binding
    /// Answers with what went wrong, or nothing when it is saved.
    let save: @MainActor () async -> String?
    @ViewBuilder let ticket: (BusinessFormGuide) -> Ticket
    @ViewBuilder let sections: (BusinessFormGuide) -> Sections

    @State private var isSaving = false
    @State private var isSaved = false
    @State private var isAsking = false
    @State private var showPlans = false
    @State private var errorMessage: String?
    @State private var burst = 0

    private var ticketID: AnyHashable { BusinessFormPart.ticket }
    private var missing: [BusinessFormStep<Field>] { steps.filter { !$0.isDone } }
    private var isUnsaved: Bool { isChanged && !isSaved }
    private var note: BusinessPlanNote? { isSaved ? nil : planNote }

    var body: some View {
        ScrollViewReader { page in
            let guide = BusinessFormGuide(isSaved: isSaved, next: { goOn(page) }, show: { show($0, on: page) })
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 22) {
                    PostingHeader(
                        title, closeIcon: isPage ? "arrow.left" : "xmark", closeLabel: (isPage ? "common.back" : "common.close").localized,
                        onClose: close
                    ) { EmptyView() }
                    if let note { planCard(note) }
                    ticket(guide).journeyEntrance().id(ticketID)
                    sections(guide)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 28)
                // Not `disabled`: that would grey out the ticket just when it is finished.
                .allowsHitTesting(!isSaving && !isSaved)
            }
            // The number pad has no key that puts it away.
            .scrollDismissesKeyboard(.immediately)
            .clearsTheClock()
            .safeAreaInset(edge: .bottom, spacing: PostingBarBackground.fade) { bottomBar(page) }
            .task(id: focused.wrappedValue) { await reveal(on: page) }
            .onChange(of: isSaved) { _, now in
                if now { withAnimation(.easeOut(duration: 0.3)) { page.scrollTo(ticketID, anchor: .center) } }
            }
        }
        .background(JourneyPageBackground(isCalm: true, hills: false))
        .overlay { ConfettiBurst(trigger: burst).allowsHitTesting(false) }
        .sheet(isPresented: $showPlans) { if let growth { BusinessPlansView(growth: growth) } }
        .asksToDiscard($isAsking) { dismiss() }
        .alert("marketplace.error_title".localized, isPresented: .init(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("common.ok".localized) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .interactiveDismissDisabled(isSaving || isUnsaved)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifier).screen")
    }

    private func close() {
        guard isUnsaved else { return dismiss() }
        focused.wrappedValue = nil
        isAsking = true
    }

    private func planCard(_ note: BusinessPlanNote) -> some View {
        HStack(spacing: 14) {
            SweezyCompanion(pose: .plan, size: 78)
            VStack(alignment: .leading, spacing: 4) {
                Text(note.title).font(.system(size: 17, weight: .heavy))
                Text(note.text)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .foregroundColor(JourneyVisual.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("\(identifier).full")
    }

    // MARK: - Bottom bar

    private func bottomBar(_ page: ScrollViewProxy) -> some View {
        let missing = missing
        let isReady = missing.isEmpty
        return VStack(spacing: 10) {
            if note != nil {
                if Sales.isOpen {
                    PostingBarButton(title: "business.service.full.action".localized, look: .ready) {
                        focused.wrappedValue = nil
                        showPlans = true
                    }
                    .accessibilityIdentifier("\(identifier).plans")
                } else {
                    PostingBarButton(title: "limit.close".localized, look: .ready) { dismiss() }
                        .accessibilityIdentifier("\(identifier).full.close")
                }
            } else {
                // One bar alone says nothing.
                if steps.count > 1 {
                    HStack(spacing: 4) {
                        ForEach(steps.indices, id: \.self) { index in
                            Capsule()
                                .fill(steps[index].isDone ? JourneyVisual.lime : JourneyVisual.primaryText.opacity(0.12))
                                .frame(height: 4)
                        }
                    }
                    .accessibilityHidden(true)
                }
                PostingBarButton(
                    title: isSaved ? done : isReady ? submit : "posting.next".localized(with: nextStep(missing)?.name ?? ""),
                    look: isSaved ? .done : !isReady ? .next : isIdle ? .idle : .ready,
                    isBusy: isSaving
                ) {
                    if isReady { send() } else { goOn(page) }
                }
                .allowsHitTesting(!isSaved)
                .accessibilityIdentifier(isReady ? "\(identifier).submit" : "\(identifier).next")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(alignment: .top) { PostingBarBackground() }
        .animation(.easeOut(duration: 0.25), value: missing)
    }

    /// The first open step, but not the one being filled in right now, unless it is the last.
    private func nextStep(_ missing: [BusinessFormStep<Field>]) -> BusinessFormStep<Field>? {
        missing.first { $0.field != focused.wrappedValue } ?? missing.first
    }

    private func goOn(_ page: ScrollViewProxy) {
        guard let step = nextStep(missing) else {
            focused.wrappedValue = nil
            return
        }
        // Already typing there, or nothing to type: the page still has to go there.
        if !step.isTyped || focused.wrappedValue == step.field { show(place(of: step.field), on: page) }
        focused.wrappedValue = step.isTyped ? step.field : nil
    }

    private func place(of field: Field) -> AnyHashable { field == onTicket ? ticketID : AnyHashable(field) }

    private func show(_ part: AnyHashable, on page: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.3)) { page.scrollTo(part, anchor: .center) }
    }

    /// The system leaves the field being typed in just above the keyboard; this brings it to the middle of what is visible.
    private func reveal(on page: ScrollViewProxy) async {
        guard let field = focused.wrappedValue else { return }
        try? await Task.sleep(for: .milliseconds(320))
        if !Task.isCancelled { show(place(of: field), on: page) }
    }

    private func send() {
        focused.wrappedValue = nil
        guard !isSaving, !isSaved else { return }
        isSaving = true
        Task {
            let problem = await save()
            isSaving = false
            if let problem {
                errorMessage = problem
                return
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            isSaved = true
            burst += 1
            try? await Task.sleep(for: .seconds(reduceMotion ? 0.6 : 1.5))
            if isPage { isSaved = false } else { dismiss() }
        }
    }
}

private enum BusinessFormPart: Hashable { case ticket }

@MainActor protocol BusinessSaving: AnyObject { var error: String? { get set } }
extension BusinessProViewModel: BusinessSaving {}
extension BusinessGrowthModel: BusinessSaving {}

extension BusinessSaving {
    /// What went wrong, for the form that saves: behind it nobody would see the alert of the page.
    func problem(with save: () async -> Bool) async -> String? {
        if await save() { return nil }
        defer { error = nil }
        return error ?? "common.error".localized
    }
}
