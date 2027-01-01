import Foundation
import UserNotifications

/// Between 9 in the evening and 9 in the morning Sweezy keeps still. Only people who write and
/// appointments, whose time the user chose, get through.
enum QuietHours {
    static let start = 21
    static let end = 9

    /// The same moment, or the next morning when it falls into the night.
    static func awake(_ date: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: date)
        guard hour >= start || hour < end else { return date }
        let day = hour >= start ? calendar.date(byAdding: .day, value: 1, to: date) ?? date : date
        return calendar.date(bySettingHour: end, minute: 0, second: 0, of: day) ?? date
    }
}

/// "Your plan for the first weeks" may be muted on its own.
enum PlanReminderPreference {
    static let key = "planRemindersEnabled"

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

/// One reminder in the morning for everything the plan holds for that day.
struct PlanMorning: Equatable, Identifiable {
    static let prefix = "fw_"

    let date: Date
    let tasks: [FirstWeekChecklistService.TaskItem]

    /// The day is the identifier. However often the plan is made again, a morning has one reminder.
    var id: String {
        let day = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return Self.prefix + String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    var title: String { "plan.push.today".localized }
    var body: String { tasks.map(\.displayTitle).joined(separator: "\n") }

    static func all(for tasks: [FirstWeekChecklistService.TaskItem], now: Date = Date(), calendar: Calendar = .current) -> [PlanMorning] {
        Dictionary(grouping: tasks.filter { !$0.isDone }) { calendar.startOfDay(for: $0.dueDate) }
            .sorted { $0.key < $1.key }
            .compactMap { day, tasks in
                guard let morning = calendar.date(bySettingHour: QuietHours.end, minute: 0, second: 0, of: day), morning > now else { return nil }
                return PlanMorning(date: morning, tasks: tasks)
            }
    }
}

/// A reminder that waits in iOS, told apart by who put it there.
struct UpcomingReminder: Identifiable, Equatable {
    enum Kind { case plan, document, deadline, appointment, event, letters, digest, other }

    let id: String
    let title: String
    let body: String
    let date: Date
    let kind: Kind

    init(id: String, title: String, body: String, date: Date) {
        self.id = id
        self.title = title
        self.body = body
        self.date = date
        kind = Self.kind(of: id)
    }

    init?(_ request: UNNotificationRequest) {
        let next: Date?
        switch request.trigger {
        case let trigger as UNCalendarNotificationTrigger: next = trigger.nextTriggerDate()
        case let trigger as UNTimeIntervalNotificationTrigger: next = trigger.nextTriggerDate()
        default: next = nil
        }
        guard let next, !request.content.title.isEmpty else { return nil }
        self.init(id: request.identifier, title: request.content.title, body: request.content.body, date: next)
    }

    static func kind(of id: String) -> Kind {
        if id.hasPrefix(PlanMorning.prefix) { return .plan }
        if id.hasPrefix(LifeAdminService.reminderPrefix) { return .document }
        if id.hasPrefix("life.deadline.") || id.hasPrefix("moment.") { return .deadline }
        if id.hasPrefix("event.") { return .event }
        if id.hasPrefix("festive.letters.") { return .letters }
        if id == "life.weekly.digest" { return .digest }
        // "<appointment>_<seconds before>"
        if UUID(uuidString: String(id.prefix(36))) != nil { return .appointment }
        return .other
    }

    /// Soonest first. "Come back" reminders exist only while the app is closed and are no plan of the user.
    static func list(_ requests: [UNNotificationRequest]) -> [UpcomingReminder] {
        requests.filter { !$0.identifier.hasPrefix("reengage_") }
            .compactMap(UpcomingReminder.init)
            .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }
}

/// Reminders the user set by hand. iOS can only delete them, so switching everything off puts them
/// aside, and switching it on again brings back those that are still ahead.
enum PausedReminders {
    private static var key: String { AccountScopedStorage.namespaced("reminders.paused") }
    /// Everything else is made again from the plan, the documents and the appointments.
    private static let kept: [UpcomingReminder.Kind] = [.deadline, .event, .letters, .digest]

    private struct Saved: Codable {
        let id: String
        let title: String
        let body: String
        let info: [String: String]
        let when: DateComponents
        let repeats: Bool
    }

    static func save(_ requests: [UNNotificationRequest], defaults: UserDefaults = .standard) {
        let own = requests.compactMap { request -> Saved? in
            guard kept.contains(UpcomingReminder.kind(of: request.identifier)),
                  let trigger = request.trigger as? UNCalendarNotificationTrigger else { return nil }
            return Saved(id: request.identifier, title: request.content.title, body: request.content.body,
                         info: request.content.userInfo as? [String: String] ?? [:],
                         when: trigger.dateComponents, repeats: trigger.repeats)
        }
        guard !own.isEmpty, let data = try? JSONEncoder().encode(own) else { return }
        defaults.set(data, forKey: key)
    }

    static func take(defaults: UserDefaults = .standard) -> [UNNotificationRequest] {
        guard let data = defaults.data(forKey: key) else { return [] }
        defaults.removeObject(forKey: key)
        return ((try? JSONDecoder().decode([Saved].self, from: data)) ?? []).compactMap { saved in
            let content = UNMutableNotificationContent()
            content.title = saved.title
            content.body = saved.body
            content.sound = .default
            content.userInfo = saved.info
            let trigger = UNCalendarNotificationTrigger(dateMatching: saved.when, repeats: saved.repeats)
            guard trigger.nextTriggerDate() != nil else { return nil }
            return UNNotificationRequest(identifier: saved.id, content: content, trigger: trigger)
        }
    }
}
