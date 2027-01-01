//
//  NotificationService.swift
//  sweezy
//
//  Created by Vladyslav Katash on 14.10.2025.
//

import Foundation
import UserNotifications
import Combine

/// Protocol for notification services
@MainActor
protocol NotificationServiceProtocol: ObservableObject {
    var authorizationStatus: UNAuthorizationStatus { get }
    var isAuthorized: Bool { get }
    
    func requestPermission() async -> Bool
    func refreshAuthorizationStatus() async
    func scheduleAppointmentReminder(for appointment: Appointment) async -> Bool
    func scheduleReminder(id: String, title: String, body: String, at date: Date) async -> Bool
    func scheduleWeeklyReminder(id: String, title: String, body: String, weekday: Int, hour: Int) async -> Bool
    func scheduleTrialEndReminder(endDate: Date) async -> Bool
    func scheduleReengageReminder(afterDays days: Int) async -> Bool
    func cancelNotification(with identifier: String)
    func cancelAppointmentNotifications(for appointmentId: UUID)
    func cancelAllNotifications()
    func getPendingNotifications() async -> [UNNotificationRequest]
    func rescheduleAppointmentNotifications(for appointment: Appointment) async -> Bool
}

/// Notification service implementation
@MainActor
class NotificationService: NotificationServiceProtocol {
    @Published var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published var isAuthorized: Bool = false
    
    private let notificationCenter = UNUserNotificationCenter.current()
    
    init() {
        Task {
            await updateAuthorizationStatus()
        }
    }
    
    func scheduleReminder(id: String, title: String, body: String, at date: Date) async -> Bool {
        guard NotificationPreference.isEnabled && isAuthorized else { return false }
        // Skip past
        guard date > Date() else { return false }
        let date = QuietHours.awake(date)
        
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["type": "generic_reminder"]
        
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        do {
            try await notificationCenter.add(request)
            return true
        } catch {
            AppLogger.notification("Failed to schedule generic reminder: \(error)", isError: true)
            return false
        }
    }

    func scheduleWeeklyReminder(id: String, title: String, body: String, weekday: Int, hour: Int) async -> Bool {
        guard NotificationPreference.isEnabled && isAuthorized else { return false }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["type": "weekly_digest"]

        var components = DateComponents()
        components.weekday = min(max(weekday, 1), 7)
        components.hour = min(max(hour, 0), 23)
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        do {
            try await notificationCenter.add(request)
            return true
        } catch {
            AppLogger.notification("Failed to schedule weekly reminder: \(error)", isError: true)
            return false
        }
    }
    
    func scheduleTrialEndReminder(endDate: Date) async -> Bool {
        // Disabled: no active subscriptions in this build.
        guard NotificationPreference.isEnabled && isAuthorized else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Нагадування від Sweezy".localized
        content.body = "Відкрийте застосунок, щоб перевірити останні оновлення".localized
        content.sound = .default
        content.categoryIdentifier = "TRIAL_REMINDER"
        content.userInfo = ["type": "trial_end"]
        
        // Fire 24 hours before trial end (if in the future)
        let fireDate = endDate.addingTimeInterval(-24*60*60)
        guard fireDate > Date() else { return false }
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let request = UNNotificationRequest(identifier: "trial_end_\(Int(endDate.timeIntervalSince1970))", content: content, trigger: trigger)
        do {
            try await notificationCenter.add(request)
            return true
        } catch {
            AppLogger.notification("Failed to schedule trial end reminder: \(error)", isError: true)
            return false
        }
    }
    
    func scheduleReengageReminder(afterDays days: Int) async -> Bool {
        guard NotificationPreference.isEnabled && isAuthorized else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Повернімося до інтеграції".localized
        content.body = "Нові кроки та поради вже чекають на вас".localized
        content.sound = .default
        content.categoryIdentifier = "REENGAGE"
        content.userInfo = ["type": "reengage"]
        
        let date = QuietHours.awake(Date().addingTimeInterval(max(1, Double(days * 24 * 3600))))
        let trigger = UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date), repeats: false
        )
        let request = UNNotificationRequest(identifier: "reengage_\(days)d", content: content, trigger: trigger)
        do {
            try await notificationCenter.add(request)
            return true
        } catch {
            AppLogger.notification("Failed to schedule reengage reminder: \(error)", isError: true)
            return false
        }
    }
    
    func requestPermission() async -> Bool {
        do {
            let granted = try await notificationCenter.requestAuthorization(options: [.alert, .badge, .sound])
            await updateAuthorizationStatus()
            NotificationPreference.isEnabled = granted
            return granted
        } catch {
            AppLogger.notification("Permission request failed: \(error)", isError: true)
            return false
        }
    }
    
    func scheduleAppointmentReminder(for appointment: Appointment) async -> Bool {
        guard NotificationPreference.isEnabled && isAuthorized else {
            AppLogger.notification("Not authorized")
            return false
        }
        
        guard appointment.reminderSettings.isEnabled else {
            AppLogger.notification("Reminders disabled for appointment")
            return false
        }
        
        var success = true
        
        for (identifier, triggerDate) in Self.upcomingReminders(of: appointment) {
            let content = UNMutableNotificationContent()
            content.title = appointment.reminderSettings.notificationTitle ?? "notifications.appointment_reminder".localized
            content.body = appointment.reminderSettings.notificationBody ?? appointment.title
            content.sound = .default
            content.badge = 1
            
            // Add custom data
            content.userInfo = [
                "appointmentId": appointment.id.uuidString,
                "type": "appointment_reminder"
            ]
            
            // Create trigger
            let calendar = Calendar.current
            let dateComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: triggerDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: dateComponents, repeats: false)
            
            // Create request
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
            
            do {
                try await notificationCenter.add(request)
                AppLogger.notification("Scheduled notification for appointment: \(appointment.title) at \(triggerDate)")
            } catch {
                AppLogger.notification("Failed to schedule notification: \(error)", isError: true)
                success = false
            }
        }
        
        return success
    }
    
    func cancelNotification(with identifier: String) {
        notificationCenter.removePendingNotificationRequests(withIdentifiers: [identifier])
        AppLogger.notification("Cancelled notification with identifier: \(identifier)")
    }
    
    func cancelAllNotifications() {
        notificationCenter.removeAllPendingNotificationRequests()
        notificationCenter.removeAllDeliveredNotifications()
        AppLogger.notification("Cancelled all pending notifications")
    }
    
    func getPendingNotifications() async -> [UNNotificationRequest] {
        return await notificationCenter.pendingNotificationRequests()
    }
    
    // MARK: - Appointment-specific methods
    
    func cancelAppointmentNotifications(for appointmentId: UUID) {
        Task { await removeReminders(of: appointmentId, keeping: []) }
    }
    
    /// A reminder that is set again replaces the old one, so only the others are removed. iOS removes
    /// in its own time, and removing all of them could take the new ones too.
    func rescheduleAppointmentNotifications(for appointment: Appointment) async -> Bool {
        let canSchedule = NotificationPreference.isEnabled && isAuthorized
        let new = canSchedule ? Self.upcomingReminders(of: appointment).map(\.id) : []
        await removeReminders(of: appointment.id, keeping: new)
        return await scheduleAppointmentReminder(for: appointment)
    }

    private func removeReminders(of appointmentId: UUID, keeping new: [String]) async {
        let pending = await getPendingNotifications().map(\.identifier)
        let outdated = Self.outdatedReminders(in: pending, of: appointmentId, keeping: new)
        notificationCenter.removePendingNotificationRequests(withIdentifiers: outdated)
        AppLogger.notification("Cancelled \(outdated.count) notifications for appointment: \(appointmentId)")
    }

    /// Identifier and time of every reminder that is still ahead.
    nonisolated static func upcomingReminders(of appointment: Appointment, now: Date = Date()) -> [(id: String, date: Date)] {
        guard appointment.reminderSettings.isEnabled else { return [] }
        return appointment.reminderSettings.reminderTimes
            .map { (id: "\(appointment.id.uuidString)_\(Int($0))", date: appointment.dateTime.addingTimeInterval(-$0)) }
            .filter { $0.date > now }
    }

    nonisolated static func outdatedReminders(in pending: [String], of appointmentId: UUID, keeping new: [String]) -> [String] {
        pending.filter { $0.hasPrefix(appointmentId.uuidString) && !new.contains($0) }
    }
    
    // MARK: - Content update notifications
    
    func scheduleContentUpdateNotification(title: String, body: String, delay: TimeInterval = 0) async -> Bool {
        guard NotificationPreference.isEnabled && isAuthorized else { return false }
        
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["type": "content_update"]
        
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(delay, 1), repeats: false)
        let identifier = "content_update_\(Date().timeIntervalSince1970)"
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        
        do {
            try await notificationCenter.add(request)
            return true
        } catch {
            AppLogger.notification("Failed to schedule content update notification: \(error)", isError: true)
            return false
        }
    }
    
    // MARK: - Private methods
    
    func refreshAuthorizationStatus() async {
        await updateAuthorizationStatus()
    }

    private func updateAuthorizationStatus() async {
        let settings = await notificationCenter.notificationSettings()
        authorizationStatus = settings.authorizationStatus
        isAuthorized = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral
    }
}

// MARK: - Notification Categories and Actions

extension NotificationService {
    /// Setup notification categories with actions
    func setupNotificationCategories() {
        // Appointment reminder category
        let viewAction = UNNotificationAction(
            identifier: "VIEW_APPOINTMENT",
            title: "View",
            options: [.foreground]
        )
        
        let snoozeAction = UNNotificationAction(
            identifier: "SNOOZE_REMINDER",
            title: "Remind in 10 min",
            options: []
        )
        
        let appointmentCategory = UNNotificationCategory(
            identifier: "APPOINTMENT_REMINDER",
            actions: [viewAction, snoozeAction],
            intentIdentifiers: [],
            options: []
        )
        
        // Content update category
        let openAction = UNNotificationAction(
            identifier: "OPEN_CONTENT",
            title: "notifications.action.view_updates".localized,
            options: [.foreground]
        )
        
        let contentCategory = UNNotificationCategory(
            identifier: "CONTENT_UPDATE",
            actions: [openAction],
            intentIdentifiers: [],
            options: []
        )
        
        // Trial reminder category
        let upgradeAction = UNNotificationAction(
            identifier: "OPEN_PAYWALL",
            title: "notifications.action.open".localized,
            options: [.foreground]
        )
        let trialCategory = UNNotificationCategory(
            identifier: "TRIAL_REMINDER",
            actions: [upgradeAction],
            intentIdentifiers: [],
            options: []
        )
        
        // Re-engage category
        let reengageOpen = UNNotificationAction(
            identifier: "OPEN_HOME",
            title: "notifications.action.open".localized,
            options: [.foreground]
        )
        let reengageCategory = UNNotificationCategory(
            identifier: "REENGAGE",
            actions: [reengageOpen],
            intentIdentifiers: [],
            options: []
        )
        
        notificationCenter.setNotificationCategories([appointmentCategory, contentCategory, trialCategory, reengageCategory])
    }
}

// MARK: - Notification Utilities

extension NotificationService {
    /// Format reminder time for display
    static func formatReminderTime(_ timeInterval: TimeInterval) -> String {
        let minutes = Int(timeInterval) / 60
        let hours = minutes / 60
        let days = hours / 24
        
        if days > 0 {
            return days == 1 ? "1 day before" : "\(days) days before"
        } else if hours > 0 {
            return hours == 1 ? "1 hour before" : "\(hours) hours before"
        } else {
            return minutes == 1 ? "1 minute before" : "\(minutes) minutes before"
        }
    }
    
    /// Get available reminder time options
    static var reminderTimeOptions: [(String, TimeInterval)] {
        [
            ("5 minutes before", 300),
            ("15 minutes before", 900),
            ("30 minutes before", 1800),
            ("1 hour before", 3600),
            ("2 hours before", 7200),
            ("1 day before", 86400),
            ("2 days before", 172800),
            ("1 week before", 604800)
        ]
    }
}
