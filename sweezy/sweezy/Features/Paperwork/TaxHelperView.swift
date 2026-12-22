import SwiftUI

/// Swiss tax return: up to four one-tap questions, one clear answer, then a plan drawn as a road.
struct TaxHelperView: View {
    enum Stage: Equatable {
        case question(Int), result, plan

        var order: Int {
            switch self {
            case .question(let step): return step
            case .result: return 10
            case .plan: return 11
            }
        }
    }

    @EnvironmentObject private var appContainer: AppContainer
    @ObservedObject private var store = PaperworkStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage: Stage
    @State private var draft = TaxAnswers(permit: .s)
    @State private var didLoad = false
    @State private var openStop: TaxPlanStop?
    @State private var showPapers = false
    @State private var isGoingForward = true
    @Namespace private var motion

    private let paperwork = SwissPaperwork.current

    init(stage: Stage = .question(0)) {
        _stage = State(initialValue: stage)
    }

    private var canton: Canton { store.canton(for: appContainer.userProfile) }

    var body: some View {
        ZStack {
            switch stage {
            // The earlier page lies on top, so it fades out over the black shape that grows below it.
            case .question(let step): page { question(step) }.id(step).transition(PaperworkMotion.page).zIndex(Double(-step))
            case .result: page { result }.transition(PaperworkMotion.page).zIndex(-10)
            case .plan: page { plan }.transition(PaperworkMotion.page).zIndex(-11)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(canStepBack)
        .toolbar { toolbar }
        .task { await PaperworkMascot.prepare([.guide, .celebrate], size: 286) }
        .sheet(item: $openStop) { stop in
            if let paperwork {
                TaxStopSheet(stop: stop, answers: draft, canton: canton, paperwork: paperwork)
                    .environmentObject(appContainer)
                    .paperworkZoom(from: stop.rawValue, in: motion)
            }
        }
        .navigationDestination(isPresented: $showPapers) {
            TaxPapersView(taxYear: paperwork?.taxYear ?? 2026)
                .paperworkZoom(from: TaxPlanStop.papers.rawValue, in: motion)
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            draft = store.answers(for: appContainer.userProfile)
            if stage == .question(0), let saved = store.savedAnswers {
                stage = saved.route == .ask ? .result : .plan
            }
            appContainer.telemetry.track(.paperworkOpened, source: "paperwork", meta: ["screen": "tax"])
        }
    }

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(showsIndicators: false) { content().paperworkPage() }
            .accessibilityIdentifier("tax.screen")
    }

    // MARK: Moving between steps

    private var canStepBack: Bool {
        if case .question(let step) = stage { return step > 0 }
        return stage == .result
    }

    private func move(to next: Stage) {
        isGoingForward = next.order > stage.order
        withAnimation(reduceMotion ? nil : PaperworkMotion.morph) { stage = next }
    }

    /// Work is asked even when the answer is already clear: some cantons give self-employed people a later date.
    private func goForward(from step: Int) {
        let needsExtras = draft.permit != .c && !draft.spouseSettled && draft.work == .employed
        switch step {
        case 0: move(to: .question(draft.permit == .c ? 2 : 1))
        case 1: move(to: .question(2))
        case 2 where needsExtras: move(to: .question(3))
        default:
            store.save(draft)
            move(to: .result)
        }
    }

    private func goBack() {
        switch stage {
        case .question(2) where draft.permit == .c: move(to: .question(0))
        case .question(let step): move(to: .question(max(0, step - 1)))
        case .result, .plan: move(to: .question(0))
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if canStepBack {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: goBack) {
                    Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                }
                .tint(JourneyVisual.primaryText)
                .accessibilityLabel("common.back".localized)
                .accessibilityIdentifier("tax.back")
            }
        }
        if case .question(let step) = stage {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 5) {
                    ForEach(0..<4, id: \.self) { index in
                        Capsule()
                            .fill(JourneyVisual.hairline)
                            .overlay(alignment: .leading) {
                                Capsule().fill(JourneyVisual.primaryText).frame(width: index <= step ? 44 : 0)
                            }
                            .frame(width: 44, height: 6)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("paperwork.step".localized(with: step + 1, 4))
            }
        }
    }

    // MARK: Questions

    @ViewBuilder
    private func question(_ step: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("tax.q\(step + 1).title".localized)
                .font(Editorial.display(33))
                .tracking(-1)
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .paperworkSlidesIn(0, forward: isGoingForward)
            switch step {
            case 0: permitQuestion
            case 1: spouseQuestion
            case 2: workQuestion
            default: extrasQuestion
            }
            Button { goForward(from: step) } label: {
                PaperworkButtonLabel(title: "paperwork.next".localized)
                    .matchedGeometryEffect(id: PaperworkMotion.ink, in: motion)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
            .accessibilityIdentifier("tax.next")
            .padding(.top, 4)
        }
    }

    private func pick(_ change: () -> Void) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.7), change)
    }

    private var permitQuestion: some View {
        VStack(alignment: .leading, spacing: 12) {
            PaperworkCantonMenu(store: store)
                .paperworkSlidesIn(1, forward: isGoingForward)
            ForEach(Array(TaxAnswers.Permit.allCases.enumerated()), id: \.element) { index, permit in
                PermitCard(permit: permit, isSelected: draft.permit == permit) {
                    pick { draft.permit = permit }
                }
                .accessibilityIdentifier("tax.permit.\(permit.rawValue)")
                .paperworkSlidesIn(index + 2, forward: isGoingForward)
            }
        }
    }

    private var spouseQuestion: some View {
        VStack(spacing: 12) {
            PaperworkChoiceCard(title: "paperwork.yes".localized, subtitle: "tax.q2.yes".localized, isSelected: draft.spouseSettled, height: 150) {
                Image(systemName: "person.2.fill").font(.system(size: 34, weight: .bold))
            } action: { pick { draft.spouseSettled = true } }
            .accessibilityIdentifier("tax.spouse.yes")
            .paperworkSlidesIn(1, forward: isGoingForward)
            PaperworkChoiceCard(title: "paperwork.no".localized, isSelected: !draft.spouseSettled, height: 120) {
                Image(systemName: "person.fill").font(.system(size: 34, weight: .bold))
            } action: { pick { draft.spouseSettled = false } }
            .accessibilityIdentifier("tax.spouse.no")
            .paperworkSlidesIn(2, forward: isGoingForward)
        }
    }

    private var workQuestion: some View {
        VStack(spacing: 12) {
            ForEach(Array(TaxAnswers.Work.allCases.enumerated()), id: \.element) { index, work in
                PaperworkChoiceCard(title: "tax.work.\(work.rawValue)".localized, isSelected: draft.work == work, height: 124) {
                    Image(systemName: work.icon).font(.system(size: 34, weight: .bold))
                } action: { pick { draft.work = work } }
                .accessibilityIdentifier("tax.work.\(work.rawValue)")
                .paperworkSlidesIn(index + 1, forward: isGoingForward)
            }
        }
    }

    private var extrasQuestion: some View {
        let limits = paperwork?.rules(for: canton)?.tax.assetThresholds
        return VStack(spacing: 12) {
            PaperworkChoiceCard(title: "tax.q4.salary".localized, isSelected: draft.salaryAtLeast120k, height: 140) {
                Text(verbatim: "120 000+")
                    .font(.system(size: 44, weight: .black))
                    .tracking(-1.5)
            } action: { pick { draft.salaryAtLeast120k.toggle() } }
            .accessibilityIdentifier("tax.extra.salary")
            .paperworkSlidesIn(1, forward: isGoingForward)
            PaperworkChoiceCard(
                title: "tax.q4.other".localized,
                subtitle: limits.map { "tax.q4.other.limits".localized(with: Self.money($0.income), Self.money($0.single), Self.money($0.couple)) }
                    ?? "tax.q4.other.canton".localized,
                isSelected: draft.otherIncomeOrAssets,
                height: 150
            ) {
                Image(systemName: "banknote.fill").font(.system(size: 34, weight: .bold))
            } action: { pick { draft.otherIncomeOrAssets.toggle() } }
            .accessibilityIdentifier("tax.extra.other")
            .paperworkSlidesIn(2, forward: isGoingForward)
        }
    }

    static func money(_ value: Int) -> String {
        // Swiss German writes 1’000, not 1.000.
        let locale = AppLanguage.current == .de ? Locale(identifier: "de_CH") : AppLanguage.current.locale
        return value.formatted(.number.grouping(.automatic).locale(locale))
    }

    // MARK: Result

    private var result: some View {
        let route = draft.route
        let isCurrent = paperwork?.isCurrent() ?? false
        let deadline = isCurrent ? paperwork?.taxDeadline(for: draft, canton: canton) : nil
        return VStack(spacing: 14) {
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    Circle()
                        .fill(JourneyVisual.lime)
                        .frame(width: 236, height: 236)
                        .paperworkPops(after: 0.12)
                    PaperworkMascot(pose: route == .ask ? .guide : .celebrate, size: 286)
                        .offset(y: 14)
                        .paperworkPops(after: 0.2, from: CGSize(width: 0, height: 170))
                }
                .frame(height: 262, alignment: .bottom)
                .clipped()
                .padding(.top, 18)
                VStack(spacing: 10) {
                    Text("tax.result.\(route.rawValue).title".localized)
                        .font(Editorial.display(32))
                        .tracking(-0.9)
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .paperworkRises(0, after: 0.24)
                    Text("tax.result.\(route.rawValue).text".localized)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(PaperworkStyle.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .paperworkRises(1, after: 0.24)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.top, 20)
                if route != .ask {
                    dateStrip(deadline)
                        .paperworkRises(2, after: 0.24)
                        .padding(14)
                        .padding(.top, 6)
                } else {
                    Color.clear.frame(height: 26)
                }
            }
            .frame(maxWidth: .infinity)
            .background { PaperworkInk().matchedGeometryEffect(id: PaperworkMotion.ink, in: motion) }
            .overlay { Color.clear.festiveSnow(cornerRadius: 32).paperworkRises(1, after: 0.3) }

            if route == .ask {
                Link(destination: paperwork?.links.taxDocuments ?? URL(string: "https://www.ch.ch/de/steuern-und-finanzen/")!) {
                    PaperworkButtonLabel(title: "tax.result.ask.button".localized, icon: "arrow.up.right")
                }
                .paperworkRises(3, after: 0.24)
                changeAnswersButton.paperworkRises(4, after: 0.24)
            } else {
                Button { move(to: .plan) } label: {
                    PaperworkButtonLabel(title: "tax.plan.title".localized)
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
                .accessibilityIdentifier("tax.openPlan")
                .paperworkRises(3, after: 0.24)
            }
            Text("tax.disclaimer".localized)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .multilineTextAlignment(.center)
                .paperworkRises(4, after: 0.24)
        }
    }

    @ViewBuilder
    private func dateStrip(_ deadline: Date?) -> some View {
        if let deadline, PaperworkDate.daysLeft(to: deadline) >= 0 {
            VStack(spacing: 12) {
                HStack {
                    PaperworkCalendarTile(date: deadline, arrivesAfter: 0.5)
                    Spacer(minLength: 8)
                    PaperworkReminderButton(kind: .tax, title: deadlineTitle, date: deadline, look: .circle)
                        .paperworkPops(after: 0.6)
                    Spacer(minLength: 8)
                    PaperworkDaysRing(days: PaperworkDate.daysLeft(to: deadline), arrivesAfter: 0.5)
                }
                if let note = certaintyNote {
                    Text(note)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(PaperworkStyle.inkSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .background(PaperworkStyle.inkRaised, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        } else {
            HStack(spacing: 14) {
                Image(systemName: "envelope.open.fill")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 60, height: 60)
                    .background(JourneyVisual.lime, in: Circle())
                Text((deadline == nil ? "tax.date.on_form" : "tax.date.passed").localized)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(PaperworkStyle.inkRaised, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }

    private var deadlineTitle: String {
        (draft.route == .ordinary ? "tax.deadline.filing" : draft.route == .required ? "tax.deadline.form" : "tax.deadline.request")
            .localized(with: paperwork?.taxYear ?? 2026)
    }

    /// Says how sure the date is. The federal 31 March needs no note.
    private var certaintyNote: String? {
        guard draft.route == .ordinary, let tax = paperwork?.rules(for: canton)?.tax else { return nil }
        if let tolerance = tax.tolerance.flatMap(PaperworkDate.parse), draft.work != .selfEmployed {
            return "tax.date.tolerance".localized(with: PaperworkDate.dayMonth(tolerance))
        }
        return "tax.date.\(tax.certainty.rawValue)".localized
    }

    private var changeAnswersButton: some View {
        Button { move(to: .question(0)) } label: {
            Text("tax.change_answers".localized)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tax.changeAnswers")
    }

    // MARK: Plan

    private var plan: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 10) {
                Text("tax.plan.title".localized)
                    .font(Editorial.display(33))
                    .tracking(-1)
                    .foregroundColor(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                PaperworkCantonMenu(store: store)
            }
            .paperworkRises(0, after: 0.2)
            if paperwork?.isCurrent() == false {
                PaperworkFact(icon: "clock.arrow.circlepath", text: "tax.outdated".localized(with: paperwork?.taxYear ?? 2026))
            }
            TaxRoad(stops: TaxPlanStop.stops(for: draft.route), motion: motion, highlight: highlight, subtitle: subtitle) { stop in
                if stop == .papers { showPapers = true } else { openStop = stop }
            }
            Button { showPapers = true } label: {
                PaperworkButtonLabel(title: "tax.plan.collect".localized)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
            .accessibilityIdentifier("tax.collect")
            .paperworkRises(0, after: 0.5)
            changeAnswersButton.paperworkRises(1, after: 0.5)
            if let paperwork {
                PaperworkSources(urls: planSources(paperwork), checkedOn: paperwork.checkedOn, note: "tax.disclaimer".localized)
                    .paperworkRises(2, after: 0.5)
            }
        }
    }

    private func planSources(_ paperwork: SwissPaperwork) -> [URL] {
        var urls = [paperwork.links.directTax]
        if let tax = paperwork.rules(for: canton)?.tax {
            urls.insert(contentsOf: [tax.voluntaryURL, tax.source].compactMap { $0 }.prefix(1), at: 0)
        } else {
            urls.insert(paperwork.links.taxDocuments, at: 0)
        }
        return urls
    }

    /// The date that belongs to a stop, shown in a lime pill.
    private func highlight(_ stop: TaxPlanStop) -> String? {
        guard let paperwork, paperwork.isCurrent(), let date = paperwork.taxDeadline(for: draft, canton: canton),
              PaperworkDate.daysLeft(to: date) >= 0 else { return nil }
        let carriesDate: Bool
        switch draft.route {
        case .voluntary: carriesDate = stop == .request
        case .required: carriesDate = stop == .form
        case .ordinary: carriesDate = stop == .filing
        case .ask: carriesDate = false
        }
        return carriesDate ? "paperwork.until".localized(with: PaperworkDate.dayMonth(date)) : nil
    }

    private func subtitle(_ stop: TaxPlanStop) -> String {
        if stop == .papers {
            let done = OfficeChecklistStore.shared.count(TaxPapers.storeKey(taxYear: paperwork?.taxYear ?? 2026))
            return "paperwork.count_of".localized(with: done, TaxPapers.ids.count)
        }
        if stop == .request, paperwork?.rules(for: canton)?.tax.voluntaryOnlineOnly == true {
            return "tax.stop.request.online".localized
        }
        return "tax.stop.\(stop.rawValue).subtitle".localized
    }
}

private extension TaxAnswers.Work {
    var icon: String {
        switch self {
        case .employed: return "briefcase.fill"
        case .selfEmployed: return "storefront.fill"
        case .none: return "house.fill"
        }
    }
}

/// The permit drawn as the card in your wallet.
private struct PermitCard: View {
    let permit: TaxAnswers.Permit
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if permit == .other {
                Text("tax.permit.other".localized)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(isSelected ? .black : JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(isSelected ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
            } else {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(verbatim: permit.rawValue.uppercased())
                            .font(.system(size: isSelected ? 74 : 56, weight: .black))
                            .tracking(-2)
                            .lineLimit(1)
                            .frame(height: isSelected ? 72 : 54)
                        Text("tax.permit.\(permit.rawValue)".localized)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(isSelected ? PaperworkStyle.limeSecondary : JourneyVisual.secondaryText)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    if isSelected {
                        Color.black
                            .frame(width: 88, height: 104)
                            .overlay(alignment: .top) {
                                PaperworkMascot(pose: .guide, size: 142)
                                    .offset(y: 6)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    } else {
                        Image(systemName: "person.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundColor(JourneyVisual.secondaryText.opacity(0.5))
                            .frame(width: 64, height: 74)
                            .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .foregroundColor(isSelected ? .black : JourneyVisual.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(isSelected ? JourneyVisual.lime : JourneyVisual.elevatedSurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .strokeBorder(isSelected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1.5)
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(permit == .other ? "tax.permit.other".localized : "\(permit.rawValue.uppercased()), " + "tax.permit.\(permit.rawValue)".localized)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - The road

enum TaxPlanStop: String, Identifiable, CaseIterable {
    case worth, papers, request, form, filing, more
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .worth: return "scalemass.fill"
        case .papers: return "doc.fill"
        case .request: return "paperplane.fill"
        case .form: return "envelope.fill"
        case .filing: return "flag.fill"
        case .more: return "clock.fill"
        }
    }

    static func stops(for route: TaxRoute) -> [TaxPlanStop] {
        switch route {
        case .voluntary: return [.worth, .papers, .request, .filing]
        case .required: return [.form, .papers, .filing, .more]
        case .ordinary: return [.papers, .filing, .more]
        case .ask: return []
        }
    }
}

/// Steps along a winding road, left and right in turn. Each one opens its details.
/// The road unrolls from the first stop and every stop pops up when the road gets there.
private struct TaxRoad: View {
    let stops: [TaxPlanStop]
    let motion: Namespace.ID
    let highlight: (TaxPlanStop) -> String?
    let subtitle: (TaxPlanStop) -> String
    let open: (TaxPlanStop) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    private let rowHeight: CGFloat = 124
    private let knob: CGFloat = 64
    private let tail: CGFloat = 150

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element) { index, stop in
                row(stop, index: index).frame(height: rowHeight)
            }
            Color.clear.frame(height: tail)
        }
        .background(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                UnrollingRoad(count: stops.count, rowHeight: rowHeight, inset: knob / 2, plays: !reduceMotion, isSnowy: festiveDecor && FestiveSeason.isSeasonNow)
                // The answer card curls up into this roll before the road starts.
                PaperworkInk()
                    .matchedGeometryEffect(id: PaperworkMotion.ink, in: motion)
                    .frame(width: knob, height: knob)
                    .padding(.top, (rowHeight - knob) / 2)
            }
            .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
            Color.clear
                .overlay(alignment: stops.count.isMultiple(of: 2) ? .bottomLeading : .bottomTrailing) {
                    PaperworkMascot(pose: .guide, size: 196)
                        .offset(y: 46)
                        .paperworkPops(after: RoadTimeline.end(stops: stops.count) - 0.3, from: CGSize(width: 0, height: 190))
                }
                .frame(height: tail + 20)
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(JourneyVisual.hairline).frame(height: 1)
        }
        .onAppear { isOpen = true }
        .task { await tapAlong() }
    }

    /// One light tap for each stop, in time with the road.
    private func tapAlong() async {
        guard !reduceMotion else { return }
        let feedback = UIImpactFeedbackGenerator(style: .rigid)
        feedback.prepare()
        for index in stops.indices {
            let wait = index == 0 ? RoadTimeline.start : RoadTimeline.hop
            guard (try? await Task.sleep(for: .seconds(wait))) != nil else { return }
            feedback.impactOccurred(intensity: 0.55 + 0.12 * CGFloat(index))
        }
    }

    private func timing(_ index: Int, after extra: Double = 0) -> Animation? {
        reduceMotion ? nil : PaperworkMotion.pop.delay(RoadTimeline.arrival(at: index) + extra)
    }

    private func row(_ stop: TaxPlanStop, index: Int) -> some View {
        let isLeft = index.isMultiple(of: 2)
        return Button { open(stop) } label: {
            HStack(spacing: 14) {
                if !isLeft { Spacer(minLength: 0) }
                if !isLeft { label(stop, index: index, alignment: .trailing) }
                Image(systemName: stop.icon)
                    .font(.system(size: 23, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: knob, height: knob)
                    .background(index == 0 ? JourneyVisual.lime : Color.white, in: Circle())
                    .overlay { Circle().strokeBorder(PaperworkStyle.ink, lineWidth: 5) }
                    .paperworkZoomSource(stop.rawValue, in: motion)
                    .scaleEffect(isOpen ? 1 : 0.01)
                    .animation(timing(index), value: isOpen)
                if isLeft { label(stop, index: index, alignment: .leading) }
                if isLeft { Spacer(minLength: 0) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["tax.stop.\(stop.rawValue).title".localized, highlight(stop) ?? subtitle(stop)].joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("tax.stop.\(stop.rawValue)")
    }

    private func label(_ stop: TaxPlanStop, index: Int, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text("tax.stop.\(stop.rawValue).title".localized)
                .font(.system(size: 21, weight: .heavy))
                .tracking(-0.4)
                .foregroundColor(JourneyVisual.primaryText)
            if let highlight = highlight(stop) {
                Text(highlight)
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundColor(.black)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(JourneyVisual.lime, in: Capsule())
            } else {
                Text(subtitle(stop))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
        }
        .lineLimit(2)
        .minimumScaleFactor(0.8)
        .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
        .offset(x: isOpen ? 0 : (alignment == .leading ? -34 : 34))
        .opacity(isOpen ? 1 : 0)
        .animation(timing(index, after: 0.07), value: isOpen)
    }
}

// MARK: - Details of one stop

private struct TaxStopSheet: View {
    let stop: TaxPlanStop
    let answers: TaxAnswers
    let canton: Canton
    let paperwork: SwissPaperwork
    @EnvironmentObject private var appContainer: AppContainer

    private var tax: SwissPaperwork.Tax? { paperwork.rules(for: canton)?.tax }
    private var deadline: Date? {
        guard paperwork.isCurrent(), let date = paperwork.taxDeadline(for: answers, canton: canton),
              PaperworkDate.daysLeft(to: date) >= 0 else { return nil }
        return date
    }

    var body: some View {
        PaperworkSheet(icon: stop.icon, title: "tax.stop.\(stop.rawValue).title".localized) {
            switch stop {
            case .worth: worth
            case .request: request
            case .form: form
            case .filing: filing
            case .more: more
            case .papers: EmptyView()
            }
        }
        .presentationDetents(stop == .worth ? [.large] : [.medium, .large])
    }

    private var worth: some View {
        Group {
            PaperworkFact(icon: "plusminus", text: "tax.worth.count".localized)
            VStack(alignment: .leading, spacing: 10) {
                Text("tax.worth.costs".localized)
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(["childcare", "training", "medical", "pension"], id: \.self) { id in
                        HStack(spacing: 9) {
                            Image(systemName: TaxPapersView.icon(id)).font(.system(size: 17, weight: .bold))
                            Text("tax.paper.\(id)".localized)
                                .font(.system(size: 15, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Spacer(minLength: 0)
                        }
                        .foregroundColor(JourneyVisual.primaryText)
                        .padding(14)
                        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
            }
            PaperworkFact(icon: "arrow.uturn.backward", text: "tax.worth.no_way_back".localized)
            if answers.permit == .s, let note = tax?.protectionNote {
                PaperworkFact(icon: "exclamationmark", text: note.current)
            }
            sources([tax?.voluntaryURL, answers.permit == .s ? tax?.protectionSource : nil, paperwork.links.directTax])
        }
    }

    private var request: some View {
        Group {
            if let deadline {
                PaperworkFact(icon: "calendar", text: "tax.request.until".localized(with: PaperworkDate.full(deadline)))
            }
            PaperworkFact(icon: "figure.walk.departure", text: "tax.request.leaving".localized)
            if let url = tax?.voluntaryURL {
                Link(destination: url) {
                    PaperworkButtonLabel(title: "tax.request.open".localized, icon: "arrow.up.right")
                }
            } else if canton.writesInGerman {
                letterLink(.voluntaryTaxRequest)
            } else {
                PaperworkFact(icon: "building.columns.fill", text: "tax.request.office".localized)
            }
            if let deadline {
                PaperworkReminderButton(kind: .tax, title: "tax.deadline.request".localized(with: paperwork.taxYear), date: deadline)
            }
            sources([tax?.voluntaryURL, paperwork.links.directTax])
        }
    }

    private var form: some View {
        Group {
            PaperworkFact(icon: "envelope.fill", text: "tax.form.arrives".localized)
            if let deadline {
                PaperworkFact(icon: "phone.fill", text: "tax.form.missing".localized(with: PaperworkDate.full(deadline)))
                PaperworkReminderButton(kind: .tax, title: "tax.deadline.form".localized(with: paperwork.taxYear), date: deadline)
            }
            sources([paperwork.links.directTax, paperwork.links.sourceTax])
        }
    }

    private var filing: some View {
        Group {
            if answers.route == .ordinary {
                if let deadline {
                    PaperworkFact(icon: "calendar", text: PaperworkDate.full(deadline))
                    if let tax { PaperworkFact(icon: "doc.text.magnifyingglass", text: "tax.date.\(tax.certainty.rawValue)".localized) }
                    PaperworkReminderButton(kind: .tax, title: "tax.deadline.filing".localized(with: paperwork.taxYear), date: deadline)
                } else {
                    PaperworkFact(icon: "doc.text.magnifyingglass", text: "tax.date.on_form".localized)
                }
            } else {
                PaperworkFact(icon: "doc.text.magnifyingglass", text: "tax.filing.after_request".localized)
            }
            if let late = tax?.late {
                PaperworkFact(icon: "exclamationmark", text: late.current)
            }
            sources([tax?.source ?? paperwork.links.taxDocuments])
        }
    }

    private var more: some View {
        Group {
            if let tax {
                PaperworkFact(icon: "clock.fill", text: tax.extensionText.current)
                Link(destination: tax.extensionSource) {
                    PaperworkButtonLabel(title: "tax.more.open".localized, icon: "arrow.up.right")
                }
            } else {
                PaperworkFact(icon: "clock.fill", text: "tax.more.ask".localized)
                if canton.writesInGerman { letterLink(.taxExtension) }
            }
            sources([tax?.extensionSource ?? paperwork.links.taxDocuments])
        }
    }

    @ViewBuilder
    private func letterLink(_ letter: PaperworkLetter) -> some View {
        if let template = letter.template(in: appContainer.contentService.templates) {
            NavigationLink {
                TemplateDetailView(template: template, initialValues: PaperworkLetter.commonValues(for: appContainer.userProfile))
            } label: {
                PaperworkButtonLabel(title: "paperwork.letter.fill".localized, icon: "pencil.line")
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
            .accessibilityIdentifier("tax.letter")
        }
    }

    private func sources(_ urls: [URL?]) -> some View {
        PaperworkSources(urls: urls.compactMap { $0 }, checkedOn: paperwork.checkedOn, note: "tax.disclaimer".localized)
    }
}

// MARK: - Papers

struct TaxPapersView: View {
    let taxYear: Int
    @ObservedObject private var store = OfficeChecklistStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reaction = 0

    private var key: String { TaxPapers.storeKey(taxYear: taxYear) }

    static func icon(_ id: String) -> String {
        switch id {
        case "salary": return "banknote.fill"
        case "accounts": return "building.columns.fill"
        case "insurance": return "cross.case.fill"
        case "medical": return "pills.fill"
        case "childcare": return "figure.and.child.holdinghands"
        case "training": return "graduationcap.fill"
        default: return "umbrella.fill"
        }
    }

    var body: some View {
        let done = store.count(key)
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                hero(done: done).paperworkRises()
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(Array(TaxPapers.ids.enumerated()), id: \.element) { index, id in
                        PaperworkPaperTile(title: "tax.paper.\(id)".localized, icon: Self.icon(id), isOn: store.isChecked(key, index)) {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { store.toggle(key, index) }
                            if store.count(key) == TaxPapers.ids.count { reaction += 1 }
                        }
                        .accessibilityIdentifier("tax.paper.\(id)")
                        .paperworkDealt(index)
                    }
                    NavigationLink { LetterExplainerView() } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            Image(systemName: "camera.fill")
                                .font(.system(size: 25, weight: .semibold))
                                .foregroundColor(JourneyVisual.lime)
                            Spacer(minLength: 0)
                            Text("tax.papers.explain".localized)
                                .font(.system(size: 17, weight: .heavy))
                                .foregroundColor(.white)
                                .multilineTextAlignment(.leading)
                                .minimumScaleFactor(0.8)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 114)
                        .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
                    .accessibilityIdentifier("tax.papers.explain")
                    .paperworkDealt(TaxPapers.ids.count)
                }
                Text("tax.papers.private".localized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
            }
            .paperworkPage()
        }
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("tax.papers")
    }

    private func hero(done: Int) -> some View {
        ZStack(alignment: .leading) {
            PaperworkStyle.ink
            Circle()
                .fill(JourneyVisual.lime)
                .frame(width: 184, height: 184)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(x: 10, y: 26)
            SweezyCompanion(pose: .documents, size: 178, reaction: reaction)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(x: 6, y: 9)
            VStack(alignment: .leading, spacing: 6) {
                (Text(verbatim: "\(done)").foregroundColor(.white)
                    + Text(verbatim: "/\(TaxPapers.ids.count)").foregroundColor(Color(red: 0.55, green: 0.58, blue: 0.52)))
                    .font(.system(size: 74, weight: .black))
                    .tracking(-3)
                    .contentTransition(.numericText(value: Double(done)))
                Text("tax.papers.ready".localized)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(.white)
            }
            .padding(.leading, 22)
        }
        .frame(height: 166)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("paperwork.count_of".localized(with: done, TaxPapers.ids.count) + ", " + "tax.papers.ready".localized)
        .accessibilityAddTraits(.isHeader)
    }
}
