import Foundation
import Testing
import UserNotifications
@testable import sweezy

struct RemindersTests {
    private typealias Task = FirstWeekChecklistService.TaskItem
    private let calendar = Calendar.current

    private func day(_ offset: Int, hour: Int = 0) -> Date {
        let base = calendar.date(from: DateComponents(year: 2027, month: 3, day: 10))!
        return calendar.date(byAdding: .hour, value: hour, to: calendar.date(byAdding: .day, value: offset, to: base)!)!
    }

    private func task(_ title: String, due: Int, done: Bool = false) -> Task { Task(title: title, dueDate: day(due), isDone: done) }

    @Test func oneReminderPerMorningAndNeverAtNight() {
        let tasks = [task("SIM", due: 1), task("Bank", due: 3), task("Bus", due: 3), task("Kurs", due: 4), task("Fertig", due: 3, done: true)]
        let mornings = PlanMorning.all(for: tasks, now: day(1, hour: 12))
        #expect(mornings.map(\.date) == [day(3, hour: 9), day(4, hour: 9)], "this morning is over")
        #expect(mornings.map { $0.tasks.map(\.title) } == [["Bank", "Bus"], ["Kurs"]], "what is done is not mentioned")
        #expect(mornings.first?.body == "Bank\nBus")
    }

    /// A plan that is made again has new tasks. The same day must keep the same identifier, or reminders pile up.
    @Test func aNewPlanReplacesTheOldReminders() {
        let first = PlanMorning.all(for: [task("Bank", due: 3)], now: day(0))
        let second = PlanMorning.all(for: [task("Bank", due: 3)], now: day(0))
        #expect(first.map(\.id) == second.map(\.id))
        #expect(Set(first.map(\.id)).count == first.count)
        #expect(first.allSatisfy { UpcomingReminder.kind(of: $0.id) == .plan })
    }

    @MainActor
    @Test func leftoversOfOlderPlansAreCleared() async {
        let center = ReminderBox()
        center.pending = ["fw_\(UUID().uuidString)_d1", "fw_\(UUID().uuidString)_h2", "event.7", "life.expiry.permit.30"]
        let service = FirstWeekChecklistService()
        _ = await service.scheduleReminders(using: center)
        #expect(center.pending.contains("event.7") && center.pending.contains("life.expiry.permit.30"))
        #expect(!center.pending.contains { $0.hasSuffix("_d1") || $0.hasSuffix("_h2") })
    }

    @Test func nightMovesToTheMorning() {
        #expect(QuietHours.awake(day(1)) == day(1, hour: 9))
        #expect(QuietHours.awake(day(1, hour: 8)) == day(1, hour: 9))
        #expect(QuietHours.awake(day(1, hour: 9)) == day(1, hour: 9))
        #expect(QuietHours.awake(day(1, hour: 20)) == day(1, hour: 20))
        #expect(QuietHours.awake(day(1, hour: 22)) == day(2, hour: 9))
    }

    @Test func remindersAreToldApartAndSorted() {
        func request(_ id: String, _ date: Date) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.title = id
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        }
        let appointment = "\(UUID().uuidString)_3600"
        let list = UpcomingReminder.list([
            request("event.7", day(5, hour: 10)), request("reengage_7d", day(1, hour: 10)), request(appointment, day(2, hour: 10)),
            request("life.expiry.permit.30", day(3, hour: 9)), request("life.deadline.tax", day(4, hour: 9)), request("event.old", day(-900))
        ])
        #expect(list.map(\.id) == [appointment, "life.expiry.permit.30", "life.deadline.tax", "event.7"])
        #expect(list.map(\.kind) == [.appointment, .document, .deadline, .event])
    }

    /// Off and on again: what the user set by hand comes back, the rest is made anew elsewhere.
    @Test func pausedRemindersComeBackOnce() throws {
        let defaults = try #require(UserDefaults(suiteName: "RemindersTests"))
        defer { defaults.removePersistentDomain(forName: "RemindersTests") }
        func request(_ id: String, days: Double = 4) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.title = "Konzert"
            content.userInfo = ["type": "generic_reminder"]
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: Date().addingTimeInterval(86_400 * days))
            return UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        }
        PausedReminders.save([request("event.7"), request("event.over", days: -1), request("fw_2027-03-10"), request("life.expiry.permit.7")], defaults: defaults)
        let back = PausedReminders.take(defaults: defaults)
        #expect(back.map(\.identifier) == ["event.7"])
        #expect(back.first?.content.title == "Konzert")
        #expect(back.first?.content.userInfo as? [String: String] == ["type": "generic_reminder"])
        #expect(PausedReminders.take(defaults: defaults).isEmpty)
    }

    @Test func theNotificationPageHasTexts() {
        for language in AppLanguage.allCases {
            let bundle = LocalizationBundleProvider.bundle(for: language)
            for key in ["notify.on", "notify.off.title", "notify.blocked.button", "notify.empty.text", "notify.show_all", "notify.night.title",
                        "notify.privacy", "plan.push.today"] {
                #expect(bundle.localizedString(forKey: key, value: "?", table: nil) != "?", "\(language) \(key)")
            }
        }
    }
}

/// Holds identifiers the way iOS holds requests.
@MainActor
private final class ReminderBox: NotificationServiceProtocol {
    var pending: [String] = []
    var authorizationStatus: UNAuthorizationStatus = .authorized
    var isAuthorized = true

    func requestPermission() async -> Bool { true }
    func refreshAuthorizationStatus() async {}
    func scheduleAppointmentReminder(for appointment: Appointment) async -> Bool { true }
    func scheduleReminder(id: String, title: String, body: String, at date: Date) async -> Bool {
        pending.removeAll { $0 == id }
        pending.append(id)
        return true
    }
    func scheduleWeeklyReminder(id: String, title: String, body: String, weekday: Int, hour: Int) async -> Bool { true }
    func scheduleTrialEndReminder(endDate: Date) async -> Bool { true }
    func scheduleReengageReminder(afterDays days: Int) async -> Bool { true }
    func cancelNotification(with identifier: String) { pending.removeAll { $0 == identifier } }
    func cancelAppointmentNotifications(for appointmentId: UUID) {}
    func cancelAllNotifications() { pending = [] }
    func getPendingNotifications() async -> [UNNotificationRequest] {
        pending.map { UNNotificationRequest(identifier: $0, content: UNNotificationContent(), trigger: nil) }
    }
    func rescheduleAppointmentNotifications(for appointment: Appointment) async -> Bool { true }
}
