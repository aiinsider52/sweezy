import SwiftUI

/// Will the canton help to pay the health insurance? The answer changes while the income ruler moves.
struct BenefitsCalculatorView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @ObservedObject private var store = PaperworkStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var check = PremiumReductionCheck()
    @State private var showDetails = false
    /// The black card has left the screen, so its answer moves into the bar.
    @State private var answerIsAway = false

    private let paperwork = SwissPaperwork.current
    private var canton: Canton { store.canton(for: appContainer.userProfile) }
    /// Limits of a finished year are not shown: then the canton has the answer.
    private var limits: SwissPaperwork.IncomeLimits? {
        guard let paperwork, paperwork.isCurrent() else { return nil }
        return paperwork.incomeLimits(for: canton)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Text("calculator.heading".localized)
                    .font(Editorial.display(32))
                    .tracking(-1)
                    .foregroundColor(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .paperworkRises()
                VerdictCard(check: check, limits: limits) { showDetails = true }
                    .paperworkRises(1)
                    .onGeometryChange(for: Bool.self) { $0.frame(in: .global).maxY < 190 } action: { answerIsAway = $0 }
                incomeCard.paperworkRises(2)
                HStack(spacing: 10) {
                    PeopleTile(title: "calculator.adults".localized, icon: "figure.stand", count: $check.adults, range: 1...2)
                        .accessibilityIdentifier("calculator.adults")
                    PeopleTile(title: "calculator.children".localized, icon: "figure.child", count: $check.children, range: 0...PremiumReductionCheck.mostChildren)
                        .accessibilityIdentifier("calculator.children")
                }
                .paperworkRises(3)
                socialAssistanceRow.paperworkRises(4)
                if let paperwork {
                    PaperworkSources(
                        urls: [limits?.source ?? paperwork.premiumOffice(for: canton)?.url ?? paperwork.links.premiumReduction] + (check.receivesSocialAssistance ? [paperwork.links.protectionStatus] : []),
                        checkedOn: paperwork.checkedOn,
                        note: "calculator.disclaimer".localized
                    )
                }
            }
            .paperworkPage()
        }
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            cantonItem
            ToolbarItem(placement: .principal) {
                if answerIsAway { AnswerPill(verdict: check.verdict(limits)) }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                }
                .tint(JourneyVisual.primaryText)
                .accessibilityLabel("common.close".localized)
                .accessibilityIdentifier("calculator.close")
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.8), value: check)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: answerIsAway)
        .accessibilityIdentifier("calculator.screen")
        .sheet(isPresented: $showDetails) {
            if let paperwork {
                PremiumReductionSheet(canton: canton, paperwork: paperwork, permit: store.answers(for: appContainer.userProfile).permit)
                    .environmentObject(appContainer)
                    .presentationDetents([.large])
            }
        }
        .task { await PaperworkMascot.prepare([.celebrate, .guide, .documents, .welcome], size: VerdictCard.mascotSize) }
        .onAppear { appContainer.telemetry.track(.paperworkOpened, source: "paperwork", meta: ["screen": "calculator"]) }
        .featureOnboarding(.calculator)
    }

    /// The menu draws its own capsule, so the bar must not put a second one around it.
    @ToolbarContentBuilder
    private var cantonItem: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: .topBarLeading) { PaperworkCantonMenu(store: store) }
                .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .topBarLeading) { PaperworkCantonMenu(store: store) }
        }
    }

    private var incomeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("calculator.income.title".localized)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .padding(.horizontal, 18)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: TaxHelperView.money(check.monthlyIncome))
                    .font(.system(size: 50, weight: .black))
                    .tracking(-2)
                    .contentTransition(.numericText(value: Double(check.monthlyIncome)))
                Text(verbatim: "CHF").font(.system(size: 19, weight: .black))
            }
            .foregroundColor(JourneyVisual.primaryText)
            .padding(.horizontal, 18)
            .accessibilityHidden(true)
            IncomeRuler(value: $check.monthlyIncome)
            Text("calculator.income.hint".localized)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .calculatorCard(JourneyVisual.softSurface, border: false)
    }

    private var socialAssistanceRow: some View {
        Toggle(isOn: $check.receivesSocialAssistance) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Sozialhilfe")
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                Text("calculator.social.subtitle".localized)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(JourneyVisual.accentStrong)
        .padding(18)
        .calculatorCard(JourneyVisual.elevatedSurface)
        .sensoryFeedback(.selection, trigger: check.receivesSocialAssistance)
        .accessibilityIdentifier("calculator.social")
    }
}

private extension View {
    /// The surface colours are see-through in the dark, so the page colour goes under them: no firs behind the ruler.
    func calculatorCard(_ surface: Color, border: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return background(surface, in: shape)
            .background(JourneyVisual.pageBackground, in: shape)
            .overlay { if border { shape.strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) } }
    }
}

// MARK: - The answer

/// The black card that answers while the numbers below it change.
private struct VerdictCard: View {
    static let mascotSize: CGFloat = 158

    let check: PremiumReductionCheck
    let limits: SwissPaperwork.IncomeLimits?
    let open: () -> Void

    private var verdict: PremiumReductionCheck.Verdict { check.verdict(limits) }
    private var isInviting: Bool { verdict != .unlikely }

    private var pose: SweezyCompanionPose {
        switch verdict {
        case .likely: return .celebrate
        case .maybe, .unknown: return .guide
        case .unlikely: return .documents
        case .socialAssistance: return .welcome
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(alignment: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("calculator.verdict.\(verdict.rawValue).title".localized)
                        .font(Editorial.display(32))
                        .tracking(-1)
                        .foregroundColor(verdict == .likely ? JourneyVisual.lime : .white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("calculator.verdict.\(verdict.rawValue).text".localized)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(PaperworkStyle.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .id(verdict)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.top, 20)
                mascot
            }
            .fixedSize(horizontal: false, vertical: true)
            if let limit = check.monthlyLimit(limits), let maybe = check.monthlyMaybeLimit(limits), verdict != .socialAssistance {
                IncomeGauge(income: check.monthlyIncome, limit: limit, maybeLimit: maybe)
            }
            Button(action: open) {
                HStack(spacing: 10) {
                    Text((isInviting ? "kk.subsidy.button" : "calculator.rules").localized)
                    Image(systemName: "arrow.right")
                }
                .font(.system(size: 17, weight: .heavy))
                .foregroundColor(isInviting ? .black : .white)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(isInviting ? JourneyVisual.lime : PaperworkStyle.inkRaised, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
            .accessibilityIdentifier("calculator.details")
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .festiveSnow(cornerRadius: 32)
        .sensoryFeedback(.impact(weight: .medium), trigger: verdict)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calculator.verdict.\(verdict.rawValue)")
    }

    private var mascot: some View {
        ZStack(alignment: .bottom) {
            Circle()
                .fill(verdict == .unlikely ? PaperworkStyle.inkRaised : JourneyVisual.lime)
                .frame(width: 128, height: 128)
            PaperworkMascot(pose: pose, size: Self.mascotSize)
                .offset(y: 8)
                .id(pose)
                .transition(.scale(scale: 0.7, anchor: .bottom).combined(with: .opacity))
        }
        .frame(width: 138, height: 168, alignment: .bottom)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The same answer, small, while the household is being changed further down.
private struct AnswerPill: View {
    let verdict: PremiumReductionCheck.Verdict

    var body: some View {
        Text("calculator.verdict.\(verdict.rawValue).title".localized)
            .font(.system(size: 15, weight: .heavy))
            .foregroundColor(verdict == .likely ? .black : .white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .contentTransition(.opacity)
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(verdict == .likely ? JourneyVisual.lime : PaperworkStyle.ink, in: Capsule())
            .transition(.scale(scale: 0.8).combined(with: .opacity))
            .accessibilityIdentifier("calculator.answer")
    }
}

/// The person's income on a line with the limit of the canton in the middle.
private struct IncomeGauge: View {
    let income: Int
    let limit: Int
    let maybeLimit: Int

    private let knob: CGFloat = 38
    /// The line ends at twice the limit, so the limit itself always stands in the middle.
    private func position(of income: Int) -> CGFloat { min(1, CGFloat(income) / CGFloat(max(limit * 2, 1))) }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let half = proxy.size.width / 2
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.16)).frame(height: 14)
                    HStack(spacing: 0) {
                        Rectangle().fill(JourneyVisual.lime).frame(width: half)
                        LinearGradient(colors: [JourneyVisual.lime.opacity(0.75), JourneyVisual.lime.opacity(0)], startPoint: .leading, endPoint: .trailing)
                            .frame(width: max(0, proxy.size.width * position(of: maybeLimit) - half))
                    }
                    .frame(height: 14)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 7, bottomLeadingRadius: 7))
                    Capsule()
                        .fill(Color.white)
                        .frame(width: 4, height: 28)
                        .offset(x: half - 2)
                    Image(systemName: "person.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: knob, height: knob)
                        .background(Color.white, in: Circle())
                        .overlay { Circle().strokeBorder(PaperworkStyle.inkRaised, lineWidth: 4) }
                        .offset(x: (proxy.size.width - knob) * position(of: income))
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: knob)
            Text("calculator.limit".localized(with: TaxHelperView.money(limit)))
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .contentTransition(.numericText(value: Double(limit)))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(PaperworkStyle.inkRaised, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("calculator.limit".localized(with: TaxHelperView.money(limit)))
    }
}

// MARK: - Income

/// A ruler that slides under a pointer, one tick for every 100 francs.
private struct IncomeRuler: View {
    @Binding var value: Int
    @State private var tick: Int?

    private let spacing: CGFloat = 12
    private static let ticks = Array(0...PremiumReductionCheck.highestIncome / PremiumReductionCheck.incomeStep)

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Self.ticks, id: \.self) { mark($0) }
                }
                .scrollTargetLayout()
                .frame(height: 70, alignment: .top)
            }
            .contentMargins(.horizontal, max(0, (proxy.size.width - spacing) / 2), for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $tick, anchor: .center)
            .overlay(alignment: .top) {
                Capsule()
                    .fill(JourneyVisual.lime)
                    .overlay { Capsule().strokeBorder(Color.black, lineWidth: 2) }
                    .frame(width: 10, height: 48)
                    .allowsHitTesting(false)
            }
            .mask {
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14), .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                    startPoint: .leading, endPoint: .trailing
                )
            }
        }
        .frame(height: 70)
        // The ruler has no width yet when it is created, so it can only be moved to the income afterwards.
        .task { tick = value / PremiumReductionCheck.incomeStep }
        .sensoryFeedback(.selection, trigger: tick) { old, _ in old != nil }
        .onChange(of: tick) { _, new in
            guard let new, new * PremiumReductionCheck.incomeStep != value else { return }
            value = new * PremiumReductionCheck.incomeStep
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("calculator.income.title".localized)
        .accessibilityValue(Text(verbatim: TaxHelperView.money(value) + " CHF"))
        .accessibilityAdjustableAction { direction in
            let current = value / PremiumReductionCheck.incomeStep
            switch direction {
            case .increment: tick = min(current + 1, Self.ticks.count - 1)
            case .decrement: tick = max(current - 1, 0)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("calculator.income")
    }

    private func mark(_ index: Int) -> some View {
        let isThousand = index.isMultiple(of: 10)
        let height: CGFloat = isThousand ? 36 : index.isMultiple(of: 5) ? 26 : 16
        return Capsule()
            .fill(JourneyVisual.primaryText.opacity(isThousand ? 1 : 0.32))
            .frame(width: isThousand ? 3 : 2, height: height)
            .frame(width: spacing, height: 48, alignment: .center)
            .overlay(alignment: .bottom) {
                if isThousand {
                    Text(verbatim: TaxHelperView.money(index * PremiumReductionCheck.incomeStep))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize()
                        .offset(y: 20)
                }
            }
    }
}

// MARK: - Household

/// How many people: a number, that many figures and two round buttons.
private struct PeopleTile: View {
    let title: String
    let icon: String
    @Binding var count: Int
    let range: ClosedRange<Int>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Text(verbatim: "\(count)")
                    .font(.system(size: 34, weight: .black))
                    .contentTransition(.numericText(value: Double(count)))
                    .frame(height: 24)
            }
            HStack(spacing: count > 4 ? -4 : 1) {
                ForEach(0..<max(count, 1), id: \.self) { index in
                    Image(systemName: icon)
                        .font(.system(size: 27, weight: .bold))
                        .foregroundColor(count == 0 ? JourneyVisual.primaryText.opacity(0.18) : JourneyVisual.primaryText)
                        .transition(.scale(scale: 0.2, anchor: .bottom).combined(with: .opacity))
                        .id(index)
                }
            }
            .frame(height: 40, alignment: .leading)
            HStack(spacing: 8) {
                button("minus", by: -1)
                button("plus", by: 1)
            }
        }
        .foregroundColor(JourneyVisual.primaryText)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .calculatorCard(JourneyVisual.elevatedSurface)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: "\(count)"))
        .accessibilityAdjustableAction { change(by: $0 == .increment ? 1 : -1) }
    }

    private func button(_ symbol: String, by step: Int) -> some View {
        let isPossible = range.contains(count + step)
        let isPlus = step > 0
        return Button { change(by: step) } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .black))
                .foregroundColor(isPlus && isPossible ? .black : JourneyVisual.primaryText.opacity(isPossible ? 1 : 0.3))
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(isPlus && isPossible ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.94, hapticStyle: .light))
        .disabled(!isPossible)
    }

    private func change(by step: Int) {
        guard range.contains(count + step) else { return }
        count += step
    }
}
