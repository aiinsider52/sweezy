import Foundation
import UserNotifications

/// What a date the user entered is about. Decides the icon, the wording ("expires" or just "due")
/// and where "how to renew" points.
enum DeadlineKind: String, Codable, CaseIterable, Identifiable {
    case permit, passport, insurance, tax, drivingLicense = "driving_license", other

    var id: String { rawValue }

    var title: String { "deadline.kind.\(rawValue)".localized }

    var hint: String { "deadline.hint.\(rawValue)".localized }

    var icon: String {
        switch self {
        case .permit: return "person.text.rectangle.fill"
        case .passport: return "book.closed.fill"
        case .insurance: return "cross.case.fill"
        case .tax: return "building.columns.fill"
        case .drivingLicense: return "car.fill"
        case .other: return "calendar"
        }
    }

    var swatch: JourneyCategorySwatch {
        switch self {
        case .permit: return JourneyCategoryPalette.lime
        case .passport: return JourneyCategoryPalette.sky
        case .insurance: return JourneyCategoryPalette.coral
        case .tax: return JourneyCategoryPalette.sand
        case .drivingLicense: return JourneyCategoryPalette.lilac
        case .other: return JourneyCategoryPalette.graphite
        }
    }

    /// Documents run out; a tax return or an appointment is simply due.
    var expires: Bool { self != .tax && self != .other }

    /// The readiness document that already holds this date, so the permit date lives in one place.
    var documentKey: String? {
        switch self {
        case .permit: return "permit"
        case .passport: return "passport"
        case .insurance: return "insurance"
        default: return nil
        }
    }

    func source(for country: ResidenceCountry) -> URL? {
        let raw: String
        switch (self, country) {
        case (.permit, .switzerland): raw = "https://www.sem.admin.ch/sem/en/home/themen/aufenthalt.html"
        case (.permit, .germany): raw = "https://www.germany4ukraine.de/EN/einreise-aufenthalt-und-rueckkehr/ukraine-aufenthaltserlaubnis/seite_node.html"
        case (.permit, .austria): raw = "https://www.bbu.gv.at/ukraine-info-faq-ukrainian"
        case (.passport, _): raw = "https://passport.mfa.gov.ua/en"
        case (.insurance, .switzerland): raw = "https://www.bag.admin.ch/bag/en/home/versicherungen/krankenversicherung.html"
        case (.insurance, .germany): raw = "https://www.germany4ukraine.de/EN/medizinische-versorgung/krankenversicherung-ukrainer/seite_node.html"
        case (.insurance, .austria): raw = "https://www.gesundheitskasse.at"
        case (.tax, .switzerland): raw = "https://www.ch.ch/en/taxes-and-finances/tax-returns/"
        case (.tax, .germany): raw = "https://www.elster.de/eportal/start"
        case (.tax, .austria): raw = "https://www.oesterreich.gv.at/en/themen/steuern_und_finanzen.html"
        case (.drivingLicense, .switzerland): raw = "https://www.ch.ch/en/vehicles-and-traffic/driving-licence/"
        case (.drivingLicense, .germany): raw = "https://www.germany4ukraine.de/EN/home/home_node.html"
        case (.drivingLicense, .austria): raw = "https://www.oesterreich.gv.at/en/themen/mobilitaet/fuehrerschein.html"
        case (.other, _): return nil
        }
        return URL(string: raw)
    }
}

/// A date the user added by hand: their tax deadline, licence exchange, anything with a date.
struct PersonalDeadline: Codable, Identifiable, Hashable {
    let id: UUID
    var kind: DeadlineKind
    var customTitle: String?
    var date: Date

    var title: String {
        let custom = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? kind.title : custom
    }
}

/// One row on "My deadlines": a document expiry or a personal date.
struct ExpiryItem: Identifiable, Hashable {
    enum Origin: Hashable { case document(String), personal(UUID) }

    let origin: Origin
    let kind: DeadlineKind
    let title: String
    let date: Date

    var id: String {
        switch origin {
        case .document(let id): return "document.\(id)"
        case .personal(let id): return "personal.\(id.uuidString)"
        }
    }

    var daysLeft: Int {
        Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: date)).day ?? 0
    }

    var countdown: String {
        switch daysLeft {
        case ..<0: return "deadline.countdown.past".localized
        case 0: return "deadline.countdown.today".localized
        case 1: return "deadline.countdown.tomorrow".localized
        default: return "deadline.countdown.days".localized(with: "\(daysLeft)")
        }
    }
}

enum DeadlineReminderPreference {
    static let key = "deadlineRemindersEnabled"

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

extension LifeAdminService {
    nonisolated static let reminderPrefix = "life.expiry."
    /// iOS keeps at most 64 pending local notifications for the whole app; leave room for the rest.
    static let maxRemindedItems = 12

    /// Document expiries and personal dates, soonest first.
    var expiryItems: [ExpiryItem] {
        let country = reminderCountry
        let documentsWithDates: [ExpiryItem] = documents.compactMap { document in
            guard let expiry = document.expiryDate else { return nil }
            let kind = DeadlineKind.allCases.first { $0.documentKey.map(document.id.hasSuffix) ?? false } ?? .other
            let title = kind == .permit && country == .switzerland
                ? "deadline.permit_title".localized(with: reminderPermitCode)
                : document.displayTitle
            return ExpiryItem(origin: .document(document.id), kind: kind, title: title, date: expiry)
        }
        let personal = personalDeadlines.map {
            ExpiryItem(origin: .personal($0.id), kind: $0.kind, title: $0.title, date: $0.date)
        }
        return (documentsWithDates + personal).sorted { $0.date < $1.date }
    }

    /// Stores the date where it belongs: on the matching readiness document, or as a personal date.
    func saveDeadline(kind: DeadlineKind, title: String?, date: Date, editing item: ExpiryItem? = nil) {
        if item == nil { Celebration.fire() }
        if case .personal(let id)? = item?.origin, kind.documentKey != nil {
            removePersonalDeadline(id)
        }
        if let key = kind.documentKey, let document = documents.first(where: { $0.id.hasSuffix(key) }) {
            if case .document(let oldID)? = item?.origin, oldID != document.id { setExpiry(nil, for: oldID) }
            setExpiry(date, for: document.id)
            if !document.isReady { toggleDocument(document.id) }
            return
        }
        if case .document(let oldID)? = item?.origin { setExpiry(nil, for: oldID) }
        if case .personal(let id)? = item?.origin, let index = personalDeadlines.firstIndex(where: { $0.id == id }) {
            personalDeadlines[index].kind = kind
            personalDeadlines[index].customTitle = title
            personalDeadlines[index].date = date
        } else {
            personalDeadlines.append(PersonalDeadline(id: UUID(), kind: kind, customTitle: title, date: date))
        }
        persistPersonalDeadlines()
    }

    func removeDeadline(_ item: ExpiryItem) {
        switch item.origin {
        case .document(let id): setExpiry(nil, for: id)
        case .personal(let id): removePersonalDeadline(id)
        }
    }

    private func removePersonalDeadline(_ id: UUID) {
        personalDeadlines.removeAll { $0.id == id }
        persistPersonalDeadlines()
    }

    /// Which reminders a date gets. A permit follows the rules of its country and status, a passport needs
    /// months, everything else is reminded 30, 7 and 1 day before.
    func reminders(for item: ExpiryItem) -> [DeadlineReminder] {
        switch item.kind {
        case .permit:
            return permitPlan(expiry: item.date).reminders(for: item)
        case .passport:
            return DeadlineReminder.plain(item, leads: [90, 30, 7])
        case .insurance, .tax, .drivingLicense, .other:
            return DeadlineReminder.plain(item, leads: [30, 7, 1])
        }
    }

    /// The tip next to a date, the same words its reminder uses.
    func hint(for kind: DeadlineKind, date: Date) -> String {
        kind == .permit ? permitPlan(expiry: date).hint : kind.hint
    }

    private func permitPlan(expiry: Date) -> PermitRenewalPlan {
        PermitRenewalPlan(country: reminderCountry, status: reminderStatusCode, expiry: expiry)
    }

    /// Rebuilds the reminders from scratch, so edits and deletions never leave a stale alert.
    func syncExpiryReminders() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(Self.reminderPrefix) }
        )
        let settings = await center.notificationSettings()
        let authorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        guard authorized, NotificationPreference.isEnabled, DeadlineReminderPreference.isEnabled else { return }

        let now = Date()
        let calendar = Calendar.current
        for item in expiryItems.filter({ $0.date > now }).prefix(Self.maxRemindedItems) {
            for reminder in reminders(for: item) {
                // A newer rebuild has started; what this one still holds may be edited or deleted by now.
                guard !Task.isCancelled else { return }
                guard let day = calendar.date(byAdding: .day, value: -reminder.lead, to: calendar.startOfDay(for: item.date)),
                      let fire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day),
                      fire > now else { continue }
                let content = UNMutableNotificationContent()
                content.title = reminder.title
                content.body = reminder.body
                content.sound = .default
                content.userInfo = ["type": "deadline_reminder", "deadline_id": item.id]
                let trigger = UNCalendarNotificationTrigger(
                    dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire),
                    repeats: false
                )
                let request = UNNotificationRequest(identifier: "\(Self.reminderPrefix)\(item.id).\(reminder.lead)", content: content, trigger: trigger)
                try? await center.add(request)
            }
        }
    }

    static func reminderTitle(for item: ExpiryItem, lead: Int) -> String {
        switch (item.kind.expires, lead) {
        case (true, 1): return "deadline.push.expires_tomorrow".localized(with: item.title)
        case (true, _): return "deadline.push.expires_in".localized(with: "\(lead)", item.title)
        case (false, 1): return "deadline.push.due_tomorrow".localized(with: item.title)
        case (false, _): return "deadline.push.due_in".localized(with: "\(lead)", item.title)
        }
    }
}

/// One local notification about a date: how many days before it comes, and what it says.
struct DeadlineReminder: Equatable {
    let lead: Int
    let title: String
    let body: String

    @MainActor
    static func plain(_ item: ExpiryItem, leads: [Int], body: String? = nil) -> [DeadlineReminder] {
        leads.map {
            DeadlineReminder(lead: $0, title: LifeAdminService.reminderTitle(for: item, lead: $0), body: body ?? item.kind.hint)
        }
    }
}

/// What the end date on a residence card means for its holder. Checked on 31 December 2026:
/// - Switzerland: a renewal is filed at the earliest 3 months and at the latest 14 days before the end
///   (SEM, questions and answers on status S; Art. 59 VZAE for the other permits).
/// - Austria: people displaced from Ukraine may stay until 4 March 2028 whatever the card says, and new cards
///   come by post without an application (BBU, integration.at).
/// - Germany: protection under section 24 runs to 4 March 2028, while the rule in force keeps cards valid until
///   4 March 2027; a longer one was before the Bundesrat (germany4ukraine.de). So the text names no date for the card.
struct PermitRenewalPlan: Equatable {
    enum Rule: Equatable { case swiss, austrianProtection, germanProtection, general }

    let rule: Rule
    let expiry: Date

    static let protectionEnd = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2028, month: 3, day: 4).date ?? .distantFuture

    init(country: ResidenceCountry, status: String, expiry: Date) {
        self.expiry = expiry
        switch (country, status) {
        case (.switzerland, "S"), (.switzerland, "B"), (.switzerland, "L"): rule = .swiss
        case (.austria, "displaced_person") where expiry < Self.protectionEnd: rule = .austrianProtection
        case (.germany, "temporary_protection_24") where expiry < Self.protectionEnd: rule = .germanProtection
        default: rule = .general
        }
    }

    var leads: [Int] {
        switch rule {
        case .swiss: return [90, 45, 21]
        case .austrianProtection: return [30]
        case .germanProtection: return [60, 14]
        case .general: return [90, 45, 14]
        }
    }

    var hint: String {
        switch rule {
        case .swiss: return "deadline.permit.swiss".localized(with: Self.text(for: lastFilingDay))
        case .austrianProtection: return "deadline.permit.austria".localized
        case .germanProtection: return "deadline.permit.germany".localized
        case .general: return "deadline.hint.permit".localized
        }
    }

    /// The line in My plan that says when to start. Nobody has to apply for anything under Austrian protection.
    var firstStep: (lead: Int, title: String, detail: String)? {
        switch rule {
        case .austrianProtection: return nil
        case .germanProtection: return (60, "deadline.permit.germany.step".localized, hint)
        case .swiss: return (90, "Почати продовження дозволу".localized, hint)
        case .general: return (90, "Почати продовження дозволу".localized, "Підготуйте пакет завчасно. Точний порядок залежить від країни та органу.".localized)
        }
    }

    var lastFilingDay: Date { Calendar.current.date(byAdding: .day, value: -14, to: expiry) ?? expiry }

    @MainActor
    func reminders(for item: ExpiryItem) -> [DeadlineReminder] {
        guard rule == .austrianProtection else { return DeadlineReminder.plain(item, leads: leads, body: hint) }
        return leads.map { DeadlineReminder(lead: $0, title: "deadline.permit.austria.title".localized, body: hint) }
    }

    private static func text(for date: Date) -> String {
        date.formatted(.dateTime.day().month(.wide).year().locale(AppLanguage.current.locale))
    }
}
