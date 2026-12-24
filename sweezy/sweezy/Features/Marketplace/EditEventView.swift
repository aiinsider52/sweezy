import SwiftUI

/// The form an event was created with, opened again on what the author may still change.
struct EditEventView: View {
    let event: EventListing
    var onSaved: ((EventListing) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sessionManager: SessionManager

    private let original: EventDraft
    @State private var draft: EventDraft
    @State private var isSaving = false
    @State private var asksToDiscard = false
    @State private var errorMessage: String?
    @FocusState private var focused: EventFormField?

    private enum Part: Hashable {
        case poster, when
    }

    init(event: EventListing, onSaved: ((EventListing) -> Void)? = nil) {
        self.event = event
        self.onSaved = onSaved
        original = EventDraft(event: event)
        _draft = State(initialValue: original)
    }

    private var country: ResidenceCountry { ResidenceCountry(rawValue: event.countryCode) ?? .switzerland }

    var body: some View {
        let changed = draft.changedParts(from: original)
        NavigationStack {
            ScrollViewReader { page in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        PostingHeader("events.edit_title".localized, closeLabel: "common.close".localized, onClose: { close(changed) }) {
                            PostedUndoButton(isShown: !changed.isEmpty, identifier: "events.edit") {
                                focused = nil
                                draft = original
                            }
                        }
                        if event.status == .rejected {
                            PostedRejectionCard(
                                title: "events.edit.rejected".localized,
                                reason: event.rejectionReason,
                                hint: "events.edit.rejected_hint".localized
                            )
                        }
                        poster(page).id(Part.poster)
                        PostingSection("journey.event.when".localized, done: changed.contains(.when)) {
                            EventWhenSection(draft: $draft, focused: $focused)
                        }
                        .id(Part.when)
                        PostingSection("events.create.where".localized, done: changed.contains(.place)) {
                            PostedLockedRow(
                                icon: "building.2.fill",
                                text: draft.city,
                                detail: CountryCatalog.subdivisionName(country: country, code: draft.canton)
                            )
                            PostingDivider()
                            EventVenueRows(draft: $draft, focused: $focused, next: .about)
                        }
                        PostingSection("journey.event.about".localized, done: changed.contains(.about)) {
                            EventAboutSection(draft: $draft, focused: $focused)
                        }
                        PostingSection("journey.event.entry".localized, done: changed.contains(.entry)) {
                            EventEntrySection(draft: $draft, focused: $focused, next: nil)
                        }
                        contact
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                    .animation(.easeOut(duration: 0.2), value: changed)
                }
                .scrollDismissesKeyboard(.interactively)
                .clearsTheClock()
                .safeAreaInset(edge: .bottom, spacing: PostingBarBackground.fade) { bottomBar(page, changed: changed) }
                .revealsField($focused, on: page, title: .title, poster: Part.poster)
            }
            .background(JourneyPageBackground(isCalm: true))
            .toolbar(.hidden, for: .navigationBar)
            .interactiveDismissDisabled(!changed.isEmpty || isSaving)
            .asksToDiscard($asksToDiscard) { dismiss() }
            .alert("marketplace.error_title".localized, isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("common.ok".localized) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func poster(_ page: ScrollViewProxy) -> some View {
        EventPosterTicket(
            title: $draft.title,
            category: draft.category,
            city: draft.city,
            timing: draft.timing,
            entry: draft.entryText,
            isFree: draft.isFree,
            status: event.status,
            focus: $focused,
            onTitleSubmit: { focused = nil },
            onStubTap: { showDate(on: page) }
        )
        .journeyEntrance()
    }

    private var contact: some View {
        VStack(alignment: .leading, spacing: 10) {
            PostingSection("marketplace.field.contact".localized, done: false) {
                if let value = draft.contactValue.nilIfBlank {
                    PostedLockedRow(icon: draft.contactType.icon, text: value, detail: draft.contactType.displayName)
                    PostingDivider()
                }
                PostedLockedRow(icon: "person.fill", text: draft.organizerName, detail: "events.organizer".localized)
            }
            Text("events.edit.locked".localized)
                .font(.system(size: 12))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    // MARK: - Bottom bar

    private func bottomBar(_ page: ScrollViewProxy, changed: [EventDraft.Part]) -> some View {
        let problem = draft.problem(from: original)
        return PostedSaveBar(
            changed: changed.map(\.title),
            problem: problem?.title,
            isRejected: event.status == .rejected,
            isSaving: isSaving,
            identifier: "events.edit"
        ) {
            if let problem {
                goTo(problem, on: page)
            } else {
                focused = nil
                Task { await save() }
            }
        }
    }

    private func goTo(_ step: EventDraft.Step, on page: ScrollViewProxy) {
        guard let field = step.field else { return showDate(on: page) }
        if focused == field {
            withAnimation(.easeOut(duration: 0.25)) { page.scrollTo(field == .title ? AnyHashable(Part.poster) : AnyHashable(field), anchor: .center) }
        }
        focused = field
    }

    private func showDate(on page: ScrollViewProxy) {
        focused = nil
        withAnimation(.easeInOut(duration: 0.35)) { page.scrollTo(Part.when, anchor: .center) }
    }

    // MARK: - Closing and saving

    private func close(_ changed: [EventDraft.Part]) {
        focused = nil
        if changed.isEmpty { dismiss() } else { asksToDiscard = true }
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        do {
            let updated = try await APIClient.updateEvent(id: event.id, payload: draft.update(from: original))
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onSaved?(updated)
            dismiss()
        } catch {
            if (error as NSError).code == 401 {
                sessionManager.signOut()
                errorMessage = "auth.session_expired".localized
            } else {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private extension EventDraft.Part {
    /// As it reads after "Changed:".
    var title: String {
        switch self {
        case .title: return "posting.part.title".localized
        case .when: return "events.create.step.when".localized
        case .place: return "events.edit.part.place".localized
        case .about: return "posting.part.about".localized
        case .entry: return "events.edit.part.entry".localized
        }
    }
}
