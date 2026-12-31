import SwiftUI

struct CreateEventView: View {
    var onCreated: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sessionManager: SessionManager

    @State private var draft = EventDraft()
    @State private var draftStore: PostingDraftStore<EventDraft>?
    @State private var isContinued = false
    @State private var isSubmitting = false
    @State private var showSuccess = false
    @State private var showMyEvents = false
    @State private var showCantonPicker = false
    @State private var errorMessage: String?
    @FocusState private var focused: EventFormField?

    private enum Part: Hashable {
        case poster, when
    }

    private var country: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        header
                        if isContinued {
                            PostingDraftNote {
                                focused = nil
                                draftStore?.remove()
                                withAnimation(.easeOut(duration: 0.2)) {
                                    draft = EventDraft()
                                    isContinued = false
                                }
                            }
                        }
                        poster(page).id(Part.poster)
                        PostingSection("marketplace.field.category".localized, done: true, boxed: false) { categoryChips }
                        PostingSection("journey.event.when".localized, done: draft.isDone(.when)) {
                            EventWhenSection(draft: $draft, focused: $focused)
                        }
                        .id(Part.when)
                        PostingSection("events.create.where".localized, done: draft.isDone(.city)) { placeContent }
                        PostingSection("journey.event.about".localized, done: draft.isDone(.about)) {
                            EventAboutSection(draft: $draft, focused: $focused)
                        }
                        PostingSection("journey.event.entry".localized, done: true) {
                            EventEntrySection(draft: $draft, focused: $focused, next: .contact)
                        }
                        PostingSection("marketplace.field.contact".localized, done: draft.isDone(.contact) && draft.isDone(.organizer)) { contactContent }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .scrollDismissesKeyboard(.interactively)
                .clearsTheClock()
                .safeAreaInset(edge: .bottom, spacing: PostingBarBackground.fade) { bottomBar(page) }
                .revealsField($focused, on: page, title: .title, poster: Part.poster)
            }
            .background(JourneyPageBackground(isCalm: true))
            .toolbar(.hidden, for: .navigationBar)
            // However the thank-you sheet goes away, the form goes with it: the event is sent already.
            .sheet(isPresented: $showSuccess, onDismiss: { dismiss() }) { EventSentSheet(draft: draft) }
            .sheet(isPresented: $showMyEvents) { MyEventsView(onCreate: { showMyEvents = false }) }
            .sheet(isPresented: $showCantonPicker) { CantonPickerSheet(selectedCanton: $draft.canton, country: country) }
            .alert("marketplace.error_title".localized, isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("common.ok".localized) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .onAppear(perform: restoreDraft)
        .keepsDraft(draft, in: draftStore)
        .onChange(of: focused) { old, _ in
            if old == .contact, let contact = draft.contact { draft.contactValue = contact }
        }
    }

    /// Runs again when a sheet over the form closes, so only the first time counts.
    private func restoreDraft() {
        guard draftStore == nil else { return }
        let store = PostingDraftStore<EventDraft>(kind: "event")
        draftStore = store
        guard let (saved, isSameCountry) = store.read() else { return }
        draft = saved
        if !isSameCountry { draft.canton = APIClient.subdivisionCode }
        isContinued = true
    }

    // MARK: - Header and poster

    private var header: some View {
        PostingHeader("events.create_title".localized, closeLabel: "common.cancel".localized, onClose: { dismiss() }) {
            PostingCircleButton("list.bullet", label: "events.my_events".localized) { showMyEvents = true }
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
            focus: $focused,
            onTitleSubmit: { goOn(page) },
            onStubTap: {
                focused = nil
                withAnimation(.easeInOut(duration: 0.35)) { page.scrollTo(Part.when, anchor: .center) }
            }
        )
        .journeyEntrance()
    }

    // MARK: - Category

    private var categoryChips: some View {
        FlowLayout(spacing: 8) {
            ForEach(EventCategory.allCases) { item in
                PostingCategoryChip(title: item.displayName, icon: item.icon, swatch: item.swatch, selected: draft.category == item) {
                    draft.category = item
                }
            }
        }
    }

    // MARK: - Where

    private var placeContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            PostingRegionRow(icon: "map.fill", country: country, code: draft.canton) {
                focused = nil
                showCantonPicker = true
            }
            .accessibilityIdentifier("events.create.canton")

            PostingDivider()
            EventFormRow("building.2.fill", "events.city", text: $draft.city, field: .city, focused: $focused, limit: EventDraft.Limit.city, next: .venue)
                .textContentType(.addressCity)
            PostingDivider()
            EventVenueRows(draft: $draft, focused: $focused, next: .about)
        }
    }

    // MARK: - Contact

    private var contactContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            PostingSegmentTrack {
                ForEach(ContactType.userSelectable) { type in
                    PostingSegment(type.displayName, icon: type.icon, selected: draft.contactType == type) { draft.contactType = type }
                }
            }
            .padding(10)

            HStack(spacing: 10) {
                EventRowIcon(draft.contactType.icon)
                    .contentTransition(.symbolEffect(.replace))
                EventFormTextField(draft.contactType.placeholder, text: $draft.contactValue, field: .contact, focused: $focused, limit: EventDraft.Limit.contact, next: .organizer)
                    .keyboardType(contactKeyboard)
                    .textContentType(draft.contactType == .email ? .emailAddress : draft.contactType == .telegram ? nil : .telephoneNumber)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 14)
            .frame(height: 50)

            if draft.contact == nil, !draft.contactValue.trimmed.isEmpty, focused != .contact { ContactHint(type: draft.contactType) }

            PostingDivider()

            HStack(spacing: 10) {
                Text(draft.organizerName.nilIfBlank.map { String($0.prefix(1)).uppercased() } ?? "?")
                    .font(.system(size: 11, weight: .black))
                    .foregroundColor(.black)
                    .frame(width: 22, height: 22)
                    .background(JourneyVisual.lime, in: Circle())
                EventFormTextField("events.organizer_placeholder".localized, text: $draft.organizerName, field: .organizer, focused: $focused, limit: EventDraft.Limit.organizer, next: nil)
                    .textContentType(.name)
            }
            .padding(.horizontal, 13)
            .frame(height: 50)
        }
    }

    private var contactKeyboard: UIKeyboardType {
        switch draft.contactType {
        case .email: return .emailAddress
        case .whatsapp, .phone: return .phonePad
        default: return .default
        }
    }

    // MARK: - Bottom bar

    /// Leads through what is still missing, one tap at a time, and turns into "publish" at the end.
    private func bottomBar(_ page: ScrollViewProxy) -> some View {
        let missing = draft.missingSteps()
        let isReady = missing.isEmpty
        return VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(EventDraft.Step.allCases, id: \.self) { step in
                    Capsule()
                        .fill(missing.contains(step) ? JourneyVisual.primaryText.opacity(0.12) : JourneyVisual.lime)
                        .frame(height: 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isReady ? "marketplace.create.ready".localized : "marketplace.create.steps_left".localized(with: missing.count))

            PostingBarButton(
                title: isReady ? "events.publish".localized : "posting.next".localized(with: nextStep(missing).title),
                look: isReady ? .ready : .next,
                isBusy: isSubmitting
            ) {
                if isReady {
                    focused = nil
                    Task { await submit() }
                } else {
                    goOn(page)
                }
            }
            .accessibilityIdentifier(isReady ? "events.create.publish" : "posting.next")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(alignment: .top) { PostingBarBackground() }
        .animation(.easeOut(duration: 0.25), value: missing)
    }

    /// The first missing step, but not the one being filled in right now, unless it is the last.
    private func nextStep(_ missing: [EventDraft.Step]) -> EventDraft.Step {
        missing.first { $0.field == nil || $0.field != focused } ?? missing.first ?? .title
    }

    private func goOn(_ page: ScrollViewProxy) {
        let missing = draft.missingSteps()
        guard !missing.isEmpty else {
            focused = nil
            return
        }
        guard let field = nextStep(missing).field else {
            focused = nil
            withAnimation(.easeInOut(duration: 0.35)) { page.scrollTo(Part.when, anchor: .center) }
            return
        }
        // Already typing there, but the page may have been scrolled away from it.
        if focused == field {
            withAnimation(.easeOut(duration: 0.25)) { page.scrollTo(field == .title ? AnyHashable(Part.poster) : AnyHashable(field), anchor: .center) }
        }
        focused = field
    }

    // MARK: - Submit

    private func submit() async {
        guard draft.missingSteps().isEmpty, !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let payload = draft.payload
            let key = draftStore?.requestKey(for: payload, form: draft)
            _ = try await APIClient.createEvent(payload, key: key ?? UUID().uuidString)
            draftStore?.close()
            EventBus.shared.emit(GamEvent(
                type: .marketplaceContribution,
                metadata: [
                    "entityId": payload.title,
                    "title": "Event submitted"
                ]
            ))
            onCreated?()
            showSuccess = true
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

/// "Sent for review": the date of the event on a calendar page, and a handful of confetti.
struct EventSentSheet: View {
    @Environment(\.dismiss) private var dismiss
    let draft: EventDraft
    @State private var burst = 0

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            CalendarLeaf(date: draft.timing.start, width: 96, raised: true, highlighted: true)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .black))
                        .foregroundColor(JourneyVisual.lime)
                        .frame(width: 38, height: 38)
                        .background(Color.black, in: Circle())
                        .overlay(Circle().stroke(JourneyVisual.pageBackground, lineWidth: 3))
                        .offset(x: 14, y: 12)
                }
                .rotationEffect(.degrees(-4))
                .journeyEntrance(distance: 24)
                .padding(.bottom, 12)
            Text("events.success_title".localized)
                .font(Editorial.display(24))
                .tracking(-0.4)
                .foregroundColor(JourneyVisual.primaryText)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text("events.success_subtitle".localized)
                .font(.system(size: 15))
                .foregroundColor(JourneyVisual.secondaryText)
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Text("common.done".localized)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(JourneyVisual.lime, in: Capsule())
                    .festiveSnow(cornerRadius: 27)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
        .overlay { ConfettiBurst(trigger: burst).allowsHitTesting(false) }
        .presentationDetents([.height(440)])
        .presentationBackground(JourneyVisual.pageBackground)
        .onAppear { burst += 1 }
    }
}
