import SwiftUI

/// The tools half of the guide tab: the letter scanner on top, then the tools in groups by what they help with.
/// Tiles show the person's own dates and progress instead of describing themselves.
struct JourneyToolsPage: View {
    let country: ResidenceCountry
    let open: (JourneyToolRoute) -> Void

    @EnvironmentObject private var appContainer: AppContainer
    @ObservedObject private var paperwork = PaperworkStore.shared
    @ObservedObject private var trainerQuota = TrainerQuotaStore.shared
    @State private var countryRules: CountryTaxRules?

    private static let gap: CGFloat = 10

    private var profile: UserProfile? { appContainer.userProfile }

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            ToolLetterHero { open(.letters) }
                .journeyEntrance()

            section("trainer.section".trainer) { trainerCards }
                .journeyEntrance(delay: 0.04)

            section("tools.section.time".localized) { timeTiles }
                .journeyEntrance(delay: 0.08)

            section("tools.section.papers".localized) { paperTiles }
                .id("tools-next-actions")
                .journeyEntrance(delay: 0.16)

            section("journey.directory.toolkit.category.career".localized) { workTiles }

            if country == .switzerland {
                section("journey.directory.toolkit.category.switzerland".localized) { photoCards }
            }

            section("tools.section.people".localized) { peopleList }
        }
        .task(id: country) {
            appContainer.lifeAdmin.prepareDocuments(for: profile)
            countryRules = CountryTaxRules.load(country)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 19, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: - German and interviews

    private var trainerCards: some View {
        // While the server does not offer conversations, the cards promise only what is there.
        let isClosed = trainerQuota.availability == .closed
        return HStack(spacing: Self.gap) {
            ToolPhotoCard(route: .language, image: .scene("story-language"), subtitle: isClosed ? "trainer.tool.tasks.note".trainer : JourneyToolRoute.language.subtitle,
                          badge: "mic.fill") { open(.language) }
            ToolPhotoCard(route: .interview, image: .scene("journey-place-employment"), subtitle: isClosed ? "trainer.tool.tasks.note".trainer : JourneyToolRoute.interview.subtitle) { open(.interview) }
        }
        .frame(height: 176)
    }

    // MARK: - Time and plan

    private var timeTiles: some View {
        let deadline = nextDeadline
        let holiday = nextHoliday
        return VStack(spacing: Self.gap) {
            HStack(spacing: Self.gap) {
                ToolPlanTile(
                    done: appContainer.firstWeekService.tasks.filter(\.isDone).count,
                    total: appContainer.firstWeekService.tasks.count,
                    nextStep: appContainer.firstWeekService.nextDueTask?.displayTitle
                ) { open(.myPlan) }

                VStack(spacing: Self.gap) {
                    ToolDateTile(route: .deadlines, date: deadline?.dueDate, note: deadline?.title) { open(.deadlines) }
                    ToolDateTile(
                        route: .holidays,
                        date: holiday?.day,
                        note: holiday?.displayName(languageCode: AppLanguage.current.rawValue),
                        flipDelay: 0.38
                    ) { open(.holidays) }
                }
            }
            .frame(height: 248)

            HStack(spacing: Self.gap) {
                ToolSlimTile(route: .appointments) { open(.appointments) }
                ToolSlimTile(route: .digest) { open(.digest) }
            }
        }
    }

    /// The next date from the deadlines screen, after the plan's own steps: the plan tile already names those.
    /// Without an arrival date the registration and insurance dates are
    /// counted from today, so they would say something about nobody; they are left out here.
    private var nextDeadline: LifeDeadline? {
        let knowsArrival = profile?.arrivalDate != nil
        let upcoming = appContainer.lifeAdmin.deadlines(
            profile: profile,
            firstWeekTasks: appContainer.firstWeekService.tasks,
            appointments: appContainer.appointmentRepository.appointments
        )
        .filter { $0.daysRemaining >= 0 && (knowsArrival || ($0.category != .registration && $0.category != .insurance)) }
        return upcoming.first { LifeAdminService.firstWeekTaskID(from: $0.id) == nil } ?? upcoming.first
    }

    private var nextHoliday: PublicHoliday? {
        HolidayCatalog.next(country: country, region: profile?.administrativeAreaCode ?? country.defaultSubdivisionCode)
    }

    // MARK: - Papers and money

    private var paperTiles: some View {
        VStack(spacing: Self.gap) {
            ToolTaxCard(date: taxDate) { open(.taxes) }

            // Four tiles in every country: the services move up from the list where there is no Krankenkasse tool.
            Grid(horizontalSpacing: Self.gap, verticalSpacing: Self.gap) {
                GridRow {
                    paperTile(.documents, title: "companion.documents.title".localized, note: documentsNote) { DocumentStackArt() }
                    paperTile(.templates, note: templatesNote) { EnvelopeArt() }
                }
                GridRow {
                    paperTile(.officeVisit, note: "tools.office.note".localized) { OfficeArt() }
                    if country == .switzerland {
                        paperTile(.healthInsurance, note: "tools.kk.note".localized) { InsuranceCardArt() }
                    } else {
                        paperTile(.usefulServices, note: "tools.services.note".localized) { ServicesArt() }
                    }
                }
            }
        }
    }

    private func paperTile(_ route: JourneyToolRoute, title: String? = nil, note: String?, @ViewBuilder art: () -> some View) -> some View {
        ToolPaperTile(route: route, title: title ?? route.title, note: note, art: art()) { open(route) }
    }

    private var documentsNote: String? {
        let documents = appContainer.lifeAdmin.documents
        guard !documents.isEmpty else { return nil }
        let ready = documents.filter { $0.status == .ready || $0.status == .expiring }.count
        return "tools.documents.note".localized(with: "\(ready)", "\(documents.count)")
    }

    private var templatesNote: String? {
        let count = appContainer.contentService.getTemplatesForLocale(appContainer.currentLocale.identifier).count
        return count > 0 ? "tools.templates.note".localized(with: "\(count)") : nil
    }

    /// The day the tax screen counts down to for this person, or nil when it shows none.
    private var taxDate: Date? {
        let date: Date?
        if country == .switzerland {
            guard let rules = SwissPaperwork.current, rules.isCurrent() else { return nil }
            date = rules.taxDeadline(for: paperwork.answers(for: profile), canton: paperwork.canton(for: profile))
        } else {
            guard let rules = countryRules, rules.country == country, rules.isCurrent() else { return nil }
            if let answers = paperwork.savedAnswers(in: country) {
                date = rules.deadline(for: CountryTaxCase(country: country, answers: answers).route)
            } else {
                date = rules.date("filing")
            }
        }
        // A voluntary return years ahead is no date to hurry for.
        return date.flatMap { (0...400).contains(PaperworkDate.daysLeft(to: $0)) ? $0 : nil }
    }

    // MARK: - Work, Switzerland, people

    private var workTiles: some View {
        HStack(spacing: Self.gap) {
            ToolPhotoCard(route: .careerHub, image: .scene("story-jobs"), subtitle: JourneyToolRoute.careerHub.subtitle) { open(.careerHub) }
            ToolResumeTile { open(.cv) }
                .frame(width: 116)
        }
        .frame(height: 176)
    }

    private var photoCards: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(photoRoutes, id: \.0) { route, picture in
                    ToolPhotoCard(route: route, image: picture) { open(route) }
                        .frame(width: 152, height: 190)
                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                            content.scaleEffect(1 - min(1, abs(phase.value)) * 0.06)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollClipDisabled()
    }

    /// Photos cannot be repainted for the season, so in winter the row picks the snowy ones.
    private var photoRoutes: [(JourneyToolRoute, ToolPicture)] {
        let winter = FestiveSeason.isActiveNow
        return [
            (.discoverSwitzerland, .photo(winter ? "swiss-discovery-jungfraujoch" : "swiss-discovery-matterhorn")),
            (.cityHub, .photo("cityhub-zurich-grossmuenster")),
            (.roadmap, .scene(winter ? "city-scene-map-ch" : "journey-tool-my-plan")),
            (.moments, .photo(winter ? "swiss-discovery-engadin" : "swiss-moment-luzern"))
        ]
    }

    private var peopleList: some View {
        let routes: [JourneyToolRoute] = country == .switzerland ? [.experts, .glossary, .usefulServices] : [.experts, .glossary]
        return VStack(spacing: 0) {
            ForEach(Array(routes.enumerated()), id: \.element) { index, route in
                Button { open(route) } label: {
                    EditorialRow(icon: route.icon, title: route.title, subtitle: route.subtitle, showsDivider: index < routes.count - 1)
                }
                .buttonStyle(CardPressStyle())
                .accessibilityIdentifier(route.identifier)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 3)
        .toolSurface()
    }
}

extension JourneyToolRoute {
    var identifier: String { "journey.tool.\(rawValue)" }
}

private extension View {
    /// The white card every quiet tile sits on.
    func toolSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return background(Theme.Colors.card, in: shape)
            .overlay(shape.stroke(JourneyVisual.softBorder, lineWidth: 1))
            .contentShape(shape)
    }

    /// A small drawing that springs up the first time it is scrolled into view.
    func toolArtArrives(tilt: Double = 0) -> some View { modifier(ToolArtArrival(tilt: tilt)) }
}

private struct ToolArtArrival: ViewModifier {
    let tilt: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHere = false

    func body(content: Content) -> some View {
        let rests = isHere || reduceMotion
        content
            .scaleEffect(rests ? 1 : 0.5, anchor: .bottom)
            .rotationEffect(.degrees(rests ? tilt : tilt - 16), anchor: .bottom)
            .opacity(rests ? 1 : 0)
            .onScrollVisibilityChange(threshold: 0.6) { isVisible in
                guard isVisible, !isHere else { return }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.62).delay(0.05)) { isHere = true }
            }
    }
}

// MARK: - Letter scanner

/// A photo of a letter goes in, an answer comes out: the card plays that once and rests.
private struct ToolLetterHero: View {
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        Button(action: action) {
            Color.clear
                .frame(height: 220)
                .frame(maxWidth: .infinity)
                .background {
                    ZStack {
                        FocusedSceneImage(name: "journey-tool-documents", aspectRatio: 0.75, focusY: 0.42)
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.86), location: 0),
                                .init(color: .black.opacity(0.62), location: 0.42),
                                .init(color: .black.opacity(0.08), location: 0.86)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    }
                    .allowsHitTesting(false)
                }
                .overlay {
                    GeometryReader { proxy in
                        // Narrow phones get a smaller letter, so its frame never touches the button.
                        ScannedLetter()
                            .scaleEffect(min(1, (proxy.size.width - 220) / 142), anchor: .trailing)
                            .padding(.trailing, 18)
                            .offset(y: 5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    }
                }
                .overlay(alignment: .leading) { words }
                .cropped(to: shape)
                .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 1))
                .contentShape(shape)
                .stillShadow(shape, color: JourneyVisual.black.opacity(0.14), radius: 16, y: 8)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(JourneyToolRoute.letters.title). \(JourneyToolRoute.letters.subtitle)")
        .accessibilityIdentifier(JourneyToolRoute.letters.identifier)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(JourneyToolRoute.letters.title)
                .font(.system(size: 29, weight: .heavy))
                .foregroundColor(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            Text("tools.letters.line".localized)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.white.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Label("tools.letters.cta".localized, systemImage: "camera.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.black)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 16)
                .frame(height: 46)
                .background(JourneyVisual.lime, in: Capsule())
        }
        .multilineTextAlignment(.leading)
        .frame(width: 176, alignment: .leading)
        .padding(20)
    }
}

/// An official letter in a viewfinder. The lime line runs down the page once and marks the date on its way.
private struct ScannedLetter: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPlaced = false
    @State private var isFocused = false
    @State private var scan = 0.0
    @State private var isScanning = false
    @State private var isFound = false
    @State private var isDone = false

    private let size = CGSize(width: 112, height: 148)

    var body: some View {
        let still = reduceMotion
        ZStack {
            page
                .rotationEffect(.degrees(isPlaced || still ? 5 : 22))
                .offset(y: isPlaced || still ? 0 : 150)

            ViewfinderCorners()
                .stroke(JourneyVisual.lime, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                .frame(width: size.width + 30, height: size.height + 30)
                .scaleEffect(isFocused || still ? 1 : 1.16)
                .opacity(isFocused || still ? 1 : 0)

            beam
        }
        .frame(width: size.width + 30, height: size.height + 30)
        .accessibilityHidden(true)
        .task {
            guard !isPlaced, !still else {
                if still { isFound = true; isDone = true }
                return
            }
            await play()
        }
    }

    private func play() async {
        withAnimation(.spring(response: 0.6, dampingFraction: 0.72).delay(0.15)) { isPlaced = true }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.6).delay(0.6)) { isFocused = true }
        try? await Task.sleep(for: .seconds(0.95))
        isScanning = true
        withAnimation(.easeInOut(duration: 1.5)) { scan = 1 }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.6).delay(0.92)) { isFound = true }
        try? await Task.sleep(for: .seconds(1.5))
        withAnimation(.easeOut(duration: 0.2)) { isScanning = false }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.55)) { isDone = true }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top) {
                Image(systemName: "building.columns.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(ToolInk.ink)
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    bar(26, 3); bar(18, 3)
                }
            }
            bar(62, 6, ToolInk.ink).padding(.top, 5)
            bar(86, 3); bar(80, 3); bar(84, 3)
            // The line with the date: grey until the beam has read it.
            HStack(spacing: 4) {
                Image(systemName: "calendar").font(.system(size: 9, weight: .heavy))
                bar(34, 4, ToolInk.ink)
            }
            .foregroundColor(ToolInk.ink)
            .padding(.horizontal, 5)
            .frame(height: 17)
            .background(isFound ? JourneyVisual.lime : ToolInk.line.opacity(0.5), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .scaleEffect(isFound ? 1.12 : 1, anchor: .leading)
            bar(82, 3); bar(56, 3)
        }
        .padding(13)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "checkmark")
                .font(.system(size: 14, weight: .black))
                .foregroundColor(.black)
                .frame(width: 32, height: 32)
                .background(JourneyVisual.lime, in: Circle())
                .overlay(Circle().stroke(Color.white, lineWidth: 3))
                .scaleEffect(isDone ? 1 : 0.1)
                .opacity(isDone ? 1 : 0)
                .offset(x: 9, y: 9)
        }
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
    }

    private var beam: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [JourneyVisual.lime.opacity(0), JourneyVisual.lime.opacity(0.38)], startPoint: .top, endPoint: .bottom)
                .frame(height: 34)
            Capsule().fill(JourneyVisual.lime).frame(height: 3)
        }
        .frame(width: size.width + 18)
        .offset(y: -size.height / 2 - 17 + size.height * scan)
        .opacity(isScanning ? 1 : 0)
    }

    private func bar(_ width: CGFloat, _ height: CGFloat, _ color: Color = ToolInk.line) -> some View {
        Capsule().fill(color).frame(width: width, height: height)
    }
}

/// Four rounded corners of a camera frame.
private struct ViewfinderCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let arm: CGFloat = 18, radius: CGFloat = 9
        var path = Path()
        for (corner, x, y) in [
            (CGPoint(x: rect.minX, y: rect.minY), 1.0, 1.0),
            (CGPoint(x: rect.maxX, y: rect.minY), -1.0, 1.0),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1.0, -1.0),
            (CGPoint(x: rect.minX, y: rect.maxY), 1.0, -1.0)
        ] {
            path.move(to: CGPoint(x: corner.x + arm * x, y: corner.y))
            path.addLine(to: CGPoint(x: corner.x + radius * x, y: corner.y))
            path.addQuadCurve(to: CGPoint(x: corner.x, y: corner.y + radius * y), control: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + arm * y))
        }
        return path
    }
}

// MARK: - Time tiles

/// The plan: a ring with what is done, the next step, and Sweezy waiting with the list.
private struct ToolPlanTile: View {
    let done: Int
    let total: Int
    let nextStep: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(JourneyToolRoute.myPlan.title)
                    .font(.system(size: 19, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                Text(nextStep ?? JourneyToolRoute.myPlan.subtitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .bottomTrailing) {
                PaperworkMascot(pose: .documents, size: 148)
                    .offset(x: 18, y: 6)
            }
            .overlay(alignment: .bottomLeading) {
                if total > 0 {
                    JourneyProgressRing(done: done, total: total, size: 52, lineWidth: 6)
                        .padding(14)
                }
            }
            // The tint is see-through in the dark theme, so the card lies under it to keep the snow out.
            .background(JourneyVisual.softSurface)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .toolSurface()
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel(label)
        .accessibilityIdentifier(JourneyToolRoute.myPlan.identifier)
    }

    private var label: String {
        [JourneyToolRoute.myPlan.title, nextStep, total > 0 ? "\(done)/\(total)" : nil].compactMap { $0 }.joined(separator: ". ")
    }
}

/// A calendar page with the next date that matters for this tool.
private struct ToolDateTile: View {
    let route: JourneyToolRoute
    let date: Date?
    let note: String?
    var flipDelay = 0.26
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .top) {
                    if let date {
                        CalendarLeaf(date: date, width: 44)
                            .paperworkFlips(after: flipDelay)
                    } else {
                        ToolSymbol(name: route.icon)
                    }
                    Spacer(minLength: 4)
                    if let date {
                        Text(countdown(to: date))
                            .font(.system(size: 12, weight: .heavy).monospacedDigit())
                            .foregroundColor(isSoon(date) ? .black : JourneyVisual.primaryText)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .frame(height: 25)
                            .background(isSoon(date) ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
                    }
                }
                Spacer(minLength: 4)
                Text(route.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let note {
                    Text(note)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .toolSurface()
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel([route.title, note, date.map(countdown)].compactMap { $0 }.joined(separator: ". "))
        .accessibilityIdentifier(route.identifier)
    }

    private func isSoon(_ date: Date) -> Bool { PaperworkDate.daysLeft(to: date) <= 7 }

    private func countdown(to date: Date) -> String {
        switch PaperworkDate.daysLeft(to: date) {
        case ...0: return "deadline.countdown.today".localized
        case 1: return "deadline.countdown.tomorrow".localized
        case let days: return "deadline.countdown.days".localized(with: "\(days)")
        }
    }
}

private struct ToolSlimTile: View {
    let route: JourneyToolRoute
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                ToolSymbol(name: route.icon)
                Text(route.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 62)
            .toolSurface()
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(route.title). \(route.subtitle)")
        .accessibilityIdentifier(route.identifier)
    }
}

/// The plain grey symbol plate of the editorial rows.
private struct ToolSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .semibold))
            .foregroundColor(JourneyVisual.primaryText)
            .frame(width: 36, height: 36)
            .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - Paper tiles

/// The one black card of the page: the tax return and the day it is due.
private struct ToolTaxCard: View {
    let date: Date?
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(JourneyToolRoute.taxes.title)
                        .font(.system(size: 21, weight: .heavy))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("tools.tax.note".localized)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(0.7))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let date {
                    CalendarLeaf(date: date, width: 74, highlighted: true)
                        .toolArtArrives(tilt: 5)
                } else {
                    Image(systemName: "percent")
                        .font(.system(size: 44, weight: .black))
                        .foregroundColor(JourneyVisual.lime)
                        .toolArtArrives(tilt: 5)
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 128)
            .background(JourneyVisual.black, in: shape)
            .overlay(shape.stroke(Color.white.opacity(0.12), lineWidth: 1))
            .festiveSnow(cornerRadius: 24)
            .contentShape(shape)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel([JourneyToolRoute.taxes.title, date.map { "paperwork.until".localized(with: PaperworkDate.dayMonth($0)) }].compactMap { $0 }.joined(separator: ". "))
        .accessibilityIdentifier(JourneyToolRoute.taxes.identifier)
    }
}

private struct ToolPaperTile<Art: View>: View {
    let route: JourneyToolRoute
    let title: String
    let note: String?
    let art: Art
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                art
                    .frame(height: 54, alignment: .bottomLeading)
                    .toolArtArrives()
                    .accessibilityHidden(true)
                Spacer(minLength: 8)
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let note {
                    Text(note)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: 130)
            .toolSurface()
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel([title, note].compactMap { $0 }.joined(separator: ". "))
        .accessibilityIdentifier(route.identifier)
    }
}

// MARK: - Pictures

enum ToolPicture {
    /// A 3:2 illustration that turns wintry in the season.
    case scene(String)
    /// A photo, shown as it is.
    case photo(String)
}

private struct ToolPhotoCard: View {
    let route: JourneyToolRoute
    let image: ToolPicture
    var subtitle: String?
    /// A symbol in a lime circle, for the one card that must not be missed.
    var badge: String?
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Button(action: action) {
            Color.clear
                .overlay {
                    switch image {
                    case .scene(let name): FocusedSceneImage(name: name, focusY: 0.1, size: FocusedSceneImage.cardSize)
                    case .photo(let name): BundledPicture(name: name, size: FocusedSceneImage.cardSize)
                    }
                }
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.38),
                            .init(color: .black.opacity(0.5), location: 0.68),
                            .init(color: .black.opacity(0.84), location: 1)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(route.title)
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundColor(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.86))
                                .lineLimit(2)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .padding(14)
                }
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Image(systemName: badge)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.black)
                            .frame(width: 40, height: 40)
                            .background(JourneyVisual.lime, in: Circle())
                            .padding(10)
                    }
                }
                .clipShape(shape)
                .overlay(shape.stroke(Color.white.opacity(0.2), lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel([route.title, subtitle].compactMap { $0 }.joined(separator: ". "))
        .accessibilityIdentifier(route.identifier)
    }
}

/// The CV as a page sliding out of the tile.
private struct ToolResumeTile: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                Text(JourneyToolRoute.cv.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .overlay(alignment: .bottom) {
                ResumeArt()
                    .toolArtArrives(tilt: -6)
                    .offset(y: 16)
                    .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .toolSurface()
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(JourneyToolRoute.cv.title). \(JourneyToolRoute.cv.subtitle)")
        .accessibilityIdentifier(JourneyToolRoute.cv.identifier)
    }
}

// MARK: - Small drawings
// Paper, ink and one touch of lime. They keep their colours in the dark theme, like paper does.

private enum ToolInk {
    static let ink = Color(red: 0.07, green: 0.08, blue: 0.07)
    static let line = Color(red: 0.82, green: 0.83, blue: 0.80)
    static let edge = Color(red: 0.70, green: 0.71, blue: 0.68)
}

private struct PaperSheet<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        shape.fill(Color.white)
            .overlay(content)
            .overlay(shape.stroke(ToolInk.edge, lineWidth: 1))
            .frame(width: width, height: height)
            .shadow(color: .black.opacity(0.08), radius: 3, y: 2)
    }
}

private struct PaperLines: View {
    let widths: [CGFloat]
    var spacing: CGFloat = 4

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(widths.enumerated()), id: \.offset) { _, width in
                Capsule().fill(ToolInk.line).frame(width: width, height: 3)
            }
        }
    }
}

/// Three sheets, the front one ticked off.
private struct DocumentStackArt: View {
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            PaperSheet(width: 34, height: 44) { Color.clear }.rotationEffect(.degrees(14), anchor: .bottom).offset(x: 17, y: -1)
            PaperSheet(width: 34, height: 44) { Color.clear }.rotationEffect(.degrees(6), anchor: .bottom).offset(x: 9)
            PaperSheet(width: 35, height: 46) { PaperLines(widths: [20, 22, 16]).offset(y: -5) }
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .black))
                        .foregroundColor(.black)
                        .frame(width: 20, height: 20)
                        .background(JourneyVisual.lime, in: Circle())
                        .offset(x: 6, y: 4)
                }
        }
        .padding(.leading, 2)
        .padding(.bottom, 2)
    }
}

/// A letter looking out of its envelope.
private struct EnvelopeArt: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            PaperSheet(width: 46, height: 40) { PaperLines(widths: [28, 30, 22]).offset(y: -8) }
                .offset(y: -11)
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ToolInk.ink)
                .frame(width: 60, height: 34)
                .overlay {
                    // The two folds of the front.
                    Path { path in
                        path.move(to: CGPoint(x: 3, y: 4))
                        path.addLine(to: CGPoint(x: 30, y: 21))
                        path.addLine(to: CGPoint(x: 57, y: 4))
                    }
                    .stroke(JourneyVisual.lime, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color.white.opacity(0.18), lineWidth: 1))
        }
    }
}

/// The front of an office with a lime door.
private struct OfficeArt: View {
    var body: some View {
        VStack(spacing: 2) {
            Path { path in
                path.move(to: CGPoint(x: 30, y: 0))
                path.addLine(to: CGPoint(x: 60, y: 14))
                path.addLine(to: CGPoint(x: 0, y: 14))
                path.closeSubpath()
            }
            .fill(ToolInk.ink)
            .frame(width: 60, height: 14)
            HStack(alignment: .bottom, spacing: 5) {
                column; column
                UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6).fill(JourneyVisual.lime).frame(width: 13, height: 21)
                column; column
            }
            .frame(width: 58, height: 26, alignment: .bottom)
            .background(Color.white)
            RoundedRectangle(cornerRadius: 2).fill(ToolInk.ink).frame(width: 64, height: 5)
        }
        .background {
            // Keeps the ink readable on a dark tile.
            RoundedRectangle(cornerRadius: 6).fill(Color.white).padding(-3)
        }
        .padding(.leading, 3)
        .padding(.bottom, 2)
    }

    private var column: some View {
        RoundedRectangle(cornerRadius: 1).fill(ToolInk.ink).frame(width: 5, height: 26)
    }
}

/// An insurance card with its cross.
private struct InsuranceCardArt: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        shape.fill(ToolInk.ink)
            .frame(width: 70, height: 45)
            .overlay(alignment: .topLeading) {
                Image(systemName: "cross.fill")
                    .font(.system(size: 15, weight: .black))
                    .foregroundColor(JourneyVisual.lime)
                    .padding(7)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 4) {
                    ForEach(0..<4, id: \.self) { _ in Capsule().fill(Color.white.opacity(0.75)).frame(width: 10, height: 3) }
                }
                .padding(8)
            }
            .overlay(shape.stroke(Color.white.opacity(0.18), lineWidth: 1))
            .rotationEffect(.degrees(-5), anchor: .bottomLeading)
            .padding(.leading, 2)
    }
}

/// Four app tiles, one of them picked.
private struct ServicesArt: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) { tile(ToolInk.ink, "tram.fill", .white); tile(.white, "shield.fill", ToolInk.ink) }
            HStack(spacing: 5) { tile(.white, "creditcard.fill", ToolInk.ink); tile(JourneyVisual.lime, "star.fill", .black) }
        }
    }

    private func tile(_ fill: Color, _ symbol: String, _ ink: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .foregroundColor(ink)
            .frame(width: 24, height: 24)
            .background(fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(ToolInk.edge.opacity(0.7), lineWidth: 1))
    }
}

/// A CV page: a face, a name and a lime headline.
private struct ResumeArt: View {
    var body: some View {
        PaperSheet(width: 78, height: 104) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "person.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 24, height: 24)
                        .background(ToolInk.ink, in: Circle())
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(ToolInk.ink).frame(width: 28, height: 4)
                        Capsule().fill(ToolInk.line).frame(width: 20, height: 3)
                    }
                }
                RoundedRectangle(cornerRadius: 3).fill(JourneyVisual.lime).frame(width: 36, height: 8)
                PaperLines(widths: [56, 50, 54, 38])
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
