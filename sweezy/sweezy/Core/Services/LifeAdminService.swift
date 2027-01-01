import Foundation
import Combine

enum LifeDeadlineCategory: String, Codable, CaseIterable {
    case permit
    case insurance
    case tax
    case registration
    case document
    case appointment
    case personal

    var icon: String {
        switch self {
        case .permit: return "person.text.rectangle"
        case .insurance: return "cross.case.fill"
        case .tax: return "building.columns.fill"
        case .registration: return "house.and.flag.fill"
        case .document: return "doc.text.fill"
        case .appointment: return "calendar.badge.clock"
        case .personal: return "checkmark.circle.fill"
        }
    }
}

struct LifeDeadline: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let dueDate: Date
    let category: LifeDeadlineCategory
    let sourceTitle: String
    let sourceURL: URL?
    let isCompleted: Bool

    var daysRemaining: Int {
        Calendar.current.dateComponents(
            [.day],
            from: Calendar.current.startOfDay(for: Date()),
            to: Calendar.current.startOfDay(for: dueDate)
        ).day ?? 0
    }

    var urgency: DeadlineUrgency {
        switch daysRemaining {
        case ..<0: return .overdue
        case 0...7: return .urgent
        case 8...30: return .soon
        default: return .later
        }
    }
}

enum DeadlineUrgency: String {
    case overdue
    case urgent
    case soon
    case later
}

enum ReadinessDocumentCategory: String, Codable, CaseIterable {
    case identity
    case residence
    case health
    case work
    case housing
    case family

    var icon: String {
        switch self {
        case .identity: return "person.text.rectangle"
        case .residence: return "building.columns"
        case .health: return "cross.case"
        case .work: return "briefcase"
        case .housing: return "house"
        case .family: return "person.3"
        }
    }
}

struct ReadinessDocument: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let category: ReadinessDocumentCategory
    let requiredFor: String
    let sourceTitle: String
    let sourceURLString: String
    var isReady: Bool
    var expiryDate: Date?

    var sourceURL: URL? { URL(string: sourceURLString) }
    /// Stored already translated; shown in the current app language.
    var displayTitle: String { title.localizationKey.localized }
    var displayRequiredFor: String { requiredFor.localizationKey.localized }

    var status: ReadinessDocumentStatus {
        guard isReady else { return .missing }
        guard let expiryDate else { return .ready }
        let days = Calendar.current.dateComponents([.day], from: Date(), to: expiryDate).day ?? 0
        if days < 0 { return .expired }
        if days <= 90 { return .expiring }
        return .ready
    }
}

enum ReadinessDocumentStatus: String {
    case missing
    case ready
    case expiring
    case expired
}

struct WeeklyDigestSnapshot {
    let urgentDeadlines: [LifeDeadline]
    let nextActions: [LifeDeadline]
    let missingDocuments: [ReadinessDocument]
    let upcomingAppointments: [Appointment]

    var summary: String {
        let urgent = urgentDeadlines.count
        let documents = missingDocuments.count
        let appointments = upcomingAppointments.count
        return "Термінові: %@ · Документи: %@ · Зустрічі: %@".localized(with: "\(urgent)", "\(documents)", "\(appointments)")
    }
}

@MainActor
final class LifeAdminService: ObservableObject {
    @Published private(set) var documents: [ReadinessDocument] = []
    @Published private(set) var completedDeadlineIDs: Set<String> = []
    /// Dates the user added by hand (tax return, licence exchange…). Edited through `saveDeadline`.
    @Published var personalDeadlines: [PersonalDeadline] = []
    /// Who the reminders are written for; set from the profile.
    private(set) var reminderCountry: ResidenceCountry = .switzerland
    private(set) var reminderPermitCode = "S"
    private(set) var reminderStatusCode = "S"
    /// The permit date lives in the profile. This takes it there when it is changed on a document or a
    /// deadline; the id says which profile the change was made for.
    var onPermitExpiryChange: ((Date?, UUID) -> Void)?
    private var profileID: UUID?
    private var reminderSync: Task<Void, Never>?

    private let defaults: UserDefaults
    private var cancellables = Set<AnyCancellable>()
    /// Saved state for every country, so switching country and back keeps progress.
    private var storedDocuments: [String: ReadinessDocument] = [:]
    /// Whose data is in memory. At sign-in the profile changes a moment before the stores are told to reload.
    private var loadedScope = ""

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        reload()
        NotificationCenter.default.publisher(for: .accountScopeDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &cancellables)
    }

    func prepareDocuments(for profile: UserProfile?) {
        if loadedScope != AccountScopedStorage.currentAccountKey() { reload() }
        reminderCountry = profile?.country ?? .switzerland
        reminderPermitCode = profile?.permitType.rawValue ?? "S"
        reminderStatusCode = profile?.residenceStatusCode ?? "S"
        profileID = profile?.id
        let permitExpiry = profile.map { unifiedPermitExpiry(for: $0) }
        if let permitExpiry { reopenRenewal(from: storedDocuments[permitDocumentID]?.expiryDate, to: permitExpiry) }
        let required = Self.defaultDocuments(for: profile)
        documents = required.map { template in
            var merged = template
            if let saved = storedDocuments[template.id] {
                merged.isReady = saved.isReady
                merged.expiryDate = saved.expiryDate
            }
            if let permitExpiry, template.id == permitDocumentID { merged.expiryDate = permitExpiry }
            return merged
        }
        persistDocuments()
    }

    private var permitDocumentID: String {
        Self.scopedID(country: reminderCountry, swissLegacyID: "permit", key: "permit")
    }

    /// The profile's permit date. Up to version 2.5 the document kept its own copy, and the two could differ:
    /// once per document that copy is taken over, or, when both exist, the earlier date still ahead.
    /// Both then come from the old editors, so the person is asked to confirm the result.
    private func unifiedPermitExpiry(for profile: UserProfile) -> Date? {
        let id = permitDocumentID
        var unified = Set(defaults.stringArray(forKey: unifiedPermitKey) ?? [])
        guard !unified.contains(id) else { return profile.permitExpiryDate }
        unified.insert(id)
        defaults.set(unified.sorted(), forKey: unifiedPermitKey)

        guard let saved = storedDocuments[id]?.expiryDate else { return profile.permitExpiryDate }
        let result: Date
        if let own = profile.permitExpiryDate {
            guard UserProfile.comesFromOldEditor(own), !Calendar.current.isDate(own, inSameDayAs: saved) else { return own }
            let ahead = [own, saved].filter { $0 > Date() }
            result = ahead.min() ?? max(own, saved)
        } else {
            result = saved
        }
        if result != profile.permitExpiryDate { onPermitExpiryChange?(result, profile.id) }
        return result
    }

    /// The date kept for another country, so that switching there and back does not lose it.
    func savedPermitExpiry(in country: ResidenceCountry) -> Date? {
        storedDocuments[Self.scopedID(country: country, swissLegacyID: "permit", key: "permit")]?.expiryDate
    }

    func toggleDocument(_ id: String) {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[index].isReady.toggle()
        if documents[index].isReady { Celebration.fire() }
        persistDocuments()
    }

    func setExpiry(_ date: Date?, for id: String) {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        let day = date.map(UserProfile.chosenDate)
        if id == permitDocumentID { reopenRenewal(from: documents[index].expiryDate, to: day) }
        documents[index].expiryDate = day
        persistDocuments()
        if id == permitDocumentID, let profileID { onPermitExpiryChange?(day, profileID) }
    }

    /// A new card needs a renewal of its own: the step ticked for the former date comes back.
    private func reopenRenewal(from old: Date?, to new: Date?) {
        let id = Self.scopedID(country: reminderCountry, swissLegacyID: "permit.renewal", key: "permit.renewal")
        guard completedDeadlineIDs.contains(id), let old, let new, new > old,
              !Calendar.current.isDate(old, inSameDayAs: new) else { return }
        setDeadlineCompleted(id, completed: false)
    }

    func setDeadlineCompleted(_ id: String, completed: Bool) {
        if completed {
            if !completedDeadlineIDs.contains(id) { Celebration.fire() }
            completedDeadlineIDs.insert(id)
        } else {
            completedDeadlineIDs.remove(id)
        }
        defaults.set(Array(completedDeadlineIDs), forKey: completedKey)
    }

    static func firstWeekTaskID(from deadlineID: String) -> UUID? {
        guard deadlineID.hasPrefix("task.") else { return nil }
        return UUID(uuidString: String(deadlineID.dropFirst("task.".count)))
    }

    func deadlines(
        profile: UserProfile?,
        firstWeekTasks: [FirstWeekChecklistService.TaskItem],
        moments: [SwissMoment] = [],
        appointments: [Appointment] = []
    ) -> [LifeDeadline] {
        var result: [LifeDeadline] = []
        let calendar = Calendar.current
        let country = profile?.country ?? .switzerland
        let prefix = country.rawValue.lowercased()
        func countryID(_ swissLegacyID: String, _ key: String) -> String {
            Self.scopedID(country: country, swissLegacyID: swissLegacyID, key: key)
        }

        func add(
            id: String,
            title: String,
            detail: String,
            date: Date?,
            category: LifeDeadlineCategory,
            sourceTitle: String,
            sourceURL: String
        ) {
            guard let date else { return }
            result.append(
                LifeDeadline(
                    id: id,
                    title: title,
                    detail: detail,
                    dueDate: date,
                    category: category,
                    sourceTitle: sourceTitle,
                    sourceURL: URL(string: sourceURL),
                    isCompleted: completedDeadlineIDs.contains(id)
                )
            )
        }

        // Counted from the day of arrival; without that day there is nothing honest to count, and whoever
        // has lived here for a year has these first steps behind them.
        let recentArrival = profile?.isSettledResident == true ? nil : profile?.arrivalDate
        switch recentArrival.map({ (country, $0) }) {
        case nil:
            break
        case .some((.switzerland, let arrival)):
            add(id: countryID("registration.municipality", "registration"), title: "Реєстрація у громаді".localized, detail: "Перевір термін реєстрації у своєму кантоні та громаді.".localized, date: calendar.date(byAdding: .day, value: 14, to: arrival), category: .registration, sourceTitle: "ch.ch", sourceURL: "https://www.ch.ch/en/foreign-nationals-in-switzerland/entry-and-stay-in-switzerland/")
            add(id: countryID("insurance.health", "insurance"), title: "Оформити медичне страхування".localized, detail: "Базове страхування зазвичай потрібно оформити протягом трьох місяців після переїзду.".localized, date: calendar.date(byAdding: .month, value: 3, to: arrival), category: .insurance, sourceTitle: "life.source.foph".localized, sourceURL: "https://www.bag.admin.ch/bag/en/home/versicherungen/krankenversicherung.html")
        case .some((.germany, let arrival)):
            add(id: "\(prefix).registration", title: "Завершити Anmeldung".localized, detail: "Зареєструйте адресу у Bürgeramt/Meldebehörde; локальний порядок і запис різняться.".localized, date: calendar.date(byAdding: .day, value: 14, to: arrival), category: .registration, sourceTitle: "Germany4Ukraine", sourceURL: "https://www.germany4ukraine.de/EN/einreise-aufenthalt-und-rueckkehr/ukraine-aufenthaltserlaubnis/seite_node.html")
            add(id: "\(prefix).insurance.review", title: "Підтвердити медичне покриття".localized, detail: "Контрольна дата Sweezy, не законний строк. Отримайте підтвердження Krankenkasse/Jobcenter/Sozialamt.".localized, date: calendar.date(byAdding: .day, value: 7, to: arrival), category: .insurance, sourceTitle: "Germany4Ukraine", sourceURL: "https://www.germany4ukraine.de/EN/medizinische-versorgung/krankenversicherung-ukrainer/seite_node.html")
        case .some((.austria, let arrival)):
            add(id: "\(prefix).registration", title: "Подати Meldezettel".localized, detail: "Загальний строк реєстрації адреси — три дні після заселення.".localized, date: calendar.date(byAdding: .day, value: 3, to: arrival), category: .registration, sourceTitle: "oesterreich.gv.at", sourceURL: "https://eausweise.oesterreich.gv.at/en/themen/persoenliche_dokumente_und_bestaetigungen/an__abmeldung_des_wohnsitzes/Seite.1180200")
            add(id: "\(prefix).protection.review", title: "Перевірити реєстрацію тимчасового захисту".localized, detail: "Meldezettel і реєстрація переміщеної особи — окремі процедури.".localized, date: calendar.date(byAdding: .day, value: 7, to: arrival), category: .permit, sourceTitle: "BBU", sourceURL: "https://www.bbu.gv.at/ukraine-info-faq-ukrainian")
        }
        if let profile, let expiry = profile.permitExpiryDate,
           let step = PermitRenewalPlan(country: country, status: profile.residenceStatusCode, expiry: expiry).firstStep {
            add(
                id: countryID("permit.renewal", "permit.renewal"),
                title: step.title,
                detail: step.detail,
                date: calendar.date(byAdding: .day, value: -step.lead, to: expiry),
                category: .permit,
                sourceTitle: country == .switzerland ? "SEM" : (country == .germany ? "Germany4Ukraine" : "BBU"),
                sourceURL: DeadlineKind.permit.source(for: country)?.absoluteString ?? ""
            )
        }

        if country == .switzerland {
            let year = calendar.component(.year, from: Date())
            var taxComponents = DateComponents(year: year, month: 3, day: 31)
            var taxDate = calendar.date(from: taxComponents)
            if let date = taxDate, date < Date() {
                taxComponents.year = year + 1
                taxDate = calendar.date(from: taxComponents)
            }
            add(id: "tax.declaration.\(taxComponents.year ?? year)", title: "Перевірити податкову декларацію".localized, detail: "Кантональні строки різняться. Перевір особистий лист або портал кантону.".localized, date: taxDate, category: .tax, sourceTitle: "life.source.fta".localized, sourceURL: "https://www.estv.admin.ch/estv/en/home.html")
        }

        for task in firstWeekTasks {
            let deadlineID = "task.\(task.id.uuidString)"
            result.append(
                LifeDeadline(
                    id: deadlineID,
                    title: task.displayTitle,
                    detail: task.displayDetails ?? "Наступний крок персонального плану.".localized,
                    dueDate: task.dueDate,
                    category: .personal,
                    sourceTitle: "life.source.my_plan".localized,
                    sourceURL: nil,
                    isCompleted: task.isDone || completedDeadlineIDs.contains(deadlineID)
                )
            )
        }

        for moment in moments {
            add(
                id: "moment.\(moment.id)",
                title: moment.localizedTitle,
                detail: moment.localizedText.split(separator: "\n").first.map(String.init) ?? "",
                date: moment.endsAt,
                category: .personal,
                sourceTitle: "life.source.verified_moment".localized,
                sourceURL: country == .switzerland ? "https://www.ch.ch/en/" : (country == .germany ? "https://www.germany4ukraine.de/EN/home/home_node.html" : "https://www.oesterreich.gv.at/en/")
            )
        }

        for appointment in appointments where !appointment.isPast && appointment.status != .cancelled {
            result.append(
                LifeDeadline(
                    id: "appointment.\(appointment.id.uuidString)",
                    title: appointment.title,
                    detail: appointment.description ?? appointment.category.localizedName,
                    dueDate: appointment.dateTime,
                    category: .appointment,
                    sourceTitle: "Мої зустрічі".localized,
                    sourceURL: nil,
                    isCompleted: appointment.status == .completed
                )
            )
        }

        for deadline in personalDeadlines {
            add(
                id: "personal.\(deadline.id.uuidString)",
                title: deadline.title,
                detail: deadline.kind.hint,
                date: deadline.date,
                category: deadline.kind == .tax ? .tax : (deadline.kind == .other ? .personal : .document),
                sourceTitle: "deadline.my_dates".localized,
                sourceURL: deadline.kind.source(for: country)?.absoluteString ?? ""
            )
        }

        // With a profile, the permit already has its own "renew" line above.
        for document in documents where document.isReady && (profile == nil || document.id != permitDocumentID) {
            guard let expiry = document.expiryDate else { continue }
            add(
                id: "document.\(document.id)",
                title: "Оновити: %@".localized(with: document.displayTitle),
                detail: document.displayRequiredFor,
                date: calendar.date(byAdding: .day, value: -30, to: expiry),
                category: .document,
                sourceTitle: document.sourceTitle,
                sourceURL: document.sourceURLString
            )
        }

        // A country deadline and a personal-plan step can be the same thing ("Реєстрація у громаді");
        // keep the plan step, whose tick also moves the plan on Home.
        let normalize: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let planTitles = Set(result.filter { $0.id.hasPrefix("task.") }.map { normalize($0.title) })
        return result
            .filter { $0.id.hasPrefix("task.") || !planTitles.contains(normalize($0.title)) }
            .filter { !$0.isCompleted }
            .sorted { $0.dueDate < $1.dueDate }
    }

    func scheduleReminders(
        for deadlines: [LifeDeadline],
        using notificationService: any NotificationServiceProtocol
    ) async -> Int {
        if notificationService.authorizationStatus == .notDetermined {
            _ = await notificationService.requestPermission()
        }
        guard notificationService.isAuthorized else { return 0 }
        var count = 0
        // Document expiries and personal dates get their own reminders automatically.
        for deadline in deadlines.filter({ !$0.id.hasPrefix("document.") && !$0.id.hasPrefix("personal.") }).prefix(20) {
            let leadDays = deadline.urgency == .urgent ? 1 : 7
            guard let fireDate = Calendar.current.date(byAdding: .day, value: -leadDays, to: deadline.dueDate) else { continue }
            let didSchedule = await notificationService.scheduleReminder(
                id: "life.deadline.\(deadline.id)",
                title: deadline.title,
                body: deadline.detail,
                at: fireDate
            )
            if didSchedule { count += 1 }
        }
        return count
    }

    func makeDigest(deadlines: [LifeDeadline], appointments: [Appointment]) -> WeeklyDigestSnapshot {
        WeeklyDigestSnapshot(
            urgentDeadlines: deadlines.filter { $0.urgency == .overdue || $0.urgency == .urgent },
            nextActions: Array(deadlines.prefix(5)),
            missingDocuments: documents.filter { $0.status == .missing || $0.status == .expired },
            upcomingAppointments: appointments.filter { !$0.isPast }.prefix(5).map { $0 }
        )
    }

    func scheduleWeeklyDigest(
        _ digest: WeeklyDigestSnapshot,
        using notificationService: any NotificationServiceProtocol
    ) async -> Bool {
        if notificationService.authorizationStatus == .notDetermined {
            _ = await notificationService.requestPermission()
        }
        guard notificationService.isAuthorized else { return false }
        return await notificationService.scheduleWeeklyReminder(
            id: "life.weekly.digest",
            title: "Твій тиждень у Sweezy".localized,
            body: digest.summary,
            weekday: 2,
            hour: 9
        )
    }

    private var documentsKey: String { AccountScopedStorage.namespaced("life.documents.v1") }
    private var completedKey: String { AccountScopedStorage.namespaced("life.deadlines.completed.v1") }
    /// Documents whose permit date has moved into the profile.
    private var unifiedPermitKey: String { AccountScopedStorage.namespaced("life.permit.unified.v1") }
    private var personalKey: String { AccountScopedStorage.namespaced("life.deadlines.personal.v1") }

    private func reload() {
        loadedScope = AccountScopedStorage.currentAccountKey()
        if let data = defaults.data(forKey: documentsKey),
           let decoded = try? JSONDecoder().decode([ReadinessDocument].self, from: data) {
            documents = decoded
        } else {
            documents = []
        }
        storedDocuments = Dictionary(documents.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        completedDeadlineIDs = Set(defaults.stringArray(forKey: completedKey) ?? [])
        if let data = defaults.data(forKey: personalKey),
           let decoded = try? JSONDecoder().decode([PersonalDeadline].self, from: data) {
            personalDeadlines = decoded
        } else {
            personalDeadlines = []
        }
        scheduleReminderSync()
    }

    func persistPersonalDeadlines() {
        if let data = try? JSONEncoder().encode(personalDeadlines) {
            defaults.set(data, forKey: personalKey)
        }
        scheduleReminderSync()
    }

    /// Coalesces bursts of edits into one rebuild of the local reminders.
    func scheduleReminderSync() {
        reminderSync?.cancel()
        reminderSync = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.syncExpiryReminders()
        }
    }

    private func persistDocuments() {
        for document in documents { storedDocuments[document.id] = document }
        let all = storedDocuments.values.sorted { $0.id < $1.id }
        guard let data = try? JSONEncoder().encode(all) else { return }
        defaults.set(data, forKey: documentsKey)
        scheduleReminderSync()
    }

    /// Swiss IDs predate multi-country support and are already persisted on devices,
    /// so they stay unprefixed; other countries get a country prefix.
    static func scopedID(country: ResidenceCountry, swissLegacyID: String, key: String) -> String {
        country == .switzerland ? swissLegacyID : "\(country.rawValue.lowercased()).\(key)"
    }

    private static func defaultDocuments(for profile: UserProfile?) -> [ReadinessDocument] {
        let country = profile?.country ?? .switzerland
        func documentID(_ swissLegacyID: String, _ key: String) -> String {
            scopedID(country: country, swissLegacyID: swissLegacyID, key: key)
        }
        let source: (title: String, url: String)
        switch country {
        case .switzerland:
            source = ("ch.ch", "https://www.ch.ch/en/")
        case .germany:
            source = ("Germany4Ukraine", "https://www.germany4ukraine.de/EN/home/home_node.html")
        case .austria:
            source = ("oesterreich.gv.at / BBU", "https://www.bbu.gv.at/ukraine-info-faq-ukrainian")
        }
        var result: [ReadinessDocument] = [
            ReadinessDocument(id: documentID("passport", "passport"), title: "Паспорт".localized, category: .identity, requiredFor: "Ідентифікація, статус, банк".localized, sourceTitle: source.title, sourceURLString: source.url, isReady: false, expiryDate: nil),
            ReadinessDocument(id: documentID("permit", "permit"), title: "Документ про статус проживання".localized, category: .residence, requiredFor: "Проживання та працевлаштування".localized, sourceTitle: source.title, sourceURLString: source.url, isReady: false, expiryDate: profile?.permitExpiryDate),
            ReadinessDocument(id: documentID("insurance", "insurance"), title: "Підтвердження медичного страхування".localized, category: .health, requiredFor: "Медична допомога".localized, sourceTitle: source.title, sourceURLString: source.url, isReady: false, expiryDate: nil),
            ReadinessDocument(id: documentID("municipality", "registration"), title: country == .austria ? "Meldebestätigung" : (country == .germany ? "Meldebestätigung" : "Підтвердження реєстрації".localized), category: .residence, requiredFor: "Банк, житло, офіційні процедури".localized, sourceTitle: source.title, sourceURLString: source.url, isReady: false, expiryDate: nil),
            ReadinessDocument(id: documentID("employment", "employment"), title: "Трудовий договір".localized, category: .work, requiredFor: "Робота й житло".localized, sourceTitle: source.title, sourceURLString: source.url, isReady: false, expiryDate: nil),
            ReadinessDocument(id: documentID("rental", "rental"), title: "Договір оренди".localized, category: .housing, requiredFor: "Адреса та реєстрація".localized, sourceTitle: source.title, sourceURLString: source.url, isReady: false, expiryDate: nil)
        ]
        if profile?.hasChildren == true {
            result.append(ReadinessDocument(id: documentID("children.school", "children.school"), title: "Документи дитини для школи".localized, category: .family, requiredFor: "Запис до школи".localized, sourceTitle: source.title, sourceURLString: source.url, isReady: false, expiryDate: nil))
        }
        return result
    }
}
