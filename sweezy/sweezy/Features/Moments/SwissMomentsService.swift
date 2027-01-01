//
//  SwissMomentsService.swift
//  sweezy
//
//  Loads Swiss "moments" from the backend and orchestrates local reminders.
//

import Foundation
import SwiftUI

@MainActor
final class SwissMomentsService: ObservableObject {
    @Published private(set) var moments: [SwissMoment] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var lastError: String?

    private let scheduledKey = "moments.scheduled.v1"
    private let defaults = UserDefaults.standard

    /// The last answer of the server, on this phone. It follows from the profile, so it belongs to the account.
    private static func copyURL() -> URL { AccountScopedStorage.fileURL(named: "moments-\(APIClient.countryCode).json") }

    /// Without what is over by now.
    nonisolated static func stored(at url: URL, now: Date = Date()) -> [SwissMoment] {
        guard let data = try? Data(contentsOf: url), let moments = try? JSONDecoder().decode([SwissMoment].self, from: data) else { return [] }
        return moments.filter { $0.endsAt >= now }
    }

    nonisolated static func store(_ moments: [SwissMoment], at url: URL) {
        guard let data = try? JSONEncoder().encode(moments) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    func refresh(profile: UserProfile?, telemetry: TelemetryService? = nil) async {
        isLoading = true
        defer { isLoading = false }

        // The saved ones stand there at once, and stay when the server cannot be reached.
        let url = Self.copyURL()
        if moments.isEmpty { moments = Self.stored(at: url) }

        let canton = profile?.canton.rawValue
        let permit = profile?.permitType.rawValue
        let tenure = profile?.tenureMonths
        let hasChildren = profile?.hasChildren
        let events = profile?.lifeEvents.map { $0.rawValue } ?? []

        do {
            let result = try await APIClient.fetchMoments(
                canton: canton,
                permit: permit,
                tenureMonths: tenure,
                hasChildren: hasChildren,
                lifeEvents: events
            )
            self.moments = result.sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
                return lhs.endsAt < rhs.endsAt
            }
            self.lastError = nil
            Self.store(moments, at: url)
            telemetry?.retention(.momentSeen, source: "moments_service", message: nil, meta: [
                "count": String(result.count)
            ])
        } catch {
            self.lastError = "\(error)"
        }
    }

    /// With the year, or a date that comes every year would remind only once.
    nonisolated static func reminderID(for moment: SwissMoment, suffix: String) -> String {
        "moment.\(moment.key).\(Calendar.current.component(.year, from: moment.endsAt)).\(suffix)"
    }

    /// Schedules T-14 / T-3 reminders for the active moments, idempotent across calls.
    func scheduleReminders(using notifications: any NotificationServiceProtocol, telemetry: TelemetryService?) async {
        let already = Set(defaults.stringArray(forKey: scheduledKey) ?? [])
        var newlyScheduled: [String] = []

        let calendar = Calendar.current
        for moment in moments {
            for (offsetDays, suffix) in [(-14, "t14"), (-3, "t3")] {
                guard let triggerDate = calendar.date(byAdding: .day, value: offsetDays, to: moment.endsAt),
                      triggerDate > Date() else { continue }
                let id = Self.reminderID(for: moment, suffix: suffix)
                if already.contains(id) { continue }
                let title = moment.localizedTitle
                let body = String(format: "moments.deadline.in_days".localized, abs(offsetDays))
                let ok = await notifications.scheduleReminder(id: id, title: title, body: body, at: triggerDate)
                if ok {
                    newlyScheduled.append(id)
                    // Up to 2.5 the id had no year. That reminder may still be waiting for the same day.
                    notifications.cancelNotification(with: "moment.\(moment.key).\(suffix)")
                    EventBus.shared.emit(GamEvent(
                        type: .deadlineTracked,
                        metadata: [
                            "entityId": id,
                            "title": moment.localizedTitle,
                            "momentKey": moment.key
                        ]
                    ))
                    telemetry?.retention(.deadlineReminderScheduled, source: "moments_service", message: nil, meta: [
                        "key": moment.key,
                        "offset_days": String(offsetDays)
                    ])
                }
            }
        }

        if !newlyScheduled.isEmpty {
            let combined = Array(already.union(newlyScheduled))
            defaults.set(combined, forKey: scheduledKey)
        }
    }
}
