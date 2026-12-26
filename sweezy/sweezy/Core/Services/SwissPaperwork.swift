import Foundation

/// Swiss tax return and health insurance rules, bundled as `swiss_paperwork.json`.
///
/// Every date and amount in that file was read on an official page; the page is stored next to it and
/// shown in the app together with `checkedOn`. Cantons that were not checked are simply absent, and the
/// screens then say "look on your form" instead of guessing.
struct SwissPaperwork: Decodable {
    enum Certainty: String, Decodable {
        /// The canton has published this date for this filing year.
        case published
        /// A standing rule. The binding date is on the person's own form.
        case rule
        /// Only last year's date is published so far.
        case previousYear = "previous_year"
    }

    struct AssetThresholds: Decodable, Hashable {
        let income: Int
        let single: Int
        let couple: Int
    }

    struct Tax: Decodable {
        let filing: String
        let filingSelfEmployed: String?
        /// Until when the canton accepts the return without any request (Vaud).
        let tolerance: String?
        let certainty: Certainty
        let source: URL
        let extensionText: LocalizedText
        let extensionSource: URL
        let late: LocalizedText?
        let voluntaryURL: URL?
        let voluntaryOnlineOnly: Bool?
        let assetThresholds: AssetThresholds?
        let protectionNote: LocalizedText?
        let protectionSource: URL?

        private enum CodingKeys: String, CodingKey {
            case filing, filingSelfEmployed, tolerance, certainty, source
            case extensionText = "extension"
            case extensionSource, late, voluntaryURL, voluntaryOnlineOnly, assetThresholds, protectionNote, protectionSource
        }
    }

    struct Premium: Decodable {
        let deadline: String?
        /// The main deadline has passed but late applications still count from a later month (Lucerne).
        let lateAllowed: Bool?
        let office: String
        let url: URL
        let source: URL
        let text: LocalizedText
        let limits: IncomeLimits?
    }

    struct CantonRules: Decodable {
        let code: String
        let tax: Tax
        let premium: Premium
    }

    struct Links: Decodable {
        let directTax: URL
        let sourceTax: URL
        let taxDocuments: URL
        let insuranceFAQ: URL
        let insuranceLaw: URL
        let insuranceOrdinance: URL
        let premiumReduction: URL
        let protectionStatus: URL
        let priminfo: URL
    }

    let taxYear: Int
    let filingYear: Int
    let checkedOn: String
    let validUntil: String
    let voluntaryDeadline: String
    let links: Links
    let cantons: [CantonRules]
    let premiumOffices: [PremiumOffice]?

    func premiumOffice(for canton: Canton) -> PremiumOffice? {
        premiumOffices?.first { $0.code == canton.rawValue }
    }

    func rules(for canton: Canton) -> CantonRules? {
        cantons.first { $0.code == canton.rawValue }
    }

    /// After this date the numbers describe a finished year, so the screens stop showing them as current.
    func isCurrent(on date: Date = Date()) -> Bool {
        guard let end = PaperworkDate.parse(validUntil) else { return false }
        return PaperworkDate.calendar.startOfDay(for: date) <= end
    }

    static let current: SwissPaperwork? = load(from: .main)

    static func load(from bundle: Bundle) -> SwissPaperwork? {
        guard let url = bundle.url(forResource: "swiss_paperwork", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SwissPaperwork.self, from: data)
    }
}

/// Calendar days without a time, as offices use them.
enum PaperworkDate {
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func parse(_ raw: String) -> Date? {
        let parts = raw.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func daysLeft(to date: Date, from now: Date = Date()) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// "31 березня"
    static func dayMonth(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).locale(AppLanguage.current.locale))
    }

    /// "31 березня 2027"
    static func full(_ date: Date) -> String {
        // Ukrainian adds "р." after the year, which doubles the full stop at the end of a sentence.
        let text = date.formatted(.dateTime.day().month(.wide).year().locale(AppLanguage.current.locale))
        return text.replacingOccurrences(of: "\\s*р\\.$", with: "", options: .regularExpression)
    }

    static func weekday(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).locale(AppLanguage.current.locale))
    }

    /// Letters are not received at weekends: the federal office moved Sunday 30 November 2025 to Friday 28.
    static func lastWorkingDay(onOrBefore date: Date) -> Date {
        var day = date
        while calendar.isDateInWeekend(day) {
            day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        }
        return day
    }
}

// MARK: - Tax return: who has to file

/// What the person told us on the tax screen. Stays on the device.
struct TaxAnswers: Codable, Equatable {
    enum Permit: String, Codable, CaseIterable, Identifiable {
        case s, b, c, other
        var id: String { rawValue }

        init(_ permit: PermitType) {
            switch permit {
            case .s: self = .s
            case .b: self = .b
            case .c: self = .c
            case .f, .n, .l, .other: self = .other
            }
        }
    }

    enum Work: String, Codable, CaseIterable, Identifiable {
        case employed, selfEmployed, none
        var id: String { rawValue }
    }

    var permit: Permit
    /// Husband or wife is Swiss or holds a C permit: no tax at source for either of them.
    var spouseSettled = false
    var work: Work = .employed
    var salaryAtLeast120k = false
    var otherIncomeOrAssets = false

    var route: TaxRoute {
        if permit == .c || spouseSettled { return .ordinary }
        switch work {
        case .selfEmployed: return .ordinary
        case .none: return .ask
        case .employed: return salaryAtLeast120k || otherIncomeOrAssets ? .required : .voluntary
        }
    }
}

enum TaxRoute: String, CaseIterable {
    /// Files a normal return every year (C permit, settled spouse, self-employed).
    case ordinary
    /// Taxed at source, but has to file afterwards as well (Art. 89 DBG).
    case required
    /// Taxed at source and free to choose (Art. 89a DBG).
    case voluntary
    /// No salary: the rules depend on the situation, so the screen sends people to the tax office.
    case ask
}

extension SwissPaperwork {
    /// The day the plan counts down to, or nil when the canton's date is not known to us.
    func taxDeadline(for answers: TaxAnswers, canton: Canton) -> Date? {
        switch answers.route {
        case .voluntary, .required:
            // Both have the same federal date: the request, or asking for the form if it has not arrived.
            return PaperworkDate.parse(voluntaryDeadline)
        case .ordinary:
            guard let tax = rules(for: canton)?.tax else { return nil }
            let raw = answers.work == .selfEmployed ? tax.filingSelfEmployed ?? tax.filing : tax.filing
            return PaperworkDate.parse(raw)
        case .ask:
            return nil
        }
    }
}

// MARK: - Health insurance: when the insurer can be changed

struct InsuranceSwitchWindow: Identifiable, Equatable {
    enum Kind: String { case midYear, newYear }

    let kind: Kind
    /// The letter must have arrived by this day.
    let letterBy: Date
    /// Last day with the old insurer.
    let endsOn: Date
    /// First day with the new insurer.
    let startsOn: Date

    var id: String { kind.rawValue }

    /// The next chance of each kind, soonest first.
    static func upcoming(from now: Date = Date()) -> [InsuranceSwitchWindow] {
        [next(.midYear, from: now), next(.newYear, from: now)]
            .compactMap { $0 }
            .sorted { $0.letterBy < $1.letterBy }
    }

    static func next(_ kind: Kind, from now: Date = Date()) -> InsuranceSwitchWindow? {
        let calendar = PaperworkDate.calendar
        let today = calendar.startOfDay(for: now)
        let year = calendar.component(.year, from: today)
        for candidate in [year, year + 1] {
            guard let window = window(kind, year: candidate), window.letterBy >= today else { continue }
            return window
        }
        return nil
    }

    private static func window(_ kind: Kind, year: Int) -> InsuranceSwitchWindow? {
        let calendar = PaperworkDate.calendar
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        switch kind {
        case .midYear:
            guard let by = day(year, 3, 31), let ends = day(year, 6, 30), let starts = day(year, 7, 1) else { return nil }
            return InsuranceSwitchWindow(kind: kind, letterBy: PaperworkDate.lastWorkingDay(onOrBefore: by), endsOn: ends, startsOn: starts)
        case .newYear:
            guard let by = day(year, 11, 30), let ends = day(year, 12, 31), let starts = day(year + 1, 1, 1) else { return nil }
            return InsuranceSwitchWindow(kind: kind, letterBy: PaperworkDate.lastWorkingDay(onOrBefore: by), endsOn: ends, startsOn: starts)
        }
    }
}

// MARK: - Papers for the tax return

/// Papers most people need. Ticks live in `OfficeChecklistStore` under a key per tax year.
enum TaxPapers {
    static let ids = ["salary", "accounts", "insurance", "medical", "childcare", "training", "pension"]

    static func storeKey(taxYear: Int) -> String { "tax-papers-\(taxYear)" }
}

// MARK: - Letters

/// Ready letters in `templates_dach.json`. The letter itself is always German, the form around it is in
/// the app language.
enum PaperworkLetter {
    case insuranceCancellation, taxExtension, voluntaryTaxRequest
    case taxExtensionGermany, taxExtensionAustria

    var templateID: UUID? {
        let ids: (uk: String, en: String, de: String)
        switch self {
        case .insuranceCancellation:
            ids = ("8ad75ed6-b95b-40a5-b71a-2d199c04e379", "5b0a1f0e-6f57-4c58-9a43-3a4f0f3f7d11", "28d4c7e7-2c3c-4547-ab33-0004d66e0455")
        case .taxExtension:
            ids = ("0c1d6a54-0d3f-4d0b-8d6b-6a2b7a9f1e21", "0c1d6a54-0d3f-4d0b-8d6b-6a2b7a9f1e22", "0c1d6a54-0d3f-4d0b-8d6b-6a2b7a9f1e23")
        case .voluntaryTaxRequest:
            ids = ("7e3b9f42-51c8-4a1e-9d57-2f6c8b0a4d31", "7e3b9f42-51c8-4a1e-9d57-2f6c8b0a4d32", "7e3b9f42-51c8-4a1e-9d57-2f6c8b0a4d33")
        case .taxExtensionGermany:
            ids = ("b1d4c6a2-7e35-4f18-9c0a-5d2e8f7b3a11", "b1d4c6a2-7e35-4f18-9c0a-5d2e8f7b3a12", "b1d4c6a2-7e35-4f18-9c0a-5d2e8f7b3a13")
        case .taxExtensionAustria:
            ids = ("c2e5d7b3-8f46-4a29-8d1b-6e3f908c4b21", "c2e5d7b3-8f46-4a29-8d1b-6e3f908c4b22", "c2e5d7b3-8f46-4a29-8d1b-6e3f908c4b23")
        }
        switch AppLanguage.current {
        case .uk: return UUID(uuidString: ids.uk)
        case .en: return UUID(uuidString: ids.en)
        case .de: return UUID(uuidString: ids.de)
        }
    }

    func template(in templates: [DocumentTemplate]) -> DocumentTemplate? {
        guard let templateID else { return nil }
        return templates.first { $0.id == templateID }
    }

    /// What the app already knows, so the person types less.
    static func commonValues(for profile: UserProfile?, today: Date = Date()) -> [String: String] {
        var values = ["DATE": PaperworkDate.iso(today)]
        let name = profile?.fullName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { values["YOUR_NAME"] = name }
        return values
    }
}

extension Canton {
    /// German letters only make sense where the office works in German.
    var writesInGerman: Bool {
        switch self {
        case .geneva, .vaud, .neuchatel, .jura, .ticino: return false
        default: return true
        }
    }
}

// MARK: - What the person chose

/// Canton and answers for the paperwork screens, kept on this device only.
@MainActor
final class PaperworkStore: ObservableObject {
    static let shared = PaperworkStore()

    private enum Key {
        static let canton = "paperwork.canton"
        static let answers = "paperwork.tax.answers"
        /// Germany and Austria keep their own answers, so moving there and back loses nothing.
        static func answers(_ country: ResidenceCountry) -> String { "paperwork.tax.answers.\(country.rawValue.lowercased())" }
    }

    /// Set only when the person looks at another canton than the one in their profile.
    @Published private(set) var cantonOverride: Canton?
    @Published private(set) var savedAnswers: TaxAnswers?
    @Published private var countryAnswers: [ResidenceCountry: CountryTaxAnswers] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        cantonOverride = defaults.string(forKey: Key.canton).flatMap(Canton.init(rawValue:))
        savedAnswers = defaults.data(forKey: Key.answers).flatMap { try? JSONDecoder().decode(TaxAnswers.self, from: $0) }
        for country in ResidenceCountry.allCases where country != .switzerland {
            countryAnswers[country] = defaults.data(forKey: Key.answers(country)).flatMap { try? JSONDecoder().decode(CountryTaxAnswers.self, from: $0) }
        }
    }

    func removeAll() {
        cantonOverride = nil
        savedAnswers = nil
        countryAnswers = [:]
        defaults.removeObject(forKey: Key.canton)
        defaults.removeObject(forKey: Key.answers)
        ResidenceCountry.allCases.forEach { defaults.removeObject(forKey: Key.answers($0)) }
    }

    func canton(for profile: UserProfile?) -> Canton {
        cantonOverride ?? profile?.canton ?? .zurich
    }

    func choose(_ canton: Canton, profile: UserProfile?) {
        cantonOverride = canton == profile?.canton ? nil : canton
        if let cantonOverride {
            defaults.set(cantonOverride.rawValue, forKey: Key.canton)
        } else {
            defaults.removeObject(forKey: Key.canton)
        }
    }

    func answers(for profile: UserProfile?) -> TaxAnswers {
        savedAnswers ?? TaxAnswers(permit: profile.map { TaxAnswers.Permit($0.permitType) } ?? .s)
    }

    func save(_ answers: TaxAnswers) {
        savedAnswers = answers
        if let data = try? JSONEncoder().encode(answers) { defaults.set(data, forKey: Key.answers) }
    }

    func savedAnswers(in country: ResidenceCountry) -> CountryTaxAnswers? { countryAnswers[country] }

    func save(_ answers: CountryTaxAnswers, in country: ResidenceCountry) {
        countryAnswers[country] = answers
        if let data = try? JSONEncoder().encode(answers) { defaults.set(data, forKey: Key.answers(country)) }
    }
}
