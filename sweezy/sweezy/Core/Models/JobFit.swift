import Foundation

/// How a vacancy and a CV fit together. Everything is worked out on the phone, without a network and without AI, and
/// the same result stands on the card, in the vacancy and in the application. It compares papers: it says nothing about
/// the decision of the employer or about what the person may legally do.
struct JobFit: Equatable {
    enum Verdict { case good, worthTrying, hard }

    enum State: Int { case missing, almost, yes, wish, unknown, fact }

    /// What one tap can put into the CV. Nothing is added without the question "Do you really have this?".
    enum Fix: Equatable {
        case addSkill(code: String, uk: String, en: String, de: String)
        case setGerman
        case addTitle(uk: String, en: String, de: String)
        case openCV(CVStep)
    }

    struct Row: Identifiable, Equatable {
        let id: String
        let state: State
        let title: String
        var detail: String?
        var fix: Fix?
    }

    /// Nil: the vacancy says too little for an honest number.
    let score: Int?
    /// In the order missing, almost, yes, wish, unknown, fact.
    let rows: [Row]

    var verdict: Verdict? {
        score.map { $0 >= 75 ? .good : $0 >= 50 ? .worthTrying : .hard }
    }

    /// Requirements the CV could be compared with, and how many of them it has.
    var judged: Int { rows.filter { [.missing, .almost, .yes].contains($0.state) }.count }
    var found: Int { rows.filter { $0.state == .yes }.count }

    // MARK: The CV

    /// What the CV says, read once and used for a whole list of vacancies.
    struct Candidate {
        let resume: CVResume
        /// The code of the residence status in the profile, such as "S".
        let residence: String?
        fileprivate let catalog: JobCatalog
        fileprivate let text: String
        fileprivate let occupations: Set<String>
        fileprivate let groups: Set<String>
        fileprivate let hasTitle: Bool
        fileprivate let german: German
        fileprivate let years: Int

        fileprivate enum German: Equatable { case absent, noLevel, level(CVLanguageLevel) }

        init(resume: CVResume, residence: String?, catalog: JobCatalog = .bundled, today: Date = Date()) {
            self.resume = resume
            self.residence = residence?.trimmed.isEmpty == false ? residence : nil
            self.catalog = catalog
            let texts = [resume.personal.title, resume.personal.summary] + resume.skills
                + resume.experience.flatMap { [$0.role, $0.achievements] } + resume.education.flatMap { [$0.degree, $0.school, $0.details] }
            text = JobWords.fold(texts.joined(separator: "\n"))
            hasTitle = !resume.personal.title.trimmed.isEmpty
            let named = ([resume.personal.title] + resume.experience.map(\.role)).compactMap { catalog.occupation(ofTitle: $0) }
            occupations = Set(named.map(\.id))
            groups = Set(named.map(\.group))
            years = CVPeriod.years(in: resume.experience.compactMap { CVPeriod($0.period) }, today: today)
            german = Self.level(of: "de", in: resume)
        }

        fileprivate static func level(of code: String, in resume: CVResume) -> German {
            let rows = resume.languages.filter { CVLanguageCatalog.code(for: $0.name) == code }
            guard !rows.isEmpty else { return .absent }
            return rows.compactMap { CVLanguageLevel($0.level) }.max().map { .level($0) } ?? .noLevel
        }

        fileprivate func years(inGroup group: String, today: Date) -> Int {
            let jobs = resume.experience.filter { catalog.occupation(ofTitle: $0.role)?.group == group }
            return CVPeriod.years(in: jobs.compactMap { CVPeriod($0.period) }, today: today)
        }
    }

    // MARK: The comparison

    /// Below this many possible points a percentage would only look exact.
    static let leastPoints = 40.0
    private static let languages = ["english": "en", "french": "fr", "italian": "it"]
    /// Conditions of the work, nothing a CV could prove.
    private static let facts: Set<String> = ["shifts", "weekend", "physical"]

    static func check(_ job: APIClient.JobItem, _ candidate: Candidate, today: Date = Date()) -> JobFit {
        var points = Points()
        let requirements = job.requirements ?? []

        profession(job, candidate, &points)
        skills(requirements, candidate, &points)
        german(job, candidate, &points)
        experience(job, requirements, candidate, &points, today: today)
        permit(job, candidate, &points)

        let schoolCodes = Set(requirements.filter { !($0.wish ?? false) && $0.group == nil }.map(\.code))
        let asksSchool = job.recognition_required == true || job.degree_required == true || !schoolCodes.isDisjoint(with: ["recognition", "degree"])
        if asksSchool, candidate.resume.education.isEmpty { points.limit = min(points.limit, 59) }

        let rows = points.rows.enumerated().sorted { ($0.element.state.rawValue, $0.offset) < ($1.element.state.rawValue, $1.offset) }.map(\.element)
        guard points.possible >= leastPoints else { return JobFit(score: nil, rows: rows) }
        return JobFit(score: min(points.limit, Int((points.earned / points.possible * 100).rounded())), rows: rows)
    }

    private struct Points {
        var earned = 0.0
        var possible = 0.0
        var limit = 100
        var rows: [Row] = []

        mutating func add(_ share: Double, of whole: Double, _ row: Row) {
            earned += share * whole
            possible += whole
            rows.append(row)
        }
    }

    /// Only when the server says that the titles are read well enough. Until then the profession is no reason for anything.
    private static func profession(_ job: APIClient.JobItem, _ candidate: Candidate, _ points: inout Points) {
        guard candidate.catalog.isOccupationScored, let asked = candidate.catalog.occupation(job.occupation) else { return }
        let title = "jobs.fit.profession".localized
        if candidate.occupations.contains(asked.id) {
            points.add(1, of: 35, Row(id: "profession", state: .yes, title: title, detail: "jobs.fit.profession.yes".localized))
        } else if candidate.groups.contains(asked.group) {
            points.add(0.5, of: 35, Row(id: "profession", state: .almost, title: title, detail: "jobs.fit.profession.almost".localized))
        } else {
            let fix: Fix? = candidate.hasTitle ? nil : .addTitle(uk: asked.uk, en: asked.en, de: asked.de)
            points.add(job.no_experience_required == true ? 0.5 : 0, of: 35,
                       Row(id: "profession", state: .missing, title: title, detail: "jobs.fit.profession.missing".localized, fix: fix))
        }
    }

    private static func skills(_ all: [APIClient.JobRequirement], _ candidate: Candidate, _ points: inout Points) {
        var units: [[APIClient.JobRequirement]] = []
        for item in all {
            if facts.contains(item.code) || item.kind == "prepare" {
                points.rows.append(Row(id: item.code, state: .fact, title: item.name, detail: (item.kind == "prepare" ? "jobs.fit.prepare" : "jobs.fit.condition").localized))
            } else if item.kind == "experience" {
                continue
            } else if item.wish == true {
                let has = share(of: item, candidate) == 1
                points.rows.append(Row(id: item.code, state: has ? .yes : .wish, title: item.name, detail: "jobs.fit.wish".localized, fix: has ? nil : fix(for: item)))
            } else if let group = item.group, let index = units.firstIndex(where: { $0.first?.group == group }) {
                units[index].append(item)
            } else {
                units.append([item])
            }
        }
        for unit in units {
            let shares = unit.map { ($0, share(of: $0, candidate)) }
            guard let best = shares.max(by: { $0.1 < $1.1 }) else { continue }
            let state: State = best.1 == 1 ? .yes : best.1 > 0 ? .almost : .missing
            // One of several is enough: the one that is there is named, otherwise all of them.
            let title = best.1 > 0 ? best.0.name : unit.map(\.name).joined(separator: " / ")
            let detail = (state == .yes ? "jobs.fit.state.yes" : state == .almost ? "jobs.fit.language.low" : unit.count > 1 ? "jobs.fit.one_of" : "jobs.fit.not_in_cv").localized
            points.add(best.1, of: 25 / Double(units.count), Row(id: unit[0].code, state: state, title: title, detail: detail, fix: best.1 == 1 ? nil : fix(for: unit[0])))
        }
    }

    private static func share(of item: APIClient.JobRequirement, _ candidate: Candidate) -> Double {
        if let code = languages[item.code] {
            switch Candidate.level(of: code, in: candidate.resume) {
            case .absent: return 0
            case .noLevel: return 1
            case .level(let level): return level >= .b1 ? 1 : 0.5
            }
        }
        return candidate.catalog.mentions(item, in: candidate.text) ? 1 : 0
    }

    private static func fix(for item: APIClient.JobRequirement) -> Fix {
        if languages[item.code] != nil { return .openCV(.skills) }
        // A diploma belongs to the education, where its name and school are asked for.
        if ["degree", "vocational", "recognition"].contains(item.code) { return .openCV(.education) }
        return .addSkill(code: item.code, uk: item.uk, en: item.en, de: item.de)
    }

    private static func german(_ job: APIClient.JobItem, _ candidate: Candidate, _ points: inout Points) {
        let title = "jobs.fit.german".localized
        guard let asked = job.german_level else {
            points.rows.append(Row(id: "german", state: .unknown, title: title, detail: "jobs.fit.german.unknown".localized))
            return
        }
        guard let level = CVLanguageLevel(asked) else {
            if asked == "none" { points.add(1, of: 20, Row(id: "german", state: .yes, title: title, detail: "jobs.fit.german.none".localized)) }
            return
        }
        let isStated = job.german_level_stated ?? false
        let name = isStated ? level.code : "≈ \(level.code)"
        let whole = isStated ? 20.0 : 10.0
        let has: Int
        let detail: String
        switch candidate.german {
        case .level(let own):
            has = own.rawValue
            detail = "jobs.fit.german.detail".localized(with: name, own == .native ? CVLanguageLevel.native.stored.lowercased() : own.code)
        case .absent, .noLevel:
            has = 0
            detail = "jobs.fit.german.no_level".localized(with: name)
        }
        let short = level.rawValue - has
        let state: State = short <= 0 ? .yes : short == 1 && has > 0 ? .almost : .missing
        points.add(state == .yes ? 1 : state == .almost ? 0.5 : 0, of: whole,
                   Row(id: "german", state: state, title: title, detail: detail, fix: has == 0 ? .setGerman : nil))
        // Without a level in the CV nobody knows how far it is. The points are missing anyway.
        if short >= 2, candidate.german != .noLevel { points.limit = min(points.limit, 49) }
    }

    private static func experience(_ job: APIClient.JobItem, _ all: [APIClient.JobRequirement], _ candidate: Candidate, _ points: inout Points, today: Date) {
        let title = "jobs.fit.experience".localized
        let asked = all.first { $0.code == "experience" }
        if job.no_experience_required == true {
            points.add(1, of: 10, Row(id: "experience", state: .yes, title: title, detail: "jobs.fit.experience.none".localized))
            return
        }
        guard let asked else { return }
        let has = !candidate.resume.experience.isEmpty
        let isSameField: Bool = {
            guard candidate.catalog.isOccupationScored, let group = candidate.catalog.occupation(job.occupation)?.group else { return false }
            return candidate.years(inGroup: group, today: today) >= 1
        }()
        let row: Row
        if isSameField {
            row = Row(id: "experience", state: .yes, title: title, detail: "jobs.fit.state.yes".localized)
        } else if has {
            row = Row(id: "experience", state: .almost, title: title, detail: "jobs.fit.experience.check".localized)
        } else {
            row = Row(id: "experience", state: asked.wish == true ? .wish : .missing, title: title, detail: "jobs.fit.not_in_cv".localized, fix: .openCV(.experience))
        }
        if asked.wish == true {
            points.rows.append(row)
        } else {
            points.add(isSameField ? 1 : has ? 0.5 : 0, of: 10, row)
        }
    }

    private static func permit(_ job: APIClient.JobItem, _ candidate: Candidate, _ points: inout Points) {
        let title = "jobs.fit.permit".localized
        let asked = job.permit_requirements ?? []
        guard !asked.isEmpty else {
            points.rows.append(Row(id: "permit", state: .unknown, title: title, detail: "jobs.fit.permit.unknown".localized))
            return
        }
        let detail = "jobs.fit.permit.asked".localized(with: asked.joined(separator: ", "))
        // Only the Swiss letters can be compared. The status of the other countries has no short name in vacancies.
        guard let own = candidate.residence, own.count == 1 else {
            points.rows.append(Row(id: "permit", state: .unknown, title: title, detail: detail))
            return
        }
        let fits = asked.contains { $0.uppercased() == own.uppercased() }
        points.add(fits ? 1 : 0, of: 10, Row(id: "permit", state: fits ? .yes : .missing, title: title, detail: detail))
        if !fits { points.limit = min(points.limit, 49) }
    }
}
