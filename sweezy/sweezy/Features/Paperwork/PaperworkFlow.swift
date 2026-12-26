import SwiftUI

/// The parts every tax helper is made of: questions, one answer, a road of steps and a pile of papers.
/// They know nothing about a country. The Swiss, German and Austrian screens fill them with their own rules.
enum PaperworkStage: Equatable {
    case question(Int), result, plan

    var order: Int {
        switch self {
        case .question(let step): return step
        case .result: return 10
        case .plan: return 11
        }
    }
}

/// The page around the steps: transitions, background, the back button and the progress bar.
struct PaperworkFlow<Question: View, Answer: View, Plan: View>: View {
    let stage: PaperworkStage
    var stepCount = 4
    let goBack: () -> Void
    @ViewBuilder let question: (Int) -> Question
    @ViewBuilder let answer: () -> Answer
    @ViewBuilder let plan: () -> Plan

    var body: some View {
        ZStack {
            switch stage {
            // The earlier page lies on top, so it fades out over the black shape that grows below it.
            case .question(let step): page { question(step) }.id(step).transition(PaperworkMotion.page).zIndex(Double(-step))
            case .result: page { answer() }.transition(PaperworkMotion.page).zIndex(-10)
            case .plan: page { plan() }.transition(PaperworkMotion.page).zIndex(-11)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(canStepBack)
        .toolbar { toolbar }
        .task { await PaperworkMascot.prepare([.guide, .celebrate], size: 286) }
    }

    private func page<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(showsIndicators: false) { content().paperworkPage() }
            .accessibilityIdentifier("tax.screen")
    }

    private var canStepBack: Bool {
        if case .question(let step) = stage { return step > 0 }
        return stage == .result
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
                    ForEach(0..<stepCount, id: \.self) { index in
                        Capsule()
                            .fill(JourneyVisual.hairline)
                            .overlay(alignment: .leading) {
                                Capsule().fill(JourneyVisual.primaryText).frame(width: index <= step ? 44 : 0)
                            }
                            .frame(width: 44, height: 6)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("paperwork.step".localized(with: step + 1, stepCount))
            }
        }
    }
}

// MARK: - A question

/// A big question, its answers and the button that later grows into the answer card.
struct PaperworkQuestion<Choices: View>: View {
    let title: String
    let isGoingForward: Bool
    let motion: Namespace.ID
    let next: () -> Void
    @ViewBuilder let choices: () -> Choices

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(Editorial.display(33))
                .tracking(-1)
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .paperworkSlidesIn(0, forward: isGoingForward)
            choices()
            Button(action: next) {
                PaperworkButtonLabel(title: "paperwork.next".localized)
                    .matchedGeometryEffect(id: PaperworkMotion.ink, in: motion)
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
            .accessibilityIdentifier("tax.next")
            .padding(.top, 4)
        }
    }
}

struct PaperworkChangeAnswersButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("tax.change_answers".localized)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tax.changeAnswers")
    }
}

// MARK: - The answer

/// The black card with one clear answer. `strip` is what stands at its bottom, usually the date.
struct PaperworkAnswerCard<Strip: View>: View {
    let pose: SweezyCompanionPose
    let title: String
    let text: String
    let motion: Namespace.ID
    @ViewBuilder let strip: () -> Strip

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Circle()
                    .fill(JourneyVisual.lime)
                    .frame(width: 236, height: 236)
                    .paperworkPops(after: 0.12)
                PaperworkMascot(pose: pose, size: 286)
                    .offset(y: 14)
                    .paperworkPops(after: 0.2, from: CGSize(width: 0, height: 170))
            }
            .frame(height: 262, alignment: .bottom)
            .clipped()
            .padding(.top, 18)
            VStack(spacing: 10) {
                Text(title)
                    .font(Editorial.display(32))
                    .tracking(-0.9)
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .paperworkRises(0, after: 0.24)
                Text(text)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(PaperworkStyle.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .paperworkRises(1, after: 0.24)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.top, 20)
            strip()
        }
        .frame(maxWidth: .infinity)
        .background { PaperworkInk().matchedGeometryEffect(id: PaperworkMotion.ink, in: motion) }
        .overlay { Color.clear.festiveSnow(cornerRadius: 32).paperworkRises(1, after: 0.3) }
    }
}

/// Calendar page, bell and days left. Without a date it says where to look for one.
struct PaperworkDateStrip: View {
    let deadline: Date?
    let reminderTitle: String
    let note: String?
    /// Shown in place of the day counter when the date is years away and counting days makes no sense.
    var farText: String? = nil

    var body: some View {
        if let deadline, PaperworkDate.daysLeft(to: deadline) >= 0 {
            VStack(spacing: 12) {
                HStack {
                    PaperworkCalendarTile(date: deadline, arrivesAfter: 0.5)
                    Spacer(minLength: 8)
                    PaperworkReminderButton(kind: .tax, title: reminderTitle, date: deadline, look: .circle)
                        .paperworkPops(after: 0.6)
                    Spacer(minLength: 8)
                    if let farText {
                        Text(farText)
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.8)
                            .frame(width: 112)
                            .paperworkPops(after: 0.5)
                    } else {
                        PaperworkDaysRing(days: PaperworkDate.daysLeft(to: deadline), arrivesAfter: 0.5)
                    }
                }
                if let note {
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
}

// MARK: - The road

struct PaperworkRoadStop: Identifiable, Equatable {
    let id: String
    let icon: String
    let title: String
    let subtitle: String
    /// The date that belongs to the stop, shown in a lime pill instead of the subtitle.
    let highlight: String?
}

/// Steps along a winding road, left and right in turn. Each one opens its details.
/// The road unrolls from the first stop and every stop pops up when the road gets there.
struct PaperworkRoad: View {
    let stops: [PaperworkRoadStop]
    let motion: Namespace.ID
    let open: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = false
    @AppStorage(FestiveSeason.decorKey) private var festiveDecor = true

    private let rowHeight: CGFloat = 124
    private let knob: CGFloat = 64
    private let tail: CGFloat = 150

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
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

    private func row(_ stop: PaperworkRoadStop, index: Int) -> some View {
        let isLeft = index.isMultiple(of: 2)
        return Button { open(stop.id) } label: {
            HStack(spacing: 14) {
                if !isLeft { Spacer(minLength: 0) }
                if !isLeft { label(stop, index: index, alignment: .trailing) }
                Image(systemName: stop.icon)
                    .font(.system(size: 23, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: knob, height: knob)
                    .background(index == 0 ? JourneyVisual.lime : Color.white, in: Circle())
                    .overlay { Circle().strokeBorder(PaperworkStyle.ink, lineWidth: 5) }
                    .paperworkZoomSource(stop.id, in: motion)
                    .scaleEffect(isOpen ? 1 : 0.01)
                    .animation(timing(index), value: isOpen)
                if isLeft { label(stop, index: index, alignment: .leading) }
                if isLeft { Spacer(minLength: 0) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([stop.title, stop.highlight ?? stop.subtitle].joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("tax.stop.\(stop.id)")
    }

    private func label(_ stop: PaperworkRoadStop, index: Int, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 4) {
            Text(stop.title)
                .font(.system(size: 21, weight: .heavy))
                .tracking(-0.4)
                .foregroundColor(JourneyVisual.primaryText)
            if let highlight = stop.highlight {
                Text(highlight)
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundColor(.black)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(JourneyVisual.lime, in: Capsule())
            } else {
                Text(stop.subtitle)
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

// MARK: - Papers

struct PaperworkPaper: Identifiable, Equatable {
    let id: String
    /// Place in the full list of the country. Ticks are saved under it, so it must not depend on what is shown.
    let index: Int
    let title: String
    let icon: String
    /// What the paper is and who gives it.
    var hint: String? = nil
}

/// A pile of papers to collect. Ticks live in `OfficeChecklistStore` under `storeKey`.
struct PaperworkPapersView: View {
    let storeKey: String
    let papers: [PaperworkPaper]
    @ObservedObject private var store = OfficeChecklistStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reaction = 0

    /// Counts only the papers on screen: a changed answer can hide one that was already ticked.
    static func done(_ papers: [PaperworkPaper], storeKey: String, in store: OfficeChecklistStore) -> Int {
        papers.filter { store.isChecked(storeKey, $0.index) }.count
    }

    private var done: Int { Self.done(papers, storeKey: storeKey, in: store) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                hero(done: done).paperworkRises()
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(Array(papers.enumerated()), id: \.element.id) { order, paper in
                        PaperworkPaperTile(title: paper.title, icon: paper.icon, isOn: store.isChecked(storeKey, paper.index)) {
                            withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { store.toggle(storeKey, paper.index) }
                            if done == papers.count { reaction += 1 }
                        }
                        .accessibilityIdentifier("tax.paper.\(paper.id)")
                        .paperworkDealt(order)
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
                    .paperworkDealt(papers.count)
                }
                Text("tax.papers.private".localized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                if papers.contains(where: { $0.hint != nil }) { hints }
            }
            .paperworkPage()
        }
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("tax.papers")
    }

    private var hints: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("tax.eu.papers.hints".localized)
                .font(Editorial.display(26))
                .tracking(-0.6)
                .foregroundColor(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 6)
            ForEach(papers) { paper in
                if let hint = paper.hint {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(paper.title)
                            .font(.system(size: 16, weight: .heavy))
                            .foregroundColor(JourneyVisual.primaryText)
                        Text(hint)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 12)
                    .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.top, 18)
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
                    + Text(verbatim: "/\(papers.count)").foregroundColor(Color(red: 0.55, green: 0.58, blue: 0.52)))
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
        .accessibilityLabel("paperwork.count_of".localized(with: done, papers.count) + ", " + "tax.papers.ready".localized)
        .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Half a screen for a short explanation. It grows to the full one when a letter form opens inside.
    func paperworkSheetHeight(_ height: Binding<PresentationDetent>, isTall: Bool) -> some View {
        presentationDetents(
            isTall ? [.large] : [.medium, .large],
            selection: Binding(get: { isTall ? .large : height.wrappedValue }, set: { height.wrappedValue = $0 })
        )
    }
}
