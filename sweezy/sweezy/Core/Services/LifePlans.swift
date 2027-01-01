import Foundation

/// Text in the three app languages.
struct LocalizedText: Decodable, Hashable {
    let uk: String
    let en: String
    let de: String

    var current: String {
        switch AppLanguage.current {
        case .uk: return uk
        case .de: return de
        case .en: return en
        }
    }
}

/// A life situation ("moving flat", "new job") with country-specific steps (`life_plans_dach.json`).
struct LifePlan: Decodable, Identifiable, Hashable {
    struct Step: Decodable, Identifiable, Hashable {
        let id: String
        let countries: [String]
        let title: LocalizedText
        let detail: LocalizedText
        let when: LocalizedText?
        let link: String?

        var url: URL? { link.flatMap(URL.init(string:)) }
    }

    let id: String
    let icon: String
    let title: LocalizedText
    let subtitle: LocalizedText
    let countries: [String]
    let steps: [Step]

    func steps(for country: ResidenceCountry) -> [Step] {
        steps.filter { $0.countries.contains(country.rawValue) }
    }
}

enum LifePlanCatalog {
    static let plans: [LifePlan] = {
        guard let url = Bundle.main.url(forResource: "life_plans_dach", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([LifePlan].self, from: data)) ?? []
    }()

    static func plans(for country: ResidenceCountry) -> [LifePlan] {
        plans.filter { $0.countries.contains(country.rawValue) && !$0.steps(for: country).isEmpty }
    }

    static func plan(id: String) -> LifePlan? { plans.first { $0.id == id } }
}

/// Which situations the user follows, which steps are done and which they removed.
@MainActor
final class LifePlanStore: ObservableObject {
    static let shared = LifePlanStore()

    private enum Key {
        static let active = "lifeplans.active"
        static let done = "lifeplans.done"
        static let hidden = "lifeplans.hidden"
    }

    @Published private(set) var activeIDs: [String]
    @Published private(set) var doneStepIDs: Set<String>
    @Published private(set) var hiddenStepIDs: Set<String>

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        activeIDs = defaults.stringArray(forKey: Key.active) ?? []
        doneStepIDs = Set(defaults.stringArray(forKey: Key.done) ?? [])
        hiddenStepIDs = Set(defaults.stringArray(forKey: Key.hidden) ?? [])
    }

    func activePlans(for country: ResidenceCountry) -> [LifePlan] {
        activeIDs.compactMap(LifePlanCatalog.plan(id:)).filter { !$0.steps(for: country).isEmpty }
    }

    func isActive(_ plan: LifePlan) -> Bool { activeIDs.contains(plan.id) }

    func add(_ plan: LifePlan) {
        guard !activeIDs.contains(plan.id) else { return }
        activeIDs.insert(plan.id, at: 0)
        save()
    }

    func remove(_ plan: LifePlan) {
        activeIDs.removeAll { $0 == plan.id }
        save()
    }

    func isDone(_ step: LifePlan.Step) -> Bool { doneStepIDs.contains(step.id) }
    func isHidden(_ step: LifePlan.Step) -> Bool { hiddenStepIDs.contains(step.id) }

    func toggleDone(_ step: LifePlan.Step) {
        if doneStepIDs.contains(step.id) { doneStepIDs.remove(step.id) } else { doneStepIDs.insert(step.id) }
        save()
    }

    func hide(_ step: LifePlan.Step) {
        hiddenStepIDs.insert(step.id)
        save()
    }

    func restoreHidden(in plan: LifePlan) {
        for step in plan.steps { hiddenStepIDs.remove(step.id) }
        save()
    }

    /// Steps still shown for the user's country (removed ones excluded).
    func visibleSteps(_ plan: LifePlan, country: ResidenceCountry) -> [LifePlan.Step] {
        plan.steps(for: country).filter { !hiddenStepIDs.contains($0.id) }
    }

    func progress(_ plan: LifePlan, country: ResidenceCountry) -> (done: Int, total: Int) {
        let steps = visibleSteps(plan, country: country)
        return (steps.filter { doneStepIDs.contains($0.id) }.count, steps.count)
    }

    func removeAll() {
        activeIDs = []
        doneStepIDs = []
        hiddenStepIDs = []
        save()
    }

    private func save() {
        defaults.set(activeIDs, forKey: Key.active)
        defaults.set(Array(doneStepIDs), forKey: Key.done)
        defaults.set(Array(hiddenStepIDs), forKey: Key.hidden)
    }
}
