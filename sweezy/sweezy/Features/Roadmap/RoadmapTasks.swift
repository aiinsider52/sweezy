import SwiftUI

/// What is done on the road map. A task is done when the person ticked it, or when the app saw it happen
/// (a plan finished, a guide of the topic read). An answer given by hand always wins, so every tick can be undone.
@MainActor
struct RoadmapTaskBook {
    let guides: [Guide]
    let checklists: [Checklist]
    let readGuideIDs: Set<String>
    var defaults: UserDefaults = .standard

    /// `true` and `false` come from the person. Version 2.5 wrote only `true`.
    private func answer(_ task: LevelTask) -> Bool? {
        defaults.object(forKey: AccountScopedStorage.roadmapTaskCompletedKey(for: task.id)) as? Bool
    }

    private func seenKey(_ level: RoadmapLevel) -> String {
        AccountScopedStorage.namespaced("roadmap.level.\(level.id).completed_tasks")
    }

    func isDone(_ task: LevelTask, in level: RoadmapLevel) -> Bool {
        if let answer = answer(task) { return answer }
        return happened(task) || (defaults.stringArray(forKey: seenKey(level)) ?? []).contains(task.id)
    }

    func set(_ isDone: Bool, for task: LevelTask) {
        defaults.set(isDone, forKey: AccountScopedStorage.roadmapTaskCompletedKey(for: task.id))
    }

    /// Remembers what has happened: guides come and go with the language and the server, the tick stays.
    func keepWhatHappened(in level: RoadmapLevel) {
        let saved = Set(defaults.stringArray(forKey: seenKey(level)) ?? [])
        let all = saved.union(level.tasks.filter { happened($0) }.map(\.id))
        if all != saved { defaults.set(all.sorted(), forKey: seenKey(level)) }
    }

    /// Share of the tasks this person can open.
    func progress(of level: RoadmapLevel, isPremium: Bool) -> Double {
        let open = level.tasks.filter { isPremium || !$0.isPremiumOnly }
        guard !open.isEmpty else { return 0 }
        return Double(open.filter { isDone($0, in: level) }.count) / Double(open.count)
    }

    private func happened(_ task: LevelTask) -> Bool {
        guard let target = task.targetId else { return false }
        switch task.type {
        case .checklist:
            return plans(target).contains { !$0.steps.isEmpty && JourneyPlanProgress.completed($0, defaults: defaults).count == $0.steps.count }
        case .guideCategory:
            return guides.contains { $0.category.rawValue == target && readGuideIDs.contains($0.id.uuidString) }
        case .guide:
            return readGuideIDs.contains(target)
        case .action:
            return false
        }
    }

    private func plans(_ category: String) -> [Checklist] { checklists.filter { $0.category.rawValue == category } }
}

extension RoadmapTaskBook {
    init(app: AppContainer) {
        let locale = app.currentLocale.identifier
        self.init(
            guides: app.contentService.getGuidesForLocale(locale),
            checklists: app.contentService.getChecklistsForLocale(locale),
            readGuideIDs: app.userStats.allReadGuideIds()
        )
    }
}

/// Where a task of the road map leads.
enum RoadmapDestination: Hashable, Identifiable {
    enum Tool: Hashable { case letters, healthInsurance, jobs, taxes }

    case guide(Guide)
    case guides(GuideCategory)
    case plan(Checklist)
    case tool(Tool)
    /// These two leave the page: the map is a tab of its own, a web page opens in the browser.
    case places(PlaceType)
    case web(URL)

    var id: Self { self }
}

extension RoadmapTaskBook {
    /// `nil` only for a task that happens in life and is ticked by hand.
    func destination(of task: LevelTask, language: String) -> RoadmapDestination? {
        guard let target = task.targetId else { return nil }
        switch task.type {
        case .checklist:
            if let plan = plans(target).first(where: { !$0.steps.isEmpty }) { return .plan(plan) }
            // Some languages have no plan on the topic yet; the guides cover it.
            let topic: GuideCategory? = target == ChecklistCategory.arrival.rawValue ? .documents
                : (target == ChecklistCategory.family.rawValue ? .integration : GuideCategory(rawValue: target))
            return .guides(topic ?? .integration)
        case .guideCategory:
            return .guides(GuideCategory(rawValue: target) ?? .integration)
        case .guide:
            return guide([target], language) ?? .guides(.integration)
        case .action:
            return action(target, language)
        }
    }

    private func action(_ target: String, _ language: String) -> RoadmapDestination? {
        func read(_ ids: String..., topic: GuideCategory) -> RoadmapDestination { guide(ids, language) ?? .guides(topic) }

        switch target {
        case "map-gemeinde": return .places(.government)
        case "check-mailbox": return .tool(.letters)
        case "compare-insurance": return .tool(.healthInsurance)
        case "apply-jobs": return .tool(.jobs)
        case "file-tax-return": return .tool(.taxes)
        case "save-contacts": return read("comp-{l}-emergency-001", "emergency-{l}-001", topic: .emergency)
        case "open-bank-account": return read("55555555-5555-5555-5555-555555555002", "comp-{l}-banking-001", topic: .banking)
        case "get-sim": return read("5d1c1a1b-8d4e-4c24-9fd2-4d7e8b8c1001", topic: .integration)
        case "setup-twint": return read("banking-{l}-002", "comp-{l}-banking-001", topic: .banking)
        case "find-hausarzt": return read("healthcare-{l}-001", "comp-{l}-healthcare-001", topic: .healthcare)
        case "apply-premienverbilligung": return read("finance-{l}-004", "33333333-3333-3333-3333-333333333002", topic: .healthcare)
        case "diploma-recognition": return read("work-{l}-003", topic: .work)
        case "enroll-language": return read("education-{l}-002", "44444444-4444-4444-4444-444444444002", topic: .education)
        case "find-tandem": return read("comp-{l}-integration-001", topic: .integration)
        case "join-club", "join-verein":
            return read("ls005-life-ch-verein-community", "ls005-{l}-life-ch-verein", topic: .lifestyle)
        case "open-3a", "setup-3a-autopay":
            return read("ls002-life-ch-pillar-3a", "ls002-{l}-life-ch-pillar3a", topic: .lifestyle)
        case "check-pillar2": return read("finance-{l}-005", "banking-{l}-005", topic: .finance)
        case "get-halbtax", "calculate-ga-vs-halbtax":
            return read("77777777-7777-7777-7777-777777777001", "comp-{l}-transport-001", topic: .transport)
        case "exchange-license": return read("doc-{l}-004", "77777777-7777-7777-7777-777777777002", topic: .documents)
        case "register-bicycle": return read("transport-{l}-002", topic: .transport)
        case "apply-kinderzulagen": return read("44444444-4444-4444-4444-444444444003", topic: .education)
        case "find-activities": return read("education-{l}-006", "integration-{l}-006", topic: .education)
        case "health-checkup": return read("comp-{l}-healthcare-001", topic: .healthcare)
        case "check-betreibung": return read("doc-{l}-005", topic: .documents)
        case "naturalization-check", "start-naturalization": return read("integration-{l}-005", topic: .integration)
        case "apply-permit-c":
            return read("ls006-life-ch-permit-c-citizenship", "ls006-{l}-life-ch-permit-c", topic: .lifestyle)
        case "volunteer": return read("integration-{l}-004", topic: .integration)
        case "setup-ebill": return web("https://www.ebill.ch")
        case "register-rav": return web(language == "de" ? "https://www.arbeit.swiss/de" : "https://www.arbeit.swiss/en")
        case "create-linkedin": return web("https://www.linkedin.com/")
        case "language-test-a2", "fide-b1-test": return web("https://fide-info.ch")
        case "download-sbb": return web("https://apps.apple.com/ch/app/sbb-mobile/id294855237")
        case "vote":
            return web(language == "de" ? "https://www.ch.ch/de/abstimmungen-und-wahlen/" : "https://www.ch.ch/en/votes-and-elections/")
        default: return nil
        }
    }

    private func guide(_ ids: [String], _ language: String) -> RoadmapDestination? {
        for raw in ids {
            let id = Guide.stableUUID(from: raw.replacingOccurrences(of: "{l}", with: language))
            if let guide = guides.first(where: { $0.id == id }) { return .guide(guide) }
        }
        return nil
    }

    private func web(_ address: String) -> RoadmapDestination? { URL(string: address).map(RoadmapDestination.web) }
}

/// The page behind a task, opened inside the level so that Back returns to its list.
struct RoadmapDestinationView: View {
    let destination: RoadmapDestination

    var body: some View {
        switch destination {
        case .guide(let guide): GuideDetailView(guide: guide)
        case .guides(let topic): RoadmapGuideList(topic: topic)
        case .plan(let plan): ChecklistDetailView(checklist: plan)
        case .tool(.letters): LetterExplainerView()
        case .tool(.healthInsurance): HealthInsuranceView()
        case .tool(.jobs): JobsView()
        case .tool(.taxes): TaxHelperView()
        case .places, .web: EmptyView()
        }
    }
}

private struct RoadmapGuideList: View {
    let topic: GuideCategory
    @EnvironmentObject private var appContainer: AppContainer
    @State private var selected: Guide?

    private var guides: [Guide] {
        appContainer.contentService.getGuidesForLocale(appContainer.currentLocale.identifier).filter { $0.category == topic }
    }

    var body: some View {
        let guides = self.guides
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text(topic.localizedName)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 8)
                if guides.isEmpty {
                    MascotEmptyState(title: "roadmap.guides.empty".localized, subtitle: "roadmap.guides.empty.hint".localized)
                        .padding(.top, 24)
                }
                ForEach(guides) { guide in
                    Button { selected = guide } label: {
                        JourneyGuideCompactRow(
                            guide: guide,
                            imageName: guide.coverAsset,
                            isRead: appContainer.userStats.isGuideRead(id: guide.id)
                        )
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .background(JourneyPageBackground())
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selected) { GuideDetailView(guide: $0) }
    }
}
