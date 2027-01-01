import SwiftUI

/// The tax helper for Germany and Austria: the questions that matter, one clear answer, then the road.
/// Looks and moves like `SwissTaxView`. Rules are in `CountryTaxCase`, facts in `tax_rules_de/at.json`.
struct CountryTaxView: View {
    let country: ResidenceCountry
    @EnvironmentObject private var appContainer: AppContainer
    @ObservedObject private var store = PaperworkStore.shared
    @ObservedObject private var checklist = OfficeChecklistStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage: PaperworkStage
    @State private var draft = CountryTaxAnswers()
    @State private var didLoad = false
    @State private var openStop: CountryTaxStop?
    @State private var showPapers = false
    @State private var isGoingForward = true
    @Namespace private var motion

    private let rules: CountryTaxRules?

    /// Counting days to a date further away than this only makes people nervous.
    private static let farAway = 400

    init(country: ResidenceCountry, stage: PaperworkStage = .question(0)) {
        self.country = country
        rules = CountryTaxRules.load(country)
        _stage = State(initialValue: stage)
    }

    private var taxCase: CountryTaxCase { CountryTaxCase(country: country, answers: draft) }

    var body: some View {
        if let rules {
            screen(CountryTaxContent(taxCase: taxCase, rules: rules, isCurrent: rules.isCurrent()))
        } else {
            JourneyPageBackground()
        }
    }

    private func screen(_ content: CountryTaxContent) -> some View {
        PaperworkFlow(stage: stage, stepCount: taxCase.steps.count, goBack: goBack) { step in
            question(step, content)
        } answer: {
            result(content)
        } plan: {
            plan(content)
        }
        .sheet(item: $openStop) { stop in
            CountryTaxStopSheet(stop: stop, content: content)
                .environmentObject(appContainer)
                .paperworkZoom(from: stop.rawValue, in: motion)
        }
        .navigationDestination(isPresented: $showPapers) {
            PaperworkPapersView(storeKey: papersKey(content), papers: content.papers)
                .paperworkZoom(from: CountryTaxStop.papers.rawValue, in: motion)
        }
        .onAppear {
            guard !didLoad else { return }
            didLoad = true
            if let saved = store.savedAnswers(in: country) {
                draft = saved
                if stage == .question(0) { stage = taxCase.stops.isEmpty ? .result : .plan }
            }
            appContainer.telemetry.track(.paperworkOpened, source: "paperwork", meta: ["screen": "tax", "country": country.rawValue])
        }
    }

    private func papersKey(_ content: CountryTaxContent) -> String {
        CountryTaxPapers.storeKey(country, taxYear: content.rules.taxYear)
    }

    // MARK: Moving between steps

    private func move(to next: PaperworkStage) {
        isGoingForward = next.order > stage.order
        withAnimation(reduceMotion ? nil : PaperworkMotion.morph) { stage = next }
    }

    private func goForward(from step: Int) {
        if step + 1 < taxCase.steps.count {
            move(to: .question(step + 1))
        } else {
            store.save(draft, in: country)
            move(to: .result)
        }
    }

    private func goBack() {
        if case .question(let step) = stage { move(to: .question(max(0, step - 1))) } else { move(to: .question(0)) }
    }

    // MARK: Questions

    @ViewBuilder
    private func question(_ index: Int, _ content: CountryTaxContent) -> some View {
        // The page that is leaving can be a step the new answers no longer have.
        let step = taxCase.steps.indices.contains(index) ? taxCase.steps[index] : .work
        PaperworkQuestion(title: content.title(step).text, isGoingForward: isGoingForward, motion: motion) {
            goForward(from: index)
        } choices: {
            VStack(alignment: .leading, spacing: 12) {
                switch step {
                case .work:
                    ForEach(Array(CountryTaxAnswers.Work.allCases.enumerated()), id: \.element) { order, work in
                        card(content.title(work), content.subtitle(work), isOn: draft.work == work, id: "work.\(work.rawValue)", order: order, isCompact: true) { draft.work = work }
                    }
                case .extras:
                    Text("tax.eu.q.extras.hint".localized)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .paperworkSlidesIn(1, forward: isGoingForward)
                    ForEach(Array(taxCase.extraOptions.enumerated()), id: \.element) { order, extra in
                        card(content.title(extra), content.subtitle(extra), isOn: draft.extras.contains(extra), id: "extra.\(extra.rawValue)", order: order + 1, isCompact: true) {
                            draft.extras.formSymmetricDifference([extra])
                        }
                    }
                case .arrival:
                    ForEach(Array(taxCase.arrivalOptions.enumerated()), id: \.element) { order, arrival in
                        card(content.title(arrival), content.subtitle(arrival), isOn: taxCase.arrival == arrival, id: "arrival.\(arrival.rawValue)", order: order) { draft.arrival = arrival }
                    }
                case .family:
                    ForEach(Array(taxCase.familyOptions.enumerated()), id: \.element) { order, family in
                        card(content.title(family), nil, isOn: taxCase.family == family, id: "family.\(family.rawValue)", order: order) { draft.family = family }
                    }
                }
            }
        }
    }

    private func card(_ title: CountryTaxFact, _ subtitle: CountryTaxFact?, isOn: Bool, id: String, order: Int, isCompact: Bool = false, change: @escaping () -> Void) -> some View {
        PaperworkChoiceCard(title: title.text, subtitle: subtitle?.text, isSelected: isOn, height: isCompact ? 76 : 104, isCompact: isCompact) {
            Image(systemName: title.icon).font(.system(size: 26, weight: .bold))
        } action: {
            withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.7), change)
        }
        .accessibilityIdentifier("tax.\(id)")
        .paperworkSlidesIn(order + 1, forward: isGoingForward)
    }

    // MARK: Result

    private func result(_ content: CountryTaxContent) -> some View {
        let hasPlan = !taxCase.stops.isEmpty
        return VStack(spacing: 14) {
            PaperworkAnswerCard(
                pose: taxCase.route == .advisor ? .guide : .celebrate,
                title: content.resultTitle.text,
                text: content.resultText?.text ?? "",
                motion: motion
            ) {
                if hasPlan, content.isCurrent {
                    let deadline = content.rules.deadline(for: taxCase.route)
                    PaperworkDateStrip(
                        deadline: deadline,
                        reminderTitle: reminderTitle(content),
                        note: content.dateNote?.text,
                        farText: deadline.map { PaperworkDate.daysLeft(to: $0) > Self.farAway } == true ? "tax.eu.no_rush".localized : nil
                    )
                    .paperworkRises(2, after: 0.24)
                    .padding(14)
                    .padding(.top, 6)
                } else {
                    Color.clear.frame(height: 26)
                }
            }
            if hasPlan {
                Button { move(to: .plan) } label: {
                    PaperworkButtonLabel(title: "tax.plan.title".localized)
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
                .accessibilityIdentifier("tax.openPlan")
                .paperworkRises(3, after: 0.24)
            } else if let link = content.helpLink {
                Link(destination: link) {
                    PaperworkButtonLabel(title: content.key("help.button").localized, icon: "arrow.up.right")
                }
                .accessibilityIdentifier("tax.help")
                .paperworkRises(3, after: 0.24)
            }
            explanation(content, title: hasPlan ? "tax.eu.why" : "tax.eu.good_to_know")
            if !hasPlan {
                PaperworkChangeAnswersButton { move(to: .question(0)) }.paperworkRises(5, after: 0.24)
            }
            if content.explanation.isEmpty {
                Text("tax.disclaimer".localized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .multilineTextAlignment(.center)
                    .paperworkRises(5, after: 0.24)
            } else {
                PaperworkSources(urls: content.explanation.flatMap(\.sources), checkedOn: content.rules.checkedOn, note: "tax.disclaimer".localized)
                    .paperworkRises(5, after: 0.24)
            }
        }
    }

    @ViewBuilder
    private func explanation(_ content: CountryTaxContent, title: String) -> some View {
        if !content.explanation.isEmpty || !content.isCurrent {
            VStack(alignment: .leading, spacing: 16) {
                Text(title.localized)
                    .font(Editorial.display(26))
                    .tracking(-0.6)
                    .foregroundColor(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                if !content.isCurrent { outdated(content) }
                ForEach(content.explanation) { PaperworkFact(icon: $0.icon, text: $0.text) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .paperworkRises(4, after: 0.24)
        }
    }

    private func outdated(_ content: CountryTaxContent) -> some View {
        PaperworkFact(icon: "clock.arrow.circlepath", text: "tax.eu.outdated".localized(with: content.rules.taxYear))
    }

    private func reminderTitle(_ content: CountryTaxContent) -> String {
        (taxCase.route == .voluntary ? "tax.eu.deadline.voluntary" : "tax.deadline.filing").localized(with: content.rules.taxYear)
    }

    // MARK: Plan

    private func plan(_ content: CountryTaxContent) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("tax.plan.title".localized)
                .font(Editorial.display(33))
                .tracking(-1)
                .foregroundColor(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)
                .paperworkRises(0, after: 0.2)
            if !content.isCurrent { outdated(content) }
            PaperworkRoad(stops: roadStops(content), motion: motion) { id in
                if id == CountryTaxStop.papers.rawValue { showPapers = true } else { openStop = CountryTaxStop(rawValue: id) }
            }
            Button { showPapers = true } label: {
                PaperworkButtonLabel(title: "tax.plan.collect".localized)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
            .accessibilityIdentifier("tax.collect")
            .paperworkRises(0, after: 0.5)
            PaperworkChangeAnswersButton { move(to: .question(0)) }.paperworkRises(1, after: 0.5)
            PaperworkSources(urls: [content.rules.links["overview"]].compactMap { $0 }, checkedOn: content.rules.checkedOn, note: "tax.disclaimer".localized)
                .paperworkRises(2, after: 0.5)
        }
    }

    private func roadStops(_ content: CountryTaxContent) -> [PaperworkRoadStop] {
        taxCase.stops.map { stop in
            PaperworkRoadStop(
                id: stop.rawValue,
                icon: stop.icon,
                title: content.title(stop).text,
                subtitle: subtitle(stop, content),
                highlight: stop == .filing ? highlight(content) : nil
            )
        }
    }

    private func subtitle(_ stop: CountryTaxStop, _ content: CountryTaxContent) -> String {
        guard stop == .papers else { return content.subtitle(stop).text }
        let papers = content.papers
        return "paperwork.count_of".localized(with: PaperworkPapersView.done(papers, storeKey: papersKey(content), in: checklist), papers.count)
    }

    private func highlight(_ content: CountryTaxContent) -> String? {
        guard content.isCurrent, let date = content.rules.deadline(for: taxCase.route) else { return nil }
        let days = PaperworkDate.daysLeft(to: date)
        guard days >= 0 else { return nil }
        // A date years away needs its year.
        return "paperwork.until".localized(with: days > Self.farAway ? PaperworkDate.full(date) : PaperworkDate.dayMonth(date))
    }
}

extension CountryTaxContent {
    /// Where to ask when the screen cannot answer.
    var helpLink: URL? { rules.links["advisor"] ?? rules.links["office"] }
}

// MARK: - Details of one stop

private struct CountryTaxStopSheet: View {
    let stop: CountryTaxStop
    let content: CountryTaxContent
    @EnvironmentObject private var appContainer: AppContainer
    @State private var height: PresentationDetent = .medium

    private var facts: [CountryTaxFact] { content.facts(for: stop) }
    private var links: [String: URL] { content.rules.links }
    private var isGermany: Bool { content.taxCase.country == .germany }

    var body: some View {
        PaperworkSheet(icon: stop.icon, title: content.title(stop).text) {
            ForEach(facts) { PaperworkFact(icon: $0.icon, text: $0.text) }
            switch stop {
            case .worth: costs
            case .access: siteLink
            case .filing: reminder
            case .advice: if let help = content.helpLink { link(help, content.key("help.button")) }
            case .more: letter
            case .papers: EmptyView()
            }
            PaperworkSources(urls: facts.flatMap(\.sources) + extraSources, checkedOn: content.rules.checkedOn, note: "tax.disclaimer".localized)
        }
        .paperworkSheetHeight($height, isTall: stop == .worth || stop == .advice)
    }

    private var extraSources: [URL] {
        guard stop == .access else { return [] }
        return [links["access"], links["taxID"]].compactMap { $0 }
    }

    private var costs: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("tax.worth.costs".localized)
                .font(.system(size: 16, weight: .heavy))
                .foregroundColor(JourneyVisual.primaryText)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                ForEach(content.costs, id: \.self) { id in
                    HStack(spacing: 9) {
                        Image(systemName: CountryTaxPapers.icon(id)).font(.system(size: 17, weight: .bold))
                        Text(content.paperTitle(id).text)
                            .font(.system(size: 15, weight: .bold))
                            .lineLimit(2)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(JourneyVisual.primaryText)
                    .padding(14)
                    .frame(maxHeight: .infinity)
                    .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
        }
    }

    @ViewBuilder
    private var siteLink: some View {
        if let online = links["online"] { link(online, content.key("access.open")) }
    }

    @ViewBuilder
    private var reminder: some View {
        if content.isCurrent, let date = content.rules.deadline(for: content.taxCase.route), PaperworkDate.daysLeft(to: date) >= 0 {
            PaperworkReminderButton(
                kind: .tax,
                title: (content.taxCase.route == .voluntary ? "tax.eu.deadline.voluntary" : "tax.deadline.filing").localized(with: content.rules.taxYear),
                date: date
            )
        }
    }

    @ViewBuilder
    private var letter: some View {
        let letter: PaperworkLetter = isGermany ? .taxExtensionGermany : .taxExtensionAustria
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
        if let office = links["office"] {
            Link(destination: office) {
                Text(content.key("more.office").localized)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
        }
    }

    private func link(_ url: URL, _ title: String) -> some View {
        Link(destination: url) { PaperworkButtonLabel(title: title.localized, icon: "arrow.up.right") }
    }
}
