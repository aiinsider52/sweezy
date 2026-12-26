import SwiftUI

/// The tax helper for the country the person lives in. Every entry point opens this view.
struct TaxHelperView: View {
    @EnvironmentObject private var appContainer: AppContainer

    private var country: ResidenceCountry {
        appContainer.userProfile?.country
            ?? ResidenceCountry(rawValue: APIClient.countryCode)
            ?? .switzerland
    }

    var body: some View {
        switch country {
        case .switzerland: SwissTaxView()
        case .germany, .austria: CountryTaxView(country: country).id(country)
        }
    }

    static func money(_ value: Int) -> String {
        // Swiss German writes 1’000, not 1.000.
        let locale = AppLanguage.current == .de ? Locale(identifier: "de_CH") : AppLanguage.current.locale
        return value.formatted(.number.grouping(.automatic).locale(locale))
    }
}

/// Swiss tax return: up to four one-tap questions, one clear answer, then a plan drawn as a road.
struct SwissTaxView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @ObservedObject private var store = PaperworkStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage: PaperworkStage
    @State private var draft = TaxAnswers(permit: .s)
    @State private var didLoad = false
    @State private var openStop: TaxPlanStop?
    @State private var showPapers = false
    @State private var isGoingForward = true
    @Namespace private var motion

    private let paperwork = SwissPaperwork.current

    init(stage: PaperworkStage = .question(0)) {
        _stage = State(initialValue: stage)
    }

    private var canton: Canton { store.canton(for: appContainer.userProfile) }

    var body: some View {
        PaperworkFlow(stage: stage, goBack: goBack) { step in
            question(step)
        } answer: {
            result
        } plan: {
            plan
        }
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

    // MARK: Moving between steps

    private func move(to next: PaperworkStage) {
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

    // MARK: Questions

    private func question(_ step: Int) -> some View {
        PaperworkQuestion(title: "tax.q\(step + 1).title".localized, isGoingForward: isGoingForward, motion: motion) {
            goForward(from: step)
        } choices: {
            switch step {
            case 0: permitQuestion
            case 1: spouseQuestion
            case 2: workQuestion
            default: extrasQuestion
            }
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
                subtitle: limits.map { "tax.q4.other.limits".localized(with: TaxHelperView.money($0.income), TaxHelperView.money($0.single), TaxHelperView.money($0.couple)) }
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

    // MARK: Result

    private var result: some View {
        let route = draft.route
        let isCurrent = paperwork?.isCurrent() ?? false
        let deadline = isCurrent ? paperwork?.taxDeadline(for: draft, canton: canton) : nil
        return VStack(spacing: 14) {
            PaperworkAnswerCard(
                pose: route == .ask ? .guide : .celebrate,
                title: "tax.result.\(route.rawValue).title".localized,
                text: "tax.result.\(route.rawValue).text".localized,
                motion: motion
            ) {
                if route != .ask {
                    PaperworkDateStrip(deadline: deadline, reminderTitle: deadlineTitle, note: certaintyNote)
                        .paperworkRises(2, after: 0.24)
                        .padding(14)
                        .padding(.top, 6)
                } else {
                    Color.clear.frame(height: 26)
                }
            }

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
        PaperworkChangeAnswersButton { move(to: .question(0)) }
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
            PaperworkRoad(stops: roadStops, motion: motion) { id in
                if id == TaxPlanStop.papers.rawValue { showPapers = true } else { openStop = TaxPlanStop(rawValue: id) }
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

    private var roadStops: [PaperworkRoadStop] {
        TaxPlanStop.stops(for: draft.route).map {
            PaperworkRoadStop(id: $0.rawValue, icon: $0.icon, title: "tax.stop.\($0.rawValue).title".localized, subtitle: subtitle($0), highlight: highlight($0))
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

// MARK: - Details of one stop

private struct TaxStopSheet: View {
    let stop: TaxPlanStop
    let answers: TaxAnswers
    let canton: Canton
    let paperwork: SwissPaperwork
    @EnvironmentObject private var appContainer: AppContainer
    @State private var height: PresentationDetent = .medium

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
        .paperworkSheetHeight($height, isTall: stop == .worth)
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
                    .onAppear { height = .large }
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

    private var papers: [PaperworkPaper] {
        TaxPapers.ids.enumerated().map { index, id in
            PaperworkPaper(id: id, index: index, title: "tax.paper.\(id)".localized, icon: Self.icon(id))
        }
    }

    var body: some View {
        PaperworkPapersView(storeKey: TaxPapers.storeKey(taxYear: taxYear), papers: papers)
    }
}
