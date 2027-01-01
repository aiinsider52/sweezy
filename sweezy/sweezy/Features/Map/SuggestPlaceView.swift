import SwiftUI

/// Form for proposing a place for the map. Nothing goes public until a moderator checks it.
struct SuggestPlaceView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var appContainer: AppContainer
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager

    @State private var draft = SuggestPlaceDraft(country: Self.country)
    @State private var spot: SuggestedSpot?
    /// The town is on the map, the street is not.
    @State private var missedStreet = false
    @State private var isLooking = false
    /// The town the map found for the postcode; only what nobody typed may be replaced.
    @State private var foundTown = ""
    @State private var foundPostcode = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var submitted: APIClient.PlaceSuggestion?
    @State private var mySuggestions: [APIClient.PlaceSuggestion] = []
    @State private var showAuth = false
    @State private var burst = 0
    @FocusState private var focused: SuggestPlaceField?

    private enum Part: Hashable { case top, poster, mine }

    private static var country: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }
    private static let phrases = ["free", "ukrainian", "booking", "weekend"].map { "place.suggest.phrase.\($0)" }

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        header(page)
                        if submitted != nil {
                            thanks
                        } else if showsForm {
                            form(page)
                        } else {
                            guestGate
                        }
                        if sessionManager.isAuthenticated, !mySuggestions.isEmpty { mine.id(Part.mine) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                    .id(Part.top)
                }
                .scrollDismissesKeyboard(.interactively)
                .clearsTheClock()
                .safeAreaInset(edge: .bottom, spacing: PostingBarBackground.fade) {
                    if showsForm && submitted == nil { bottomBar(page) }
                }
                .revealsField($focused, on: page, title: .name, poster: Part.poster)
                .onChange(of: submitted?.id) { page.scrollTo(Part.top, anchor: .top) }
            }
            .background(JourneyPageBackground(isCalm: true, hills: false))
            .toolbar(.hidden, for: .navigationBar)
            .overlay { ConfettiBurst(trigger: burst).allowsHitTesting(false) }
            .task(id: sessionManager.isAuthenticated) { await loadMySuggestions() }
            .task(id: lookUpKey) { await lookUp() }
            .onChange(of: focused) { old, _ in if old == .phone { draft.phone.tidy() } }
            .onChange(of: sessionManager.isAuthenticated) { _, authenticated in
                if authenticated { showAuth = false }
            }
            .sheet(isPresented: $showAuth) {
                AuthEntryView(showsCloseButton: true) { showAuth = false }
                    .environment(\.locale, appContainer.currentLocale)
                    .environmentObject(appContainer)
                    .environmentObject(lockManager)
                    .environmentObject(sessionManager)
            }
            .alert("marketplace.error_title".localized, isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("common.ok".localized) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("place.suggest.screen")
    }

    private func header(_ page: ScrollViewProxy) -> some View {
        PostingHeader("place.suggest.title".localized, closeLabel: "common.close".localized, onClose: { dismiss() }) {
            if sessionManager.isAuthenticated, !mySuggestions.isEmpty {
                PostingCircleButton("list.bullet", label: "place.suggest.mine".localized) {
                    focused = nil
                    withAnimation(.easeInOut(duration: 0.35)) { page.scrollTo(Part.mine, anchor: .top) }
                }
            }
        }
    }

    // MARK: - Form

    @ViewBuilder private func form(_ page: ScrollViewProxy) -> some View {
        SuggestedPlaceTicket(
            name: $draft.name,
            category: draft.category,
            address: draft.address,
            country: draft.country,
            spot: spot,
            isLooking: isLooking,
            focus: $focused,
            onNameSubmit: { goOn(page) },
            onStubTap: { focused = draft.missing.first { [.postcode, .town, .street].contains($0) } ?? .street }
        )
        .journeyEntrance()
        .id(Part.poster)

        PostingSection("place.suggest.field.category".localized, done: true, boxed: false) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(PlaceSuggestionCategory.allCases) { category in
                    SuggestedPlaceTile(category: category, isOn: draft.category == category) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { draft.choose(category) }
                    }
                }
            }
            .animation(.easeOut(duration: 0.2), value: draft.category)
        }

        VStack(alignment: .leading, spacing: 10) {
            PostingSection("place.suggest.field.address".localized, done: draft.isDone(.address)) { addressRows }
            if missedStreet {
                Label("place.suggest.street_missed".localized, systemImage: "mappin.slash")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Theme.Colors.warning)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
                    .accessibilityIdentifier("place.suggest.street_missed")
            }
        }
        .animation(.easeOut(duration: 0.2), value: missedStreet)

        PostingSection("place.suggest.field.note".localized, done: draft.isDone(.about)) {
            // Above the text, so the keyboard leaves them in sight.
            FlowLayout(spacing: 8) {
                ForEach(Self.phrases, id: \.self) { phrase($0.localized) }
            }
            .padding([.horizontal, .top], 12)
            PostingAboutEditor(
                prompt: "place.suggest.field.note.prompt".localized,
                text: $draft.about,
                shortest: SuggestPlaceDraft.Limit.shortestAbout,
                shortHint: "place.suggest.note_min".localized,
                limit: SuggestPlaceDraft.Limit.about,
                focused: $focused,
                field: .about,
                identifier: "place.suggest.note"
            )
        }

        PostingSection("place.suggest.field.contacts".localized, done: draft.phone.isValid || !draft.website.trimmed.isEmpty, optional: true) {
            contactRows
        }

        HStack(spacing: 14) {
            SweezyCompanion(pose: .plan, size: 78)
            Text("place.suggest.moderation_note".localized)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder private var addressRows: some View {
        HStack(spacing: 0) {
            row("mappin", "place.suggest.field.postal.prompt", text: $draft.address.postcode, field: .postcode, limit: 5, next: .town)
                .keyboardType(.numberPad)
                .textContentType(.postalCode)
                .frame(width: 124)
                .onChange(of: draft.address.postcode) { _, text in
                    let clean = PostalAddress.postcode(text, in: draft.country)
                    if clean != text { draft.address.postcode = clean }
                    if clean.count == PostalAddress.postcodeLength(in: draft.country), focused == .postcode {
                        focused = draft.address.town.trimmed.isEmpty ? .town : .street
                    }
                }
            Rectangle().fill(JourneyVisual.softBorder).frame(width: 1, height: 52)
            row(nil, "place.suggest.field.city.prompt", text: $draft.address.town, field: .town, limit: SuggestPlaceDraft.Limit.town, next: .street)
                .textContentType(.addressCity)
        }
        PostingDivider()
        row("signpost.right.fill", "place.suggest.field.street.prompt", text: $draft.address.street, field: .street, limit: SuggestPlaceDraft.Limit.street, next: .about)
            .textContentType(.streetAddressLine1)
    }

    @ViewBuilder private var contactRows: some View {
        row("globe", "place.suggest.field.website.prompt", text: $draft.website, field: .website, limit: SuggestPlaceDraft.Limit.website, next: .phone)
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        PostingDivider()
        HStack(spacing: 10) {
            icon("phone.fill")
            DialCodeButton(country: $draft.phone.country, height: 38)
            TextField(
                draft.phone.country.sample.isEmpty ? "place.suggest.field.phone.prompt".localized : draft.phone.country.sample,
                text: .init(get: { draft.phone.national }, set: { if $0 != draft.phone.national { draft.phone.enter($0) } })
            )
            .focused($focused, equals: .phone)
            .keyboardType(.phonePad)
            .textContentType(.telephoneNumber)
            .font(.system(size: 16, weight: .medium))
            .monospacedDigit()
            .accessibilityLabel("place.suggest.field.phone.prompt".localized)
            .accessibilityIdentifier("place.suggest.phone")
        }
        .id(SuggestPlaceField.phone)
        .padding(.horizontal, 14)
        .frame(height: 56)
        PhoneDigitsHint(phone: draft.phone, isTyping: focused == .phone)
            .padding(.horizontal, 14)
            .padding(.bottom, draft.phone.isEmpty || draft.phone.isValid ? 0 : 12)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(JourneyVisual.accentStrong)
            .frame(width: 20)
    }

    private func row(
        _ symbol: String?, _ prompt: String, text: Binding<String>, field: SuggestPlaceField, limit: Int, next: SuggestPlaceField
    ) -> some View {
        HStack(spacing: 10) {
            if let symbol { icon(symbol) }
            TextField(prompt.localized, text: text)
                .focused($focused, equals: field)
                .submitLabel(.next)
                .onSubmit { focused = next }
                .font(.system(size: 16, weight: .medium))
                .accessibilityIdentifier("place.suggest.\(field)")
                .onChange(of: text.wrappedValue) { _, value in
                    if value.count > limit { text.wrappedValue = String(value.prefix(limit)) }
                }
        }
        .id(field)
        .padding(.horizontal, 14)
        .frame(height: 52)
        .contentShape(Rectangle())
        .onTapGesture { focused = field }
    }

    private func phrase(_ text: String) -> some View {
        let isOn = draft.has(text)
        return Button {
            withAnimation(.easeOut(duration: 0.2)) { draft.toggle(text) }
        } label: {
            Label(text, systemImage: isOn ? "checkmark" : "plus")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    // MARK: - Bottom bar

    /// Names what is still missing, one tap at a time, and sends at the end.
    private func bottomBar(_ page: ScrollViewProxy) -> some View {
        let missing = draft.missing
        let isReady = missing.isEmpty
        return VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(SuggestPlaceDraft.Step.allCases, id: \.self) { step in
                    Capsule()
                        .fill(draft.isDone(step) ? JourneyVisual.lime : JourneyVisual.primaryText.opacity(0.12))
                        .frame(height: 4)
                }
            }
            .accessibilityHidden(true)

            PostingBarButton(
                title: isReady ? "place.suggest.submit".localized : "posting.next".localized(with: title(of: nextField(missing))),
                look: isReady ? .ready : .next,
                isBusy: isSubmitting
            ) {
                if isReady { submit() } else { goOn(page) }
            }
            .accessibilityIdentifier(isReady ? "place.suggest.submit" : "place.suggest.next")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(alignment: .top) { PostingBarBackground() }
        .animation(.easeOut(duration: 0.25), value: missing)
    }

    /// The first open field, but not the one being filled in right now, unless it is the last.
    private func nextField(_ missing: [SuggestPlaceField]) -> SuggestPlaceField {
        missing.first { $0 != focused } ?? missing.first ?? .name
    }

    private func title(of field: SuggestPlaceField) -> String {
        switch field {
        case .name: return "posting.part.title".localized
        case .postcode: return "bm.reg.missing.postcode".localized
        case .town: return "bm.reg.missing.town".localized
        case .street: return "bm.reg.missing.street".localized
        case .phone: return "bm.reg.missing.phone".localized
        case .about, .website: return "posting.part.about".localized
        }
    }

    private func goOn(_ page: ScrollViewProxy) {
        let missing = draft.missing
        guard !missing.isEmpty else {
            focused = nil
            return
        }
        let field = nextField(missing)
        // Already typing there, but the page may have been scrolled away from it.
        if focused == field {
            withAnimation(.easeOut(duration: 0.25)) {
                page.scrollTo(field == .name ? AnyHashable(Part.poster) : AnyHashable(field), anchor: .center)
            }
        }
        focused = field
    }

    // MARK: - Guest, thanks, earlier ones

    private var guestGate: some View {
        VStack(spacing: 20) {
            SuggestedPlaceTicket(
                name: .constant("place.suggest.sample".localized), category: .school, address: PostalAddress(),
                country: draft.country, spot: nil, isFixed: true, focus: $focused
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            words("place.suggest.guest.title", "place.suggest.guest.subtitle".localized)
            wideButton("place.suggest.guest.action") { showAuth = true }
                .accessibilityIdentifier("place.suggest.sign_in")
        }
        .journeyEntrance()
    }

    private var thanks: some View {
        VStack(spacing: 24) {
            SuggestedPlaceTicket(
                name: $draft.name, category: draft.category, address: draft.address,
                country: draft.country, spot: spot, status: .pending, isFixed: true, focus: $focused
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            words("place.suggest.success.title", "place.suggest.success.subtitle".localized(with: submitted?.name ?? draft.name))
            SuggestedPlaceTrack()
            VStack(spacing: 6) {
                wideButton("common.done") { dismiss() }
                Button("place.suggest.another".localized) { startOver() }
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .accessibilityIdentifier("place.suggest.another")
            }
        }
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(spacing: 8) {
            Text(title.localized)
                .font(Editorial.display(28))
                .tracking(-0.6)
                .foregroundColor(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.system(size: 16))
                .foregroundColor(JourneyVisual.secondaryText)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
    }

    private func wideButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.localized)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(JourneyVisual.lime, in: Capsule())
                .festiveSnow(cornerRadius: 27)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
    }

    private var mine: some View {
        PostingSection("place.suggest.mine".localized, done: false) {
            ForEach(mySuggestions) { suggestion in
                let category = PlaceSuggestionCategory(rawValue: suggestion.category) ?? .other
                if suggestion.id != mySuggestions.first?.id { PostingDivider() }
                HStack(spacing: 12) {
                    JourneyCategoryIcon(symbol: category.icon, swatch: category.swatch, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(suggestion.name)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .lineLimit(2)
                        Text(suggestion.status == "rejected" ? suggestion.rejectionReason ?? suggestion.city : suggestion.city)
                            .font(.system(size: 14))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .lineLimit(3)
                    }
                    Spacer(minLength: 6)
                    statusPill(suggestion.status)
                }
                .padding(14)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func statusPill(_ status: String) -> some View {
        let (title, fill, ink): (String, Color, Color) = switch status {
        case "approved": ("place.suggest.status.approved", JourneyVisual.lime, .black)
        case "rejected": ("place.suggest.status.rejected", JourneyVisual.coral.opacity(0.18), JourneyVisual.coral)
        default: ("place.suggest.status.pending", JourneyVisual.softSurface, JourneyVisual.secondaryText)
        }
        return Text(title.localized)
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(ink)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(fill, in: Capsule())
    }

    // MARK: - Logic

    private var showsForm: Bool {
        if sessionManager.isAuthenticated { return true }
        #if DEBUG
        return ProcessInfo.processInfo.environment["UITESTS"] == "1"
            && ProcessInfo.processInfo.arguments.contains("--ui-test-suggest-place")
        #else
        return false
        #endif
    }

    /// Changes with everything somebody typed, but not when the map fills in the town.
    private var lookUpKey: String {
        let address = draft.address
        return "\(address.postcode)|\(address.street.trimmed)|\(address.town == foundTown ? "" : address.town.trimmed)"
    }

    /// Finds the town for the postcode and then the house, after a pause in typing.
    private func lookUp() async {
        var asked = draft.address
        guard submitted == nil, asked.postcode.count == PostalAddress.postcodeLength(in: draft.country) else {
            if submitted == nil { spot = nil }
            missedStreet = false
            isLooking = false
            return
        }
        let hasStreet = asked.street.trimmed.count >= 3
        guard (try? await Task.sleep(for: .milliseconds(hasStreet ? 700 : 150))) != nil else { return }
        // A town found for an earlier postcode would only mislead the search.
        if asked.town == foundTown, asked.postcode != foundPostcode { asked.town = "" }
        isLooking = true
        let house = hasStreet ? await SuggestedSpot.find(asked, withStreet: true, in: draft.country) : nil
        let found: SuggestedSpot? = if let house { house } else { await SuggestedSpot.find(asked, withStreet: false, in: draft.country) }
        guard !Task.isCancelled else { return }
        isLooking = false
        missedStreet = hasStreet && house == nil && found != nil
        spot = found
        if let town = found?.town, draft.address.town.trimmed.isEmpty || draft.address.town == foundTown {
            foundTown = town
            foundPostcode = asked.postcode
            draft.address.town = town
            if focused == .town { focused = .street }
        }
    }

    private func submit() {
        focused = nil
        guard draft.missing.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        let payload = draft.payload(subdivision: spot?.subdivision ?? APIClient.subdivisionCode)
        Task {
            do {
                let created = try await APIClient.submitPlaceSuggestion(payload)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
                    submitted = created
                    mySuggestions.insert(created, at: 0)
                }
                burst += 1
            } catch {
                errorMessage = (error as NSError).code == 429
                    ? "place.suggest.error.rate_limited".localized
                    : "place.suggest.error.generic".localized
            }
            isSubmitting = false
        }
    }

    private func startOver() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
            draft = SuggestPlaceDraft(country: draft.country)
            foundTown = ""
            spot = nil
            submitted = nil
        }
    }

    private func loadMySuggestions() async {
        guard sessionManager.isAuthenticated else {
            mySuggestions = []
            return
        }
        mySuggestions = (try? await APIClient.fetchMyPlaceSuggestions()) ?? mySuggestions
    }
}
