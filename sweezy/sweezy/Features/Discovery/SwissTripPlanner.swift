import SwiftUI

enum SwissTripTransport: String, CaseIterable, Identifiable {
    case publicTransit, car, walking
    var id: String { rawValue }
    var title: String { ["publicTransit": "Без авто".localized, "car": "Авто".localized, "walking": "Пішки".localized][rawValue] ?? rawValue }
    var icon: String { self == .car ? "car.fill" : (self == .walking ? "figure.walk" : "tram.fill") }
}

enum SwissTripWeather: String, CaseIterable, Identifiable {
    case any, sun, rain, snow
    var id: String { rawValue }
    var title: String { ["any": "Будь-яка".localized, "sun": "Сонце".localized, "rain": "Дощ".localized, "snow": "Сніг".localized][rawValue] ?? rawValue }
    var icon: String {
        switch self {
        case .any: return "cloud.sun.fill"
        case .sun: return "sun.max.fill"
        case .rain: return "cloud.rain.fill"
        case .snow: return "snowflake"
        }
    }
}

struct SwissTripPlan: Identifiable {
    let id = UUID()
    let place: SwissDiscoveryPlace
    let budgetCHF: Int
    let transport: SwissTripTransport
    let family: Bool
    let availableHours: Int
    var rationale: String? = nil
    var itinerary: [String] = []
    var generatedByAI = false
    var shareText: String {
        "Sweezy route: \(place.title) · \(place.region)\n\(place.route)\nBudget: up to CHF \(budgetCHF) · \(transport.title) · \(availableHours) h"
    }
}

enum SwissTripPlanner {
    static func plan(origin: String, budget: Int, transport: SwissTripTransport, family: Bool, weather: SwissTripWeather, availableHours: Int = 8) -> SwissTripPlan? {
        var candidates = SwissDiscoveryCatalog.places
        if family { candidates = candidates.filter { $0.filters.contains(.family) || $0.filters.contains(.easy) } }
        if transport == .publicTransit { candidates = candidates.filter { $0.filters.contains(.easy) || $0.settings.contains(.city) } }
        switch weather {
        case .rain: candidates = candidates.filter { $0.filters.contains(.culture) || $0.settings.contains(.city) }
        case .snow: candidates = candidates.filter { $0.settings.contains(.mountain) }
        case .sun: candidates = candidates.filter { $0.filters.contains(.nature) || $0.settings.contains(.lake) }
        case .any: break
        }
        guard !candidates.isEmpty else { candidates = SwissDiscoveryCatalog.places; return candidates.first.map { SwissTripPlan(place: $0, budgetCHF: budget, transport: transport, family: family, availableHours: availableHours) } }
        let seed = origin.unicodeScalars.reduce(budget + availableHours) { $0 + Int($1.value) } + Calendar.current.ordinality(of: .day, in: .year, for: Date())!
        return SwissTripPlan(place: candidates[abs(seed) % candidates.count], budgetCHF: budget, transport: transport, family: family, availableHours: availableHours)
    }
}

/// Plus trip planner: a light editorial form (where from, budget, time, transport, weather, family)
/// with a sticky "create" bar, then the picked place as an itinerary card.
struct SwissTripPlannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var origin = "Zürich"
    @State private var budget = 80.0
    @State private var transport: SwissTripTransport = .publicTransit
    @State private var weather: SwissTripWeather = .any
    @State private var family = false
    @State private var availableHours = 8.0
    @State private var result: SwissTripPlan?
    @State private var isGenerating = false
    @State private var errorMessage: String?
    @State private var showsResult = false
    @State private var showsCustomOrigin = false
    @State private var customOrigin = ""
    @State private var openedPlace: SwissDiscoveryPlace?
    @State private var savedPlaceIDs = Set<String>()

    private static let originCities = [
        "Zürich", "Bern", "Basel", "Genève", "Lausanne", "Luzern",
        "Lugano", "St. Gallen", "Winterthur", "Biel/Bienne", "Fribourg", "Chur"
    ]
    private static let budgetPresets = [30, 50, 80, 150]
    private static let hourPresets = [2, 4, 6, 8, 12]
    private static let heroPhotos = ["swiss-discovery-lucerne", "swiss-discovery-oeschinen", "swiss-discovery-lavaux"]

    var body: some View {
        NavigationStack {
            ZStack {
                JourneyPageBackground(garland: false)
                if showsResult, let result {
                    resultScreen(result)
                        .transition(stageTransition(edge: .trailing))
                } else {
                    formScreen
                        .transition(stageTransition(edge: .leading))
                }
            }
            .statusBarScrim()
            .toolbar(.hidden, for: .navigationBar)
            // A container element keeps the screen id without overriding the ids of its controls.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("trip.planner.screen")
            .alert("AI-план".localized, isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) { Button("OK") {} } message: { Text(errorMessage ?? "") }
            .navigationDestination(item: $openedPlace) { place in
                SwissDiscoveryDetailView(
                    place: place,
                    isSaved: savedPlaceIDs.contains(place.id),
                    toggleSaved: { toggleSaved(place) }
                )
            }
            .onAppear { savedPlaceIDs = SwissDiscoveryProgressStore.savedPlaceIDs() }
        }
        .tint(JourneyVisual.primaryText)
    }

    private func stageTransition(edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: edge))
    }

    // MARK: - Form

    private var formScreen: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    plannerKicker
                    Spacer(minLength: 8)
                    closeButton
                }

                heroCollage
                    .padding(.top, 10)

                headline
                    .padding(.top, 20)

                Text("План формується з перевірених місць Sweezy під бюджет, транспорт, склад групи й погоду.".localized)
                    .font(.system(.subheadline, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                VStack(spacing: 12) {
                    originCard
                    budgetCard
                    hoursCard
                    transportCard
                    weatherCard
                    familyCard
                }
                .padding(.top, 22)
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            stickyBar {
                VStack(spacing: 8) {
                    Text(summaryLine)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundColor(JourneyVisual.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .accessibilityHidden(true)
                    createButton
                }
            }
        }
        .alert("trip.planner.origin.other".localized, isPresented: $showsCustomOrigin) {
            TextField("trip.planner.origin.prompt".localized, text: $customOrigin)
                .textInputAutocapitalization(.words)
            Button("common.cancel".localized, role: .cancel) {}
            Button("OK") {
                let value = customOrigin.trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty { origin = value }
            }
        }
    }

    private var plannerKicker: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(JourneyVisual.kicker)
            EditorialKicker(text: "AI-план поїздки".localized)
            Text("PLUS")
                .font(.system(size: 9, weight: .black))
                .tracking(0.6)
                .foregroundColor(.black)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(JourneyVisual.lime, in: Capsule())
        }
        .accessibilityElement(children: .combine)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(width: 44, height: 44)
                .background(JourneyVisual.softSurface, in: Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
        .accessibilityLabel("Закрити".localized)
        .accessibilityIdentifier("trip.planner.close")
    }

    /// Three verified places side by side: the plan is picked from real photos, not stock art.
    private var heroCollage: some View {
        HStack(spacing: 8) {
            collagePhoto(Self.heroPhotos[0])
                .overlay(alignment: .bottomLeading) {
                    Label("swiss.discovery.places_count".localized(with: SwissDiscoveryCatalog.places.count), systemImage: "checkmark.seal.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(JourneyVisual.lime, in: Capsule())
                        .padding(10)
                }
            VStack(spacing: 8) {
                collagePhoto(Self.heroPhotos[1])
                collagePhoto(Self.heroPhotos[2])
            }
            .frame(width: 112)
        }
        .frame(height: 148)
        .accessibilityHidden(true)
    }

    private func collagePhoto(_ name: String) -> some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                Image(name)
                    .resizable()
                    .scaledToFill()
            }
            .cropped(to: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("trip.planner.headline".localized.uppercased())
            LimeMark(text: "trip.planner.headline.mark".localized.uppercased())
        }
        .font(Editorial.display(34))
        .tracking(-0.8)
        .foregroundColor(JourneyVisual.primaryText)
        .minimumScaleFactor(0.6)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Cards

    private var originCard: some View {
        Menu {
            Picker("Звідки".localized, selection: $origin) {
                ForEach(Self.originCities, id: \.self) { city in
                    Text(city).tag(city)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button {
                customOrigin = Self.originCities.contains(origin) ? "" : origin
                showsCustomOrigin = true
            } label: {
                Label("trip.planner.origin.other".localized, systemImage: "pencil")
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "location.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.black)
                    .frame(width: 44, height: 44)
                    .background(JourneyVisual.lime, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    cardLabel("Звідки".localized)
                    Text(origin)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .frame(width: 32, height: 32)
                    .background(Theme.Colors.card, in: Circle())
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\("Звідки".localized): \(origin)")
        .accessibilityIdentifier("trip.planner.origin")
    }

    private var budgetCard: some View {
        plannerCard(title: "trip.planner.budget".localized) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("trip.planner.budget.upto".localized)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(JourneyVisual.secondaryText)
                Text("\(Int(budget))")
                    .font(Editorial.display(40).monospacedDigit())
                    .foregroundColor(JourneyVisual.primaryText)
                    .contentTransition(.numericText(value: budget))
                    .animation(.snappy(duration: 0.2), value: budget)
            }
            .padding(.top, -6)
            .accessibilityHidden(true)

            Slider(value: $budget, in: 20...300, step: 10)
                .tint(JourneyVisual.primaryText)
                .accessibilityLabel("trip.planner.budget".localized)
                .accessibilityValue("до CHF %@".localized(with: "\(Int(budget))"))
                .accessibilityIdentifier("trip.planner.budget")

            HStack(spacing: 8) {
                ForEach(Self.budgetPresets, id: \.self) { preset in
                    optionChip("CHF \(preset)", selected: Int(budget) == preset) {
                        withAnimation(.snappy(duration: 0.25)) { budget = Double(preset) }
                    }
                }
            }
        }
    }

    private var hoursCard: some View {
        plannerCard(title: "trip.planner.hours".localized) {
            HStack(spacing: 8) {
                ForEach(Self.hourPresets, id: \.self) { hours in
                    optionChip("trip.planner.hours.value".localized(with: hours), selected: Int(availableHours) == hours) {
                        withAnimation(.snappy(duration: 0.25)) { availableHours = Double(hours) }
                    }
                }
            }
        }
    }

    private var transportCard: some View {
        plannerCard(title: "trip.planner.transport".localized) {
            HStack(spacing: 8) {
                ForEach(SwissTripTransport.allCases) { option in
                    optionTile(icon: option.icon, title: option.title, height: 78, selected: transport == option) {
                        withAnimation(.snappy(duration: 0.25)) { transport = option }
                    }
                    .accessibilityIdentifier("trip.planner.transport.\(option.rawValue)")
                }
            }
        }
    }

    private var weatherCard: some View {
        plannerCard(title: "Погода".localized) {
            HStack(spacing: 8) {
                ForEach(SwissTripWeather.allCases) { option in
                    optionTile(icon: option.icon, title: option.title, height: 70, selected: weather == option) {
                        withAnimation(.snappy(duration: 0.25)) { weather = option }
                    }
                    .accessibilityIdentifier("trip.planner.weather.\(option.rawValue)")
                }
            }
        }
    }

    private var familyCard: some View {
        Toggle(isOn: $family.animation(.snappy(duration: 0.25))) {
            HStack(spacing: 12) {
                JourneyCategoryIcon(symbol: "figure.2.and.child.holdinghands", swatch: JourneyCategoryPalette.sand, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Сімейний маршрут".localized)
                        .font(.system(.body, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                    Text("trip.planner.family.subtitle".localized)
                        .font(.system(.footnote, weight: .medium))
                        .foregroundColor(JourneyVisual.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(JourneyVisual.accentStrong)
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityIdentifier("trip.planner.family")
    }

    private func plannerCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            cardLabel(title)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func cardLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .bold))
            .tracking(0.8)
            .foregroundColor(JourneyVisual.secondaryText)
            .lineLimit(1)
    }

    /// Capsule choice: ink when picked, paper with a hairline otherwise.
    private func optionChip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundColor(selected ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected ? JourneyVisual.primaryText : Theme.Colors.card, in: Capsule())
                .overlay(Capsule().stroke(selected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Square icon tile for transport and weather.
    private func optionTile(icon: String, title: String, height: CGFloat, selected: Bool, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundColor(selected ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(selected ? JourneyVisual.primaryText : Theme.Colors.card, in: shape)
            .overlay(shape.stroke(selected ? Color.clear : JourneyVisual.softBorder, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var summaryLine: String {
        [
            origin,
            "до CHF %@".localized(with: "\(Int(budget))"),
            "trip.planner.hours.value".localized(with: Int(availableHours)),
            transport.title
        ].joined(separator: " · ")
    }

    private var createButton: some View {
        Button { Task { await generate() } } label: {
            HStack(spacing: 10) {
                if isGenerating {
                    ProgressView().tint(.black)
                    Text("trip.planner.generating".localized)
                } else {
                    Image(systemName: "sparkles")
                    Text("Створити маршрут".localized)
                }
            }
            .font(.system(size: 17, weight: .bold))
            .foregroundColor(.black)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(JourneyVisual.lime, in: Capsule())
            .festiveSnow(cornerRadius: 28)
            .shadow(color: JourneyVisual.black.opacity(0.12), radius: 12, y: 6)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
        .disabled(isGenerating)
        .accessibilityIdentifier("trip.planner.create")
    }

    /// Bottom bar that stays above the home indicator: solid paper, with a short fade above it
    /// so scrolled content melts away instead of being cut off.
    private func stickyBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .frame(maxWidth: .infinity)
            .background {
                JourneyVisual.pageBackground
                    .ignoresSafeArea(edges: .bottom)
                    .overlay(alignment: .top) {
                        LinearGradient(
                            colors: [JourneyVisual.pageBackground.opacity(0), JourneyVisual.pageBackground],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 28)
                        .offset(y: -28)
                    }
                    .allowsHitTesting(false)
            }
    }

    // MARK: - Result

    private func resultScreen(_ plan: SwissTripPlan) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.88)) {
                            showsResult = false
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "slider.horizontal.3")
                            Text("trip.planner.edit".localized)
                        }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(JourneyVisual.softSurface, in: Capsule())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
                    .accessibilityIdentifier("trip.planner.edit")
                    Spacer(minLength: 8)
                    closeButton
                }

                HStack(spacing: 8) {
                    EditorialKicker(text: "РЕКОМЕНДАЦІЯ".localized)
                    if plan.generatedByAI {
                        Label("trip.planner.ai_badge".localized, systemImage: "sparkles")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundColor(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(JourneyVisual.lime, in: Capsule())
                    }
                }
                .padding(.top, 16)

                resultHero(plan)
                    .padding(.top, 10)

                FlowLayout(spacing: 8) {
                    resultPill(icon: "banknote.fill", text: "до CHF %@".localized(with: "\(plan.budgetCHF)"))
                    resultPill(icon: "clock.fill", text: "trip.planner.hours.value".localized(with: plan.availableHours))
                    resultPill(icon: plan.transport.icon, text: plan.transport.title)
                    if weather != .any {
                        resultPill(icon: weather.icon, text: weather.title)
                    }
                    if plan.family {
                        resultPill(icon: "figure.2.and.child.holdinghands", text: "Сімейний маршрут".localized)
                    }
                }
                .padding(.top, 14)

                whySection(plan)
                    .padding(.top, 26)

                EditorialSectionHeader(title: "trip.planner.timeline".localized)
                    .padding(.top, 28)
                timeline(plan)
                    .padding(.top, 14)

                HStack(spacing: 8) {
                    factTile(icon: "sun.max.fill", swatch: JourneyCategoryPalette.sand, text: plan.place.season)
                    factTile(icon: "clock.fill", swatch: JourneyCategoryPalette.teal, text: plan.place.duration)
                }
                .padding(.top, 22)
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        .accessibilityIdentifier("trip.planner.result")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            stickyBar {
                HStack(spacing: 10) {
                    ShareLink(item: plan.shareText) {
                        HStack(spacing: 7) {
                            Image(systemName: "square.and.arrow.up")
                            Text("common.share".localized)
                        }
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(1)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 56)
                        .background(JourneyVisual.pageBackground, in: Capsule())
                        .overlay(Capsule().stroke(JourneyVisual.softBorder, lineWidth: 1))
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
                    .accessibilityLabel("Поділитися планом".localized)
                    .accessibilityIdentifier("trip.planner.share")

                    Button { openedPlace = plan.place } label: {
                        HStack(spacing: 8) {
                            Text("trip.planner.open_place".localized)
                            Image(systemName: "arrow.right")
                        }
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(JourneyVisual.pageBackground)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(JourneyVisual.primaryText, in: Capsule())
                        .festiveSnow(cornerRadius: 28)
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                    .accessibilityIdentifier("trip.planner.open")
                }
            }
        }
    }

    private func resultHero(_ plan: SwissTripPlan) -> some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return Button { openedPlace = plan.place } label: {
            ZStack(alignment: .bottomLeading) {
                FittedAssetImage(name: plan.place.imageName, height: 300)
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.35),
                        .init(color: .black.opacity(0.35), location: 0.6),
                        .init(color: .black.opacity(0.86), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                VStack(alignment: .leading, spacing: 8) {
                    Label(plan.place.region, systemImage: "mappin.and.ellipse")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(JourneyVisual.lime, in: Capsule())
                    Text(plan.place.title)
                        .font(.system(size: 30, weight: .black))
                        .tracking(-0.4)
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                        .multilineTextAlignment(.leading)
                }
                .padding(18)
            }
            .frame(height: 300)
            .cropped(to: shape)
            .overlay(shape.stroke(JourneyVisual.softBorder, lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityLabel("\(plan.place.title), \(plan.place.region)")
        .accessibilityIdentifier("trip.planner.result.place")
    }

    private func resultPill(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundColor(JourneyVisual.primaryText)
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .background(JourneyVisual.softSurface, in: Capsule())
    }

    /// Pull quote: the AI's reasoning, or the place summary when the plan was picked locally.
    private func whySection(_ plan: SwissTripPlan) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            cardLabel("trip.planner.why".localized)
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(JourneyVisual.lime)
                    .frame(width: 4)
                Text(plan.rationale ?? plan.place.summary)
                    .font(.system(.body, weight: .medium))
                    .foregroundColor(JourneyVisual.primaryText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private struct TimelineStep {
        let icon: String?
        let title: String?
        let text: String
    }

    private func timelineSteps(for plan: SwissTripPlan) -> [TimelineStep] {
        let start = TimelineStep(
            icon: "location.fill",
            title: "trip.planner.timeline.start".localized(with: origin),
            text: plan.transport.title
        )
        let steps: [TimelineStep]
        if plan.itinerary.isEmpty {
            steps = [
                TimelineStep(icon: nil, title: "swiss.discovery.detail.route_format".localized, text: plan.place.route),
                TimelineStep(icon: nil, title: "swiss.discovery.detail.tip".localized, text: plan.place.tip)
            ]
        } else {
            steps = plan.itinerary.map { TimelineStep(icon: nil, title: nil, text: $0) }
        }
        return [start] + steps
    }

    /// Numbered stops joined by a hairline, start marked in lime.
    private func timeline(_ plan: SwissTripPlan) -> some View {
        let steps = timelineSteps(for: plan)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let isLast = index == steps.count - 1
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 4) {
                        timelineMarker(index: index, icon: step.icon)
                        if !isLast {
                            Capsule()
                                .fill(JourneyVisual.hairline)
                                .frame(width: 2)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .frame(width: 32)

                    VStack(alignment: .leading, spacing: 3) {
                        if let title = step.title {
                            Text(title)
                                .font(.system(.subheadline, weight: .bold))
                                .foregroundColor(JourneyVisual.primaryText)
                        }
                        Text(step.text)
                            .font(.system(.subheadline, weight: step.title == nil ? .medium : .regular))
                            .foregroundColor(step.title == nil ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 6)
                    .padding(.bottom, isLast ? 0 : 20)
                    Spacer(minLength: 0)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func timelineMarker(index: Int, icon: String?) -> some View {
        ZStack {
            if let icon {
                Circle().fill(JourneyVisual.lime)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.black)
            } else {
                Circle().fill(JourneyVisual.softSurface)
                Circle().stroke(JourneyVisual.softBorder, lineWidth: 1)
                Text("\(index)")
                    .font(.system(size: 13, weight: .heavy).monospacedDigit())
                    .foregroundColor(JourneyVisual.primaryText)
            }
        }
        .frame(width: 32, height: 32)
    }

    private func factTile(icon: String, swatch: JourneyCategorySwatch, text: String) -> some View {
        HStack(spacing: 10) {
            JourneyCategoryIcon(symbol: icon, swatch: swatch, size: 32)
            Text(text)
                .font(.system(.footnote, weight: .semibold))
                .foregroundColor(JourneyVisual.primaryText)
                .lineLimit(3)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Actions

    @MainActor private func generate() async {
        await createPlan()
        guard result != nil else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.88)) {
            showsResult = true
        }
    }

    private func toggleSaved(_ place: SwissDiscoveryPlace) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if savedPlaceIDs.contains(place.id) {
            savedPlaceIDs.remove(place.id)
        } else {
            savedPlaceIDs.insert(place.id)
        }
        SwissDiscoveryProgressStore.save(savedPlaceIDs)
    }

    @MainActor private func createPlan() async {
        guard let fallback = SwissTripPlanner.plan(origin: origin, budget: Int(budget), transport: transport, family: family, weather: weather, availableHours: Int(availableHours)) else { return }
        result = fallback
        guard KeychainStore.get("access_token") != nil else { return }
        isGenerating = true
        defer { isGenerating = false }
        do {
            let ai = try await APIClient.createTripPlan(origin: origin, budget: Int(budget), transport: transport.rawValue, weather: weather.rawValue, family: family, availableHours: Int(availableHours), candidates: SwissDiscoveryCatalog.places)
            guard let place = SwissDiscoveryCatalog.places.first(where: { $0.id == ai.selectedPlaceID }) else { return }
            result = SwissTripPlan(place: place, budgetCHF: Int(budget), transport: transport, family: family, availableHours: Int(availableHours), rationale: ai.rationale, itinerary: ai.itinerary, generatedByAI: ai.generatedByAI)
        } catch { errorMessage = "Не вдалося оновити AI-план. Показано безпечну локальну рекомендацію.".localized }
    }
}
