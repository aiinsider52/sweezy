import SwiftUI

/// What to look for, where, and the list.
struct JobsSearchScreen: View {
    @ObservedObject var store: JobsStore
    let go: (JobsView.Route) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isTyping: Bool
    @AccessibilityFocusState private var spokenCard: String?
    @State private var isAddingAlert = false

    private var country: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                title.padding(.top, 14)
                field.padding(.top, 16)
                if isTyping {
                    helper.padding(.top, 20)
                } else {
                    if store.query.trimmed.isEmpty { stickers.padding(.top, 20) }
                    filterChips.padding(.top, store.query.trimmed.isEmpty ? 14 : 12)
                    if store.isSignedIn { cvStrip.padding(.top, 14) } else { guestGate.padding(.top, 14) }
                    results
                }
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.bottom, 120)
        }
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await store.search() }
        .overlay(alignment: .bottom) { alertButton }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: isTyping)
        .onChange(of: store.phase) { _, phase in announce(phase) }
    }

    // MARK: Top

    private var title: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("jobs.title".localized).jobsTitle(32)
            Text("jobs.subtitle.\(country.rawValue.lowercased())".localized)
                .jobsFont(16, .medium)
                .foregroundColor(JourneyVisual.secondaryText)
        }
    }

    private var field: some View {
        HStack(spacing: 11) {
            Image(systemName: "magnifyingglass").jobsFont(18, .bold).foregroundColor(JourneyVisual.primaryText)
            TextField("", text: $store.query, prompt: Text("jobs.search.placeholder".localized).foregroundColor(JourneyVisual.secondaryText))
                .jobsFont(17, .semibold)
                .foregroundColor(JourneyVisual.primaryText)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .focused($isTyping)
                .onSubmit { search() }
                .accessibilityLabel("jobs.search.placeholder".localized)
                .accessibilityIdentifier("jobs.search.field")
            if !store.query.isEmpty {
                Button {
                    store.query = ""
                    if !isTyping { search() }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .jobsFont(18, .bold)
                        .foregroundColor(JourneyVisual.secondaryText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("jobs.search.clear".localized)
                .accessibilityIdentifier("jobs.search.clear")
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, store.query.isEmpty ? 18 : 6)
        .frame(minHeight: 56)
        .cvBox(isFocused: isTyping, cornerRadius: 28)
        .contentShape(Rectangle())
        .onTapGesture { isTyping = true }
    }

    private func search(_ text: String? = nil) {
        if let text { store.query = text }
        isTyping = false
        Task { await store.search() }
    }

    // MARK: While typing

    private var helper: some View {
        VStack(alignment: .leading, spacing: 22) {
            let offers = store.catalog.suggestions(for: store.query)
            if !offers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("jobs.search.professions".localized).jobsFont(15, .bold, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
                    ForEach(offers) { item in
                        Button { search(item.name) } label: {
                            HStack(spacing: 13) {
                                JobIcon(occupation: item, size: 42)
                                Text(item.name).jobsFont(17, .bold).foregroundColor(JourneyVisual.primaryText)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.left").jobsFont(14, .bold).foregroundColor(JourneyVisual.secondaryText)
                            }
                            .frame(minHeight: 56)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("jobs.suggestion.\(item.id)")
                    }
                }
            }
            if !store.recent.isEmpty, store.query.trimmed.count < 2 {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("jobs.search.recent".localized).jobsFont(15, .bold, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
                        Spacer(minLength: 8)
                        Button("jobs.search.recent.clear".localized) { withAnimation { store.forgetRecent() } }
                            .jobsFont(15, .bold, relativeTo: .subheadline)
                            .foregroundColor(JourneyVisual.primaryText)
                            .frame(minHeight: 44)
                    }
                    ForEach(store.recent, id: \.self) { text in
                        Button { search(text) } label: {
                            HStack(spacing: 13) {
                                Image(systemName: "clock").jobsFont(16, .bold).foregroundColor(JourneyVisual.secondaryText).frame(width: 42)
                                Text(text).jobsFont(17, .semibold).foregroundColor(JourneyVisual.primaryText)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 320, alignment: .topLeading)
    }

    // MARK: Professions

    private static let firstOffers = ["cleaning", "kitchen_help", "warehouse", "sales", "care", "driver", "construction", "housekeeping", "office", "it"]

    private var offers: [JobCatalog.Occupation] {
        let own = store.resume.flatMap { cv in
            ([cv.personal.title] + cv.experience.map(\.role)).lazy.compactMap { store.catalog.occupation(ofTitle: $0) }.first
        }
        let rest = Self.firstOffers.compactMap { store.catalog.occupation($0) }
        return [own].compactMap { $0 } + rest.filter { $0.id != own?.id }
    }

    private var stickers: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(offers) { item in
                    Button { search(item.name) } label: {
                        VStack(spacing: 7) {
                            JobIcon(occupation: item, size: 56)
                            Text(item.name)
                                .jobsFont(13, .semibold, relativeTo: .footnote)
                                .foregroundColor(JourneyVisual.primaryText)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(width: typeSize.isAccessibilitySize ? 150 : 82)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.93, hapticStyle: .light))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.name)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("jobs.occupation.\(item.id)")
                }
            }
            .padding(.horizontal, Editorial.pagePadding)
        }
        .padding(.horizontal, -Editorial.pagePadding)
    }

    // MARK: Filters

    private struct Chip: Identifiable {
        let id: String
        let title: String
        let icon: String
        let isOn: Bool
        let tap: () -> Void
        /// Nil: tapping again is enough.
        var clear: (() -> Void)?
    }

    private var chips: [Chip] {
        let filters = store.filters
        var list = [Chip(id: "where", title: placeName ?? "jobs.filter.where".localized, icon: "mappin.and.ellipse", isOn: filters.hasPlace,
                         tap: { go(.filters) }, clear: { change { $0.place = ""; $0.region = nil } })]
        if store.hasAllFilters {
            list.append(Chip(id: "german", title: filters.germanMax.map { Self.german($0) } ?? "jobs.filter.german".localized, icon: "bubble.left.and.text.bubble.right",
                             isOn: filters.germanMax != nil, tap: { go(.filters) }, clear: { change { $0.germanMax = nil } }))
        }
        list.append(Chip(id: "no_experience", title: "jobs.filter.no_experience".localized, icon: "figure.wave", isOn: filters.noExperience,
                         tap: { change { $0.noExperience.toggle() } }))
        if store.hasAllFilters {
            list.append(Chip(id: "part", title: "jobs.filter.part".localized, icon: "clock", isOn: filters.workload == "part",
                             tap: { change { $0.workload = $0.workload == "part" ? nil : "part" } }))
        }
        return list
    }

    static func german(_ level: String) -> String {
        level == "none" ? "jobs.card.german.none".localized : "jobs.filter.german.upto".localized(with: level == "c2" ? "C1+" : level.uppercased())
    }

    private var placeName: String? {
        if let region = store.filters.region { return CountryCatalog.subdivisionName(country: country, code: region) }
        let place = store.filters.place.trimmed
        return place.isEmpty ? nil : place
    }

    private func change(_ edit: (inout JobsStore.Filters) -> Void) {
        var filters = store.filters
        edit(&filters)
        guard filters != store.filters else { return }
        store.filters = filters
        Task { await store.search() }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { go(.filters) } label: {
                    let count = store.filters.activeCount
                    HStack(spacing: 7) {
                        Image(systemName: "slider.horizontal.3").jobsFont(15, .bold, relativeTo: .subheadline)
                        if count > 0 {
                            Text(verbatim: "\(count)")
                                .jobsFont(13, .black, relativeTo: .footnote, digits: true)
                                .foregroundColor(.black)
                                .frame(minWidth: 22, minHeight: 22)
                                .background(JourneyVisual.lime, in: Circle())
                        }
                    }
                    .foregroundColor(JourneyVisual.primaryText)
                    .padding(.horizontal, 15)
                    .frame(minHeight: 44)
                    .background(JourneyVisual.softSurface, in: Capsule())
                    .overlay { Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
                .accessibilityLabel(store.filters.activeCount > 0 ? "jobs.filter.active".localized(with: store.filters.activeCount) : "jobs.filter.title".localized)
                .accessibilityIdentifier("jobs.filters")
                ForEach(chips) { chip in chipView(chip) }
            }
            .padding(.horizontal, Editorial.pagePadding)
        }
        .padding(.horizontal, -Editorial.pagePadding)
        .sensoryFeedback(.selection, trigger: store.filters)
    }

    private func chipView(_ chip: Chip) -> some View {
        let isDark = colorScheme == .dark
        return HStack(spacing: 0) {
            Button(action: chip.tap) {
                HStack(spacing: 7) {
                    if !chip.isOn { Image(systemName: chip.icon).jobsFont(13, .bold, relativeTo: .subheadline) }
                    Text(chip.title).jobsFont(15, .bold, relativeTo: .subheadline)
                    if chip.isOn, chip.clear == nil { Image(systemName: "xmark").jobsFont(11, .black, relativeTo: .subheadline) }
                }
                .padding(.leading, 15)
                .padding(.trailing, chip.isOn && chip.clear != nil ? 4 : 15)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(chip.isOn ? .isSelected : [])
            .accessibilityIdentifier("jobs.chip.\(chip.id)")
            if chip.isOn, let clear = chip.clear {
                Button(action: clear) {
                    Image(systemName: "xmark").jobsFont(11, .black, relativeTo: .subheadline).frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("jobs.filter.remove".localized(with: chip.title))
            }
        }
        .foregroundColor(chip.isOn ? (isDark ? .black : .white) : JourneyVisual.primaryText)
        .background(chip.isOn ? (isDark ? Color.white : PaperworkStyle.ink) : Color.clear, in: Capsule())
        .overlay { Capsule().strokeBorder(chip.isOn ? Color.clear : JourneyVisual.softBorder, lineWidth: 1.5) }
    }

    // MARK: The CV and the account

    private var cvStrip: some View {
        let snapshot = CareerProfileSnapshot(resume: store.resume)
        return Button { go(.cv) } label: {
            HStack(spacing: 14) {
                if store.resume == nil {
                    PaperworkMascot(pose: .documents, size: 62)
                } else {
                    ZStack {
                        JobRing(score: snapshot.completion, color: JourneyVisual.lime, track: Color.white.opacity(0.16), size: 50, lineWidth: 6)
                        Text(verbatim: "\(snapshot.completion)").font(.system(size: 16, weight: .black).monospacedDigit()).foregroundColor(.white)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text((store.resume == nil ? "jobs.cv.strip.empty.title" : "jobs.cv.strip.title").localized)
                        .jobsFont(17, .heavy, relativeTo: .headline)
                        .foregroundColor(.white)
                    Text(cvLine(snapshot))
                        .jobsFont(14, .medium, relativeTo: .subheadline)
                        .foregroundColor(PaperworkStyle.inkSecondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 16, weight: .black))
                        .foregroundColor(.black)
                        .frame(width: 40, height: 40)
                        .background(JourneyVisual.lime, in: Circle())
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .festiveSnow(cornerRadius: 28)
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("careerHub.primaryAction")
    }

    private func cvLine(_ snapshot: CareerProfileSnapshot) -> String {
        guard store.resume != nil else { return "jobs.cv.strip.empty.text".localized }
        let ready = "jobs.cv.strip.ready".localized(with: snapshot.completion)
        return snapshot.nextMissingSection.map { "\(ready). " + "jobs.cv.strip.add".localized(with: $0) } ?? ready
    }

    private var guestGate: some View {
        VStack(alignment: .leading, spacing: 14) {
            StoryScene(name: "jobs", height: 132, cornerRadius: 22)
            VStack(alignment: .leading, spacing: 4) {
                Text("jobs.guest.title".localized)
                    .jobsFont(20, .heavy, relativeTo: .headline)
                    .tracking(-0.3)
                    .foregroundColor(JourneyVisual.primaryText)
                Text("jobs.guest.text".localized)
                    .jobsFont(15, .medium, relativeTo: .subheadline)
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            Button { go(.signIn) } label: { JobMainLabel(title: "jobs.guest.action".localized) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .accessibilityIdentifier("careerHub.signIn")
        }
        .jobsCard(padding: 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("careerHub.guestGate")
    }

    // MARK: The list

    @ViewBuilder
    private var results: some View {
        switch store.phase {
        case .idle, .loading:
            if store.jobs.isEmpty || store.phase == .idle {
                VStack(spacing: 12) { ForEach(0..<4, id: \.self) { _ in JobCardSkeleton() } }
                    .shimmering()
                    .padding(.top, 18)
                    .accessibilityElement()
                    .accessibilityLabel("jobs.state.loading".localized)
            } else {
                sortLine
                list.opacity(0.45).allowsHitTesting(false)
            }
        case .ready:
            sortLine
            list
            if store.isLoadingMore { JobCardSkeleton().shimmering().padding(.top, 12) }
            if store.loadMoreFailed { moreFailed }
            outside
        case .offline(let date?):
            JobNote(icon: "wifi.slash", text: "jobs.state.offline".localized(with: date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)))
                .padding(.top, 14)
            list
        case .offline(nil):
            state("jobs.state.offline.title", "jobs.state.offline.text", spot: .offline, action: "jobs.state.retry") { search() }
        case .failed:
            state("jobs.state.down.title", "jobs.state.down.text", spot: .offline, action: "jobs.state.retry") { search() }
            outside
        case .signIn:
            state("jobs.state.sign_in.title", "jobs.state.sign_in.text", spot: .locked, action: "jobs.guest.action") { go(.signIn) }
        case .empty:
            nothing
            outside
        }
    }

    private var list: some View {
        ForEach(Array(store.jobs.enumerated()), id: \.element.id) { index, job in
            JobCardView(job: job, occupation: store.catalog.occupation(job.occupation), fit: store.fit(for: job), status: store.visibleStatus(of: job)) {
                go(.job(job))
            } save: {
                if store.isSignedIn { Task { await store.toggleSaved(job) } } else { go(.signIn) }
            }
            .modifier(FirstCards(index: index))
            .padding(.top, 12)
            .accessibilityFocused($spokenCard, equals: job.id)
            .task { await store.loadMoreIfNeeded(after: job) }
        }
    }

    private var sortLine: some View {
        Menu {
            Picker("jobs.sort.title".localized, selection: Binding { store.sort } set: { store.sort = $0; Task { await store.search() } }) {
                Text("jobs.sort.newest".localized).tag(JobsStore.Sort.newest)
                if store.canSortByCV { Text("jobs.sort.best".localized).tag(JobsStore.Sort.best) }
                if !store.query.trimmed.isEmpty { Text("jobs.sort.relevance".localized).tag(JobsStore.Sort.relevance) }
            }
        } label: {
            HStack(spacing: 6) {
                Text("jobs.sort.\(store.sort.rawValue)".localized)
                Image(systemName: "chevron.down").jobsFont(11, .black, relativeTo: .subheadline)
            }
            .jobsFont(16, .heavy, relativeTo: .subheadline)
            .foregroundColor(JourneyVisual.primaryText)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .padding(.top, 14)
        .accessibilityLabel("jobs.sort.title".localized + ": " + "jobs.sort.\(store.sort.rawValue)".localized)
        .accessibilityIdentifier("jobs.sort")
    }

    private var moreFailed: some View {
        HStack(spacing: 12) {
            Text("jobs.state.more_failed".localized).jobsFont(15, .semibold, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
            Spacer(minLength: 0)
            Button("jobs.state.retry".localized) { Task { await store.loadMore() } }
                .jobsFont(15, .heavy, relativeTo: .subheadline)
                .foregroundColor(JourneyVisual.primaryText)
                .frame(minHeight: 44)
        }
        .padding(.top, 12)
    }

    private func state(_ title: String, _ text: String, spot: EmptyStateSpot, action: String, run: @escaping () -> Void) -> some View {
        MascotEmptyState(title: title.localized, subtitle: text.localized, actionTitle: action.localized, actionIdentifier: "jobs.state.action", spot: spot, action: run)
            .padding(.top, 18)
    }

    // MARK: Nothing found

    /// The filters that are on, each with a way to take it off. The narrowest ones come first.
    private var widening: [(title: String, run: () -> Void)] {
        let filters = store.filters
        var list: [(title: String, run: () -> Void)] = []
        if filters.hasPlace { list.append(("jobs.state.none.country".localized, { change { $0.place = ""; $0.region = nil } })) }
        func remove(_ title: String, _ edit: @escaping (inout JobsStore.Filters) -> Void) {
            list.append(("jobs.filter.remove".localized(with: title), { change(edit) }))
        }
        if let kind = filters.applyKind { remove("jobs.filter.apply.\(kind)".localized) { $0.applyKind = nil } }
        if filters.minSalary != nil { remove("jobs.filter.salary".localized) { $0.minSalary = nil } }
        if let level = filters.germanMax { remove(Self.german(level)) { $0.germanMax = nil } }
        if filters.noExperience { remove("jobs.filter.no_experience".localized) { $0.noExperience = false } }
        if filters.noDegree { remove("jobs.filter.no_degree".localized) { $0.noDegree = false } }
        if filters.remote { remove("jobs.filter.remote".localized) { $0.remote = false } }
        if let workload = filters.workload { remove("jobs.filter.\(workload)".localized) { $0.workload = nil } }
        if let days = filters.postedWithin { remove("jobs.filter.posted.days".localized(with: days)) { $0.postedWithin = nil } }
        return list
    }

    private var nothing: some View {
        VStack(alignment: .leading, spacing: 12) {
            MascotEmptyState(title: "jobs.state.none.title".localized, subtitle: "jobs.state.none.text".localized, spot: .noResults)
            FlowLayout(spacing: 8) {
                ForEach(widening.prefix(3), id: \.title) { item in
                    CVChip(title: item.title, icon: "xmark", action: item.run)
                }
            }
        }
        .padding(.top, 18)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("jobs.state.empty")
    }

    @ViewBuilder
    private var outside: some View {
        if !store.outsideLinks.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("jobs.outside.title".localized).jobsFont(20, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
                Text("jobs.outside.text".localized)
                    .jobsFont(15, .medium, relativeTo: .subheadline)
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)
                ForEach(store.outsideLinks, id: \.self) { link in
                    if let page = URL.webPage(link.url) {
                        Button { go(.page(page)) } label: {
                            HStack(spacing: 12) {
                                Text(verbatim: link.title).jobsFont(17, .bold).foregroundColor(JourneyVisual.primaryText)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.right").jobsFont(15, .black).foregroundColor(JourneyVisual.primaryText)
                            }
                            .frame(minHeight: 54)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.top, 30)
        }
    }

    // MARK: Alert

    @ViewBuilder
    private var alertButton: some View {
        if store.canAddAlert, !isTyping, store.notice == nil {
            let isOn = store.hasAlertForSearch
            Button {
                guard !isOn, !isAddingAlert else { return go(.alerts) }
                isAddingAlert = true
                Task {
                    let isAdded = await store.addAlert()
                    isAddingAlert = false
                    guard isAdded else { return }
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    if await JobPush.state() != .on { go(.alerts) }
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: isOn ? "checkmark" : "bell.fill")
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundColor(JourneyVisual.lime)
                    Text((isOn ? "jobs.alert.added" : "jobs.alert.add").localized)
                }
                .jobsFont(16, .heavy, relativeTo: .subheadline)
                .foregroundColor(.white)
                .padding(.horizontal, 20)
                .frame(minHeight: 52)
                .background(PaperworkStyle.ink, in: Capsule())
                .overlay { Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1) }
                .shadow(color: .black.opacity(0.24), radius: 16, y: 8)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
            .padding(.bottom, 14)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .accessibilityIdentifier("jobs.alert.add")
        }
    }

    private func announce(_ phase: JobsStore.Phase) {
        switch phase {
        case .ready:
            guard !store.searchedText.isEmpty || store.filters.activeCount > 0 else { return }
            UIAccessibility.post(notification: .announcement, argument: "jobs.state.announce".localized)
            spokenCard = store.jobs.first?.id
        case .empty: UIAccessibility.post(notification: .announcement, argument: "jobs.state.none.title".localized)
        default: break
        }
    }
}

/// Only the cards one sees first arrive with a movement. The ones below would otherwise jump while scrolling.
private struct FirstCards: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        if index < 6 { content.paperworkRises(index) } else { content }
    }
}
