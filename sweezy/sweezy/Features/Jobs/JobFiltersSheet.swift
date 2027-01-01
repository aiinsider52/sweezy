import SwiftUI

/// All filters on one page. Nothing changes in the list until the button is tapped.
struct JobFiltersSheet: View {
    @ObservedObject var store: JobsStore
    @Environment(\.dismiss) private var dismiss
    @State private var filters: JobsStore.Filters
    @FocusState private var isTyping: Bool

    init(store: JobsStore) {
        self.store = store
        _filters = State(initialValue: store.filters)
    }

    private var country: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }

    private var cities: [String] {
        switch country {
        case .switzerland: return ["Zürich", "Bern", "Basel", "Genève", "Lausanne", "Luzern", "Winterthur", "St. Gallen"]
        case .germany: return ["Berlin", "Hamburg", "München", "Köln", "Frankfurt", "Stuttgart", "Düsseldorf", "Leipzig"]
        case .austria: return ["Wien", "Graz", "Linz", "Salzburg", "Innsbruck", "Klagenfurt"]
        }
    }

    /// Per month, because the number in most vacancies is a monthly one.
    private var salaries: [Int] {
        switch country {
        case .switzerland: return [3_500, 4_000, 4_500, 5_000, 6_000]
        case .germany: return [2_000, 2_500, 3_000, 3_500, 4_000]
        case .austria: return [1_800, 2_200, 2_600, 3_000, 3_500]
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 30) {
                    Text("jobs.filter.title".localized).jobsTitle(32)
                    place
                    if store.hasAllFilters { german }
                    conditions
                    if store.hasAllFilters {
                        workload
                        apply
                        posted
                    }
                    salary
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.top, 4)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.immediately)
            .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
            .safeAreaInset(edge: .bottom, spacing: 0) { if !isTyping { bottomBar } }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)) }
                        .tint(JourneyVisual.primaryText)
                        .accessibilityLabel("common.close".localized)
                        .accessibilityIdentifier("jobs.filters.close")
                }
            }
        }
        .presentationDragIndicator(.visible)
        .sensoryFeedback(.selection, trigger: filters)
    }

    private func block<Content: View>(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.localized)
                .jobsFont(20, .heavy, relativeTo: .headline)
                .tracking(-0.3)
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            content()
            if let note {
                Text(note.localized)
                    .jobsFont(14, .medium, relativeTo: .footnote)
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chip(_ title: String, isOn: Bool, id: String, tap: @escaping () -> Void) -> some View {
        JobChoice(title: title, isOn: isOn, action: tap).accessibilityIdentifier("jobs.filter.\(id)")
    }

    // MARK: Blocks

    private var place: some View {
        block("jobs.filter.where") {
            if store.hasAllFilters {
                HStack(spacing: 10) {
                    Image(systemName: "mappin.and.ellipse").jobsFont(17, .bold).foregroundColor(JourneyVisual.primaryText)
                    TextField("", text: $filters.place, prompt: Text("jobs.filter.where.placeholder".localized).foregroundColor(JourneyVisual.secondaryText))
                        .jobsFont(17, .semibold)
                        .foregroundColor(JourneyVisual.primaryText)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($isTyping)
                        .onChange(of: filters.place) { _, text in if !text.trimmed.isEmpty { filters.region = nil } }
                        .accessibilityLabel("jobs.filter.where.placeholder".localized)
                        .accessibilityIdentifier("jobs.filter.place")
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 56)
                .cvBox(isFocused: isTyping, cornerRadius: 28)
            }
            FlowLayout(spacing: 8) {
                chip("jobs.filter.where.all".localized, isOn: !filters.hasPlace, id: "everywhere") { filters.place = ""; filters.region = nil }
                regionMenu
                if store.hasAllFilters {
                    ForEach(cities, id: \.self) { city in
                        chip(city, isOn: filters.place == city, id: "city.\(city)") {
                            filters.region = nil
                            filters.place = filters.place == city ? "" : city
                        }
                    }
                }
            }
        }
    }

    private var regionMenu: some View {
        Menu {
            Picker(country.subdivisionTitle, selection: Binding { filters.region } set: { filters.region = $0; filters.place = "" }) {
                Text("jobs.filter.where.all".localized).tag(String?.none)
                ForEach(CountryCatalog.subdivisions(for: country)) { Text($0.name).tag(String?.some($0.code)) }
            }
        } label: {
            JobChoiceLabel(title: filters.region.map { CountryCatalog.subdivisionName(country: country, code: $0) } ?? country.subdivisionTitle,
                           isOn: filters.region != nil, icon: "chevron.down")
        }
        .accessibilityIdentifier("jobs.filter.region")
    }

    private var german: some View {
        block("jobs.filter.german.title", note: "jobs.filter.german.note") {
            FlowLayout(spacing: 8) {
                ForEach(["none", "a1", "a2", "b1", "b2", "c2"], id: \.self) { level in
                    chip(level == "none" ? "jobs.filter.german.none".localized : level == "c2" ? "C1+" : level.uppercased(), isOn: filters.germanMax == level, id: "german.\(level)") {
                        filters.germanMax = filters.germanMax == level ? nil : level
                    }
                }
            }
        }
    }

    private var conditions: some View {
        block("jobs.filter.conditions") {
            FlowLayout(spacing: 8) {
                chip("jobs.filter.no_experience".localized, isOn: filters.noExperience, id: "no_experience") { filters.noExperience.toggle() }
                chip("jobs.filter.no_degree".localized, isOn: filters.noDegree, id: "no_degree") { filters.noDegree.toggle() }
                chip("jobs.filter.remote".localized, isOn: filters.remote, id: "remote") { filters.remote.toggle() }
            }
        }
    }

    private var workload: some View {
        block("jobs.filter.workload") {
            FlowLayout(spacing: 8) {
                ForEach(country == .switzerland ? ["full", "part"] : ["full", "part", "mini"], id: \.self) { kind in
                    chip("jobs.filter.\(kind)".localized, isOn: filters.workload == kind, id: "workload.\(kind)") {
                        filters.workload = filters.workload == kind ? nil : kind
                    }
                }
            }
        }
    }

    private var apply: some View {
        block("jobs.filter.apply") {
            FlowLayout(spacing: 8) {
                // Offered only where the server lets people send inside the app.
                ForEach(store.catalog.inAppCountries.contains(APIClient.countryCode) ? ["in_app", "email"] : ["email"], id: \.self) { kind in
                    chip("jobs.filter.apply.\(kind)".localized, isOn: filters.applyKind == kind, id: "apply.\(kind)") {
                        filters.applyKind = filters.applyKind == kind ? nil : kind
                    }
                }
            }
        }
    }

    private var posted: some View {
        block("jobs.filter.posted") {
            FlowLayout(spacing: 8) {
                chip("jobs.filter.posted.any".localized, isOn: filters.postedWithin == nil, id: "posted.any") { filters.postedWithin = nil }
                ForEach([3, 7, 14], id: \.self) { days in
                    chip("jobs.filter.posted.days".localized(with: days), isOn: filters.postedWithin == days, id: "posted.\(days)") { filters.postedWithin = days }
                }
            }
        }
    }

    private var salary: some View {
        block("jobs.filter.salary", note: "jobs.filter.salary.note") {
            FlowLayout(spacing: 8) {
                chip("jobs.filter.salary.any".localized, isOn: filters.minSalary == nil, id: "salary.any") { filters.minSalary = nil }
                ForEach(salaries, id: \.self) { value in
                    chip("\(JobText.number(value, currency: country.currencyCode)) \(country.currencyCode)", isOn: filters.minSalary == value, id: "salary.\(value)") { filters.minSalary = value }
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if filters.activeCount > 0 {
                Button { withAnimation(.snappy) { filters = JobsStore.Filters() } } label: { JobSecondLabel(title: "jobs.filter.reset".localized) }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                    .frame(maxWidth: 150)
                    .accessibilityIdentifier("jobs.filters.reset")
            }
            Button {
                let isChanged = filters != store.filters
                store.filters = filters
                dismiss()
                if isChanged { Task { await store.search() } }
            } label: { JobMainLabel(title: "jobs.filter.show".localized) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .accessibilityIdentifier("jobs.filters.show")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
    }
}

/// One of several answers. The chosen one is black.
struct JobChoice: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { JobChoiceLabel(title: title, isOn: isOn) }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
            .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

struct JobChoiceLabel: View {
    let title: String
    let isOn: Bool
    var icon: String?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 7) {
            Text(title).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if let icon { Image(systemName: icon).jobsFont(11, .black, relativeTo: .subheadline) }
        }
        .jobsFont(16, .bold, relativeTo: .subheadline)
        .foregroundColor(isOn ? (colorScheme == .dark ? .black : .white) : JourneyVisual.primaryText)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(minHeight: 46)
        .background(isOn ? (colorScheme == .dark ? Color.white : PaperworkStyle.ink) : Color.clear, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(isOn ? Color.clear : JourneyVisual.softBorder, lineWidth: 1.5) }
        .contentShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
    }
}
