import SwiftUI

/// Krankenkasse: who helps to pay, when the insurer can be changed and what a year of treatment costs.
struct HealthInsuranceView: View {
    @EnvironmentObject private var appContainer: AppContainer
    @ObservedObject private var store = PaperworkStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isAdult = true
    @State private var franchise = 300
    @State private var showSubsidy = false
    @State private var showNewcomer = false
    @State private var openWindow: InsuranceSwitchWindow?
    @Namespace private var motion

    private let paperwork = SwissPaperwork.current
    private var canton: Canton { store.canton(for: appContainer.userProfile) }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text(verbatim: "Krankenkasse")
                        .font(Editorial.display(32))
                        .tracking(-1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundColor(JourneyVisual.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    PaperworkCantonMenu(store: store)
                }
                .paperworkRises()
                subsidyCard.paperworkRises(1)
                switchCard.paperworkRises(2)
                costCard.paperworkRises(3)
                newcomerRow.paperworkRises(4)
                if let paperwork {
                    PaperworkSources(
                        urls: [paperwork.links.insuranceFAQ, paperwork.rules(for: canton)?.premium.source ?? paperwork.links.premiumReduction],
                        checkedOn: paperwork.checkedOn,
                        note: "kk.disclaimer".localized
                    )
                }
            }
            .paperworkPage()
        }
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("kk.screen")
        .navigationDestination(item: $openWindow) { window in
            InsuranceLetterView(window: window)
                .paperworkZoom(from: window.kind.rawValue, in: motion)
        }
        .sheet(isPresented: $showSubsidy) {
            if let paperwork {
                PremiumReductionSheet(canton: canton, paperwork: paperwork, permit: store.answers(for: appContainer.userProfile).permit)
                    .environmentObject(appContainer)
                    .presentationDetents([.large])
            }
        }
        .sheet(isPresented: $showNewcomer) {
            if let paperwork {
                newcomerSheet(paperwork).presentationDetents([.medium, .large])
            }
        }
        .onAppear { appContainer.telemetry.track(.paperworkOpened, source: "paperwork", meta: ["screen": "health_insurance"]) }
    }

    // MARK: Canton pays a part

    private var subsidyCard: some View {
        Button { showSubsidy = true } label: {
            VStack(spacing: 14) {
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: 0) {
                        Text("kk.subsidy.title".localized)
                            .font(Editorial.display(28))
                            .tracking(-0.8)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .padding(.top, 4)
                        Spacer(minLength: 0)
                        PaperworkMascot(pose: .welcome, size: 142)
                            .padding(.bottom, -8)
                            .paperworkPops(after: 0.3, from: CGSize(width: 0, height: 60))
                    }
                    .frame(height: 122)
                    GeometryReader { proxy in
                        HStack(spacing: 0) {
                            PaperworkGrowing(after: 0.4, animation: PaperworkMotion.pop) { progress in
                                Text("kk.subsidy.canton".localized)
                                    .fixedSize()
                                    .foregroundColor(JourneyVisual.lime)
                                    .frame(width: max(0, proxy.size.width * 0.42 * progress), height: 46)
                                    .background(Color.black)
                                    .clipped()
                            }
                            Text("kk.subsidy.you".localized)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Color.white)
                        }
                        .font(.system(size: 15, weight: .heavy))
                    }
                    .frame(height: 46)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                HStack(spacing: 10) {
                    Text("kk.subsidy.button".localized)
                    Image(systemName: "arrow.right").foregroundColor(JourneyVisual.lime)
                }
                .font(.system(size: 16, weight: .heavy))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.black, in: Capsule())
            }
            .foregroundColor(.black)
            .padding(18)
            .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .festiveSnow(cornerRadius: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("kk.subsidy.title".localized + ". " + "kk.subsidy.button".localized)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("kk.subsidy")
    }

    // MARK: Two windows a year

    private var switchCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("kk.switch.title".localized)
                .font(.system(size: 23, weight: .black))
                .tracking(-0.5)
                .foregroundColor(.white)
                .accessibilityAddTraits(.isHeader)
            YearLine(marks: [3, 11])
            HStack(alignment: .top, spacing: 10) {
                let windows = InsuranceSwitchWindow.upcoming()
                ForEach(windows) { window in
                    windowTile(window, isNext: window == windows.first)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func windowTile(_ window: InsuranceSwitchWindow, isNext: Bool) -> some View {
        Button { openWindow = window } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(PaperworkDate.dayMonth(window.letterBy))
                    .font(.system(size: 18, weight: .black))
                    .tracking(-0.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("kk.switch.new_from".localized(with: PaperworkDate.dayMonth(window.startsOn)))
                    .font(.system(size: 14, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("kk.switch.\(window.kind.rawValue).who".localized)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(isNext ? PaperworkStyle.limeSecondary : PaperworkStyle.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Image(systemName: "arrow.right").font(.system(size: 15, weight: .black))
            }
            .multilineTextAlignment(.leading)
            .foregroundColor(isNext ? .black : .white)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(isNext ? JourneyVisual.lime : PaperworkStyle.inkRaised, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
            .paperworkZoomSource(window.kind.rawValue, in: motion, cornerRadius: 20)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
        .accessibilityIdentifier("kk.window.\(window.kind.rawValue)")
    }

    // MARK: What a year costs

    private var costCard: some View {
        let ownShare = isAdult ? SwissHealthCosts.adultShareLimit : SwissHealthCosts.childShareLimit
        let options = isAdult ? SwissHealthCosts.adultFranchises : SwissHealthCosts.childFranchises
        let total = franchise + ownShare
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("kk.cost.title".localized)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    ageButton("kk.cost.adults", adult: true)
                    ageButton("kk.cost.children", adult: false)
                }
                .padding(3)
                .background(JourneyVisual.pageBackground, in: Capsule())
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("kk.cost.up_to".localized(with: TaxHelperView.money(total)))
                    .font(.system(size: 42, weight: .black))
                    .tracking(-1.5)
                    .contentTransition(.numericText())
                Text(verbatim: "CHF").font(.system(size: 19, weight: .black))
            }
            .foregroundColor(JourneyVisual.primaryText)
            GeometryReader { proxy in
                let franchiseWidth = proxy.size.width * CGFloat(franchise) / CGFloat(total)
                HStack(spacing: 0) {
                    if franchise > 0 {
                        Text(verbatim: TaxHelperView.money(franchise))
                            .foregroundColor(.white)
                            .frame(width: max(54, franchiseWidth), height: 46)
                            .background(Color.black)
                    }
                    Text("kk.cost.share".localized(with: TaxHelperView.money(ownShare)))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(JourneyVisual.lime)
                }
                .font(.system(size: 15, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            }
            .frame(height: 46)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(JourneyVisual.hairline, lineWidth: 1)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: "Franchise")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(JourneyVisual.secondaryText)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(options, id: \.self) { value in
                            Button {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { franchise = value }
                            } label: {
                                Text(verbatim: TaxHelperView.money(value))
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(franchise == value ? .black : JourneyVisual.primaryText)
                                    .padding(.horizontal, 15)
                                    .frame(minHeight: 44)
                                    .background(franchise == value ? JourneyVisual.lime : JourneyVisual.pageBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(franchise == value ? .isSelected : [])
                            .accessibilityIdentifier("kk.franchise.\(value)")
                        }
                    }
                }
            }
            Text("kk.cost.hospital".localized)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func ageButton(_ key: String, adult: Bool) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                isAdult = adult
                franchise = adult ? SwissHealthCosts.adultFranchises[0] : SwissHealthCosts.childFranchises[0]
            }
        } label: {
            Text(key.localized)
                .font(.system(size: 14, weight: .bold))
                .lineLimit(1)
                .fixedSize()
                .foregroundColor(isAdult == adult ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
                .padding(.horizontal, 13)
                .frame(minHeight: 38)
                .background(isAdult == adult ? JourneyVisual.primaryText : .clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isAdult == adult ? .isSelected : [])
        .accessibilityIdentifier(adult ? "kk.adults" : "kk.children")
    }

    // MARK: New in Switzerland

    private var newcomerRow: some View {
        Button { showNewcomer = true } label: {
            HStack(spacing: 16) {
                Text(verbatim: "3")
                    .font(.system(size: 52, weight: .black))
                    .foregroundColor(.black)
                    .frame(width: 72, height: 72)
                    .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Text("kk.new.title".localized)
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(JourneyVisual.secondaryText)
            }
            .padding(12)
            .background(JourneyVisual.elevatedSurface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("3 " + "kk.new.title".localized)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("kk.newcomer")
    }

    private func newcomerSheet(_ paperwork: SwissPaperwork) -> some View {
        PaperworkSheet(icon: "3.circle.fill", title: "kk.new.sheet_title".localized) {
            PaperworkFact(icon: "person.fill", text: "kk.new.everyone".localized)
            PaperworkFact(icon: "arrow.counterclockwise", text: "kk.new.back_dated".localized)
            PaperworkFact(icon: "exclamationmark", text: "kk.new.late".localized)
            Link(destination: paperwork.links.priminfo) {
                PaperworkButtonLabel(title: "kk.compare".localized, icon: "arrow.up.right")
            }
            PaperworkSources(urls: [paperwork.links.insuranceLaw, paperwork.links.insuranceOrdinance], checkedOn: paperwork.checkedOn, note: "kk.disclaimer".localized)
        }
    }
}

/// Amounts from the health insurance ordinance (KVV Art. 93, 94 and 103).
enum SwissHealthCosts {
    static let adultFranchises = [300, 500, 1000, 1500, 2000, 2500]
    static let childFranchises = [0, 100, 200, 300, 400, 500, 600]
    static let adultShareLimit = 700
    static let childShareLimit = 350
}

/// Twelve months on one line with the two days that matter.
private struct YearLine: View {
    /// Months at whose end a letter is due.
    let marks: [Int]

    var body: some View {
        let symbols = Self.monthInitials
        VStack(spacing: 7) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    PaperworkGrowing(after: 0.35, animation: .easeInOut(duration: 0.7)) { progress in
                        Capsule().fill(Color.white.opacity(0.18)).frame(width: proxy.size.width * progress, height: 8)
                    }
                    ForEach(marks, id: \.self) { month in
                        Circle()
                            .fill(JourneyVisual.lime)
                            .frame(width: 16, height: 16)
                            .padding(5)
                            .background(PaperworkStyle.ink, in: Circle())
                            .paperworkPops(after: 0.4 + 0.05 * Double(month))
                            .offset(x: proxy.size.width * CGFloat(month) / 12 - 13)
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 26)
            HStack(spacing: 0) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { index, symbol in
                    Text(symbol)
                        .font(.system(size: 12, weight: marks.contains(index + 1) ? .black : .semibold))
                        .foregroundColor(marks.contains(index + 1) ? JourneyVisual.lime : PaperworkStyle.inkSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityHidden(true)
    }

    static var monthInitials: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = AppLanguage.current.locale
        return calendar.veryShortStandaloneMonthSymbols.map { $0.uppercased() }
    }
}

// MARK: - Premium reduction in one canton

struct PremiumReductionSheet: View {
    let canton: Canton
    let paperwork: SwissPaperwork
    let permit: TaxAnswers.Permit
    @EnvironmentObject private var appContainer: AppContainer

    private var premium: SwissPaperwork.Premium? { paperwork.rules(for: canton)?.premium }
    /// Cantons without checked dates still have an office to turn to.
    private var office: SwissPaperwork.PremiumOffice? { paperwork.premiumOffice(for: canton) }

    var body: some View {
        PaperworkSheet(icon: "gift.fill", title: "kk.subsidy.sheet_title".localized(with: canton.localizedName)) {
            if let premium {
                if let deadline = premium.deadline.flatMap(PaperworkDate.parse) {
                    dateRow(deadline, lateAllowed: premium.lateAllowed == true)
                }
                PaperworkFact(icon: "info", text: premium.text.current)
                PaperworkFact(icon: "building.columns.fill", text: premium.office)
            } else if let office {
                PaperworkFact(icon: "info", text: (office.isList == true ? "kk.subsidy.other_canton" : "kk.subsidy.canton_decides").localized)
                PaperworkFact(icon: "building.columns.fill", text: office.office)
            } else {
                PaperworkFact(icon: "info", text: "kk.subsidy.other_canton".localized)
            }
            if permit == .s {
                PaperworkFact(icon: "pause.fill", text: "kk.subsidy.status_s".localized)
            }
            Link(destination: premium?.url ?? office?.url ?? paperwork.links.premiumReduction) {
                PaperworkButtonLabel(title: "kk.subsidy.apply".localized, icon: "arrow.up.right")
            }
            .accessibilityIdentifier("kk.subsidy.apply")
            if let deadline = premium?.deadline.flatMap(PaperworkDate.parse), PaperworkDate.daysLeft(to: deadline) >= 0 {
                PaperworkReminderButton(kind: .other, title: "kk.deadline.subsidy".localized(with: canton.localizedName), date: deadline)
            }
            PaperworkSources(
                urls: [premium?.source ?? office?.url ?? paperwork.links.premiumReduction] + (permit == .s ? [paperwork.links.protectionStatus] : []),
                checkedOn: paperwork.checkedOn,
                note: "kk.disclaimer".localized
            )
        }
    }

    @ViewBuilder
    private func dateRow(_ deadline: Date, lateAllowed: Bool) -> some View {
        let days = PaperworkDate.daysLeft(to: deadline)
        if days >= 0 {
            HStack {
                PaperworkCalendarTile(date: deadline)
                Spacer(minLength: 12)
                Text("kk.subsidy.year".localized(with: paperwork.filingYear))
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 12)
                PaperworkDaysRing(days: days)
            }
            .padding(16)
            .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        } else if !lateAllowed {
            PaperworkFact(icon: "clock.badge.exclamationmark", text: "kk.subsidy.passed".localized(with: PaperworkDate.full(deadline)))
        }
    }
}

// MARK: - The letter to the insurer

struct InsuranceLetterView: View {
    let window: InsuranceSwitchWindow
    @EnvironmentObject private var appContainer: AppContainer

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                Text("kk.letter.title".localized)
                    .font(Editorial.display(33))
                    .tracking(-1)
                    .foregroundColor(JourneyVisual.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                paper
                route.paperworkRises(0, after: 0.3)
                HStack(spacing: 10) {
                    if let template = PaperworkLetter.insuranceCancellation.template(in: appContainer.contentService.templates) {
                        NavigationLink {
                            TemplateDetailView(template: template, initialValues: letterValues)
                        } label: {
                            PaperworkButtonLabel(title: "paperwork.letter.fill".localized, icon: "pencil.line")
                        }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .medium))
                        .accessibilityIdentifier("kk.letter.fill")
                    }
                    PaperworkReminderButton(kind: .other, title: "kk.deadline.switch".localized, date: window.letterBy, look: .circle)
                }
                VStack(alignment: .leading, spacing: 12) {
                    PaperworkFact(icon: "tray.and.arrow.down.fill", text: "kk.letter.must_arrive".localized)
                    PaperworkFact(icon: "cross.case.fill", text: "kk.letter.new_first".localized)
                    PaperworkFact(icon: "creditcard.fill", text: "kk.letter.no_debts".localized)
                    if window.kind == .midYear {
                        PaperworkFact(icon: "exclamationmark", text: "kk.letter.midyear_only".localized)
                    }
                }
                if let paperwork = SwissPaperwork.current {
                    Link(destination: paperwork.links.priminfo) {
                        HStack(spacing: 8) {
                            Text("kk.compare".localized)
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(JourneyVisual.softSurface, in: Capsule())
                    }
                    PaperworkSources(urls: [paperwork.links.insuranceFAQ, paperwork.links.insuranceLaw], checkedOn: paperwork.checkedOn, note: "kk.disclaimer".localized)
                }
            }
            .paperworkPage()
        }
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("kk.letter")
    }

    private var letterValues: [String: String] {
        var values = PaperworkLetter.commonValues(for: appContainer.userProfile)
        values["END_DATE"] = PaperworkDate.iso(window.endsOn)
        return values
    }

    /// The German sentence that matters, on a sheet coming out of an envelope.
    private var paper: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(PaperworkStyle.ink)
                .frame(height: 170)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "cross.fill")
                        .font(.system(size: 17, weight: .black))
                        .foregroundColor(.black)
                        .frame(width: 42, height: 50)
                        .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .padding(16)
                }
                .rotationEffect(.degrees(3))
            VStack(alignment: .leading, spacing: 0) {
                bar(0.46); bar(0.34).padding(.top, 9); bar(0.4).padding(.top, 20)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        LimeMark(text: "Kündigung")
                        Text(verbatim: "per")
                    }
                    Text(verbatim: PaperworkDate.german(window.endsOn))
                }
                .font(.system(size: 20, weight: .heavy))
                .foregroundColor(.black)
                .padding(.vertical, 20)
                bar(1); bar(0.92).padding(.top, 9); bar(0.97).padding(.top, 9); bar(0.55).padding(.top, 9)
                PaperworkGrowing(after: 0.75, animation: .easeInOut(duration: 0.7)) { progress in
                    SignatureShape()
                        .trim(from: 0, to: progress)
                        .stroke(Color.black, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
                .frame(width: 96, height: 32)
                .padding(.top, 18)
            }
            .padding(24)
            .frame(maxWidth: 290, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.black.opacity(0.08), lineWidth: 1)
            }
            .rotationEffect(.degrees(-2))
            .paperworkRises(0, after: 0.2)
            .padding(.trailing, 44)
            .padding(.bottom, 44)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("kk.letter.preview".localized(with: PaperworkDate.full(window.endsOn)))
    }

    private func bar(_ part: CGFloat) -> some View {
        GeometryReader { proxy in
            Capsule().fill(Color(red: 0.89, green: 0.89, blue: 0.87)).frame(width: proxy.size.width * part)
        }
        .frame(height: 7)
    }

    private var route: some View {
        HStack(alignment: .top, spacing: 0) {
            stop("person.fill", "kk.route.you", order: 0)
            stop("envelope.fill", "kk.route.registered", order: 1)
            VStack(spacing: 5) {
                stop("cross.case.fill", "kk.route.insurer", order: 2)
                Text("paperwork.until".localized(with: PaperworkDate.dayMonth(window.letterBy)))
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundColor(.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(JourneyVisual.lime, in: Capsule())
                    .paperworkPops(after: 1.05)
            }
        }
        .background(alignment: .top) {
            PaperworkGrowing(after: 0.5, animation: .easeInOut(duration: 0.55)) { progress in
                Line()
                    .trim(from: 0, to: progress)
                    .stroke(JourneyVisual.secondaryText, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [1, 8]))
            }
            .frame(height: 3)
            .padding(.horizontal, 60)
            .padding(.top, 25)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("kk.letter.must_arrive_by".localized(with: PaperworkDate.full(window.letterBy)))
    }

    private func stop(_ icon: String, _ key: String, order: Int) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(order == 0 ? .black : .white)
                .frame(width: 54, height: 54)
                .background(order == 0 ? JourneyVisual.lime : PaperworkStyle.ink, in: Circle())
                .paperworkPops(after: 0.45 + 0.24 * Double(order))
            Text(key.localized)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 0, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

private struct SignatureShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 96, sy = rect.height / 34
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * sx, y: y * sy) }
        return Path { path in
            path.move(to: p(3, 24))
            path.addCurve(to: p(19, 10), control1: p(11, 6), control2: p(17, 2))
            path.addCurve(to: p(17, 26), control1: p(21, 18), control2: p(13, 26))
            path.addCurve(to: p(33, 10), control1: p(21, 26), control2: p(27, 8))
            path.addCurve(to: p(35, 24), control1: p(39, 12), control2: p(29, 24))
            path.addCurve(to: p(49, 14), control1: p(41, 24), control2: p(43, 14))
            path.addCurve(to: p(53, 24), control1: p(55, 14), control2: p(47, 24))
            path.addCurve(to: p(91, 16), control1: p(59, 24), control2: p(65, 18))
        }
    }
}

extension PaperworkDate {
    /// The template form stores dates as "2027-06-30".
    static func iso(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "30. Juni 2027", for the letter itself.
    static func german(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "de_CH")))
    }
}

extension InsuranceSwitchWindow: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(letterBy)
    }
}
