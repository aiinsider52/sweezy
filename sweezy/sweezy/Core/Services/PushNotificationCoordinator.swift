import UIKit
import UserNotifications

enum NotificationPreference {
    static let enabledKey = "notificationsEnabled"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
}

enum PushTokenStore {
    static let key = "apns_device_token"
    static var token: String? {
        if let token = KeychainStore.get(key), !token.isEmpty { return token }
        guard let legacy = UserDefaults.standard.string(forKey: key), !legacy.isEmpty else { return nil }
        do {
            try KeychainStore.save(legacy, for: key)
            UserDefaults.standard.removeObject(forKey: key)
        } catch { return legacy }
        return legacy
    }

    static func forget() {
        KeychainStore.delete(key)
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// Tells the server that a phone no longer belongs to somebody who has left. Without internet, or with a token that
/// has run out, it stays on the list and is tried again, so the next person never sees who writes to the last one.
@MainActor
enum PushRelease {
    struct Entry: Codable, Equatable {
        let token: String
        var accessToken: String
        let refreshToken: String?
        let since: Date
    }

    enum Answer: Equatable {
        case done
        /// The access token has run out.
        case expired
        /// No connection, or the server has a bad moment.
        case later
    }

    private static let key = "push_release_pending"
    /// Longer than any sign-in lives, so nothing can be reached with it afterwards.
    private static let patience: TimeInterval = 90 * 86_400
    private static var running: Task<Void, Never>?

    static var pending: [Entry] {
        KeychainStore.get(key).flatMap { try? JSONDecoder().decode([Entry].self, from: Data($0.utf8)) } ?? []
    }

    /// Saved before anything is sent: the app may be closed the next second.
    static func remember(token: String?, accessToken: String?, refreshToken: String?) {
        guard let token, !token.isEmpty, let accessToken, !accessToken.isEmpty else { return }
        var list = pending
        list.removeAll { $0.token == token && $0.accessToken == accessToken }
        list.append(Entry(token: token, accessToken: accessToken, refreshToken: refreshToken, since: Date()))
        save(Array(list.suffix(5)))
    }

    /// The server has given this phone to whoever is signed in now. A late release must not take it away again.
    static func forget(token: String) {
        let list = pending
        guard list.contains(where: { $0.token == token }) else { return }
        save(list.filter { $0.token != token })
    }

    static func retry() async {
        if let running { return await running.value }
        guard !pending.isEmpty else { return }
        let task = Task {
            for entry in pending {
                let left = await release(entry, now: Date(), send: send, refresh: refresh)
                // Somebody may have signed in or out in the meantime.
                var list = pending
                guard let index = list.firstIndex(where: { $0.token == entry.token && $0.since == entry.since }) else { continue }
                if let left { list[index] = left } else { list.remove(at: index) }
                save(list)
            }
        }
        running = task
        await task.value
        running = nil
    }

    /// What is left to do for one entry; nil when it is settled or cannot be settled any more.
    static func release(
        _ entry: Entry,
        now: Date,
        send: (_ token: String, _ accessToken: String) async -> Answer,
        refresh: (_ refreshToken: String) async -> (answer: Answer, accessToken: String?)
    ) async -> Entry? {
        guard now.timeIntervalSince(entry.since) < patience else { return nil }
        switch await send(entry.token, entry.accessToken) {
        case .done: return nil
        case .later: return entry
        case .expired: break
        }
        guard let refreshToken = entry.refreshToken, !refreshToken.isEmpty else { return nil }
        let fresh = await refresh(refreshToken)
        guard let accessToken = fresh.accessToken else { return fresh.answer == .later ? entry : nil }
        var renewed = entry
        renewed.accessToken = accessToken
        return await send(entry.token, accessToken) == .later ? renewed : nil
    }

    private static func send(token: String, accessToken: String) async -> Answer {
        do {
            try await ChatAPI.unregisterPush(token: token, accessToken: accessToken)
            return .done
        } catch {
            return answer(to: error)
        }
    }

    private static func refresh(_ refreshToken: String) async -> (answer: Answer, accessToken: String?) {
        do {
            return (.done, try await APIClient.requestTokens(refreshToken: refreshToken).access_token)
        } catch {
            return (answer(to: error), nil)
        }
    }

    /// Anything but "sign in again" and "try later" is an answer that will not change.
    static func answer(to error: Error) -> Answer {
        let error = error as NSError
        guard ["API", "ChatAPI"].contains(error.domain) else { return .later }
        switch error.code {
        case 401: return .expired
        case 400..<500 where ![408, 425, 429].contains(error.code): return .done
        default: return .later
        }
    }

    private static func save(_ list: [Entry]) {
        guard !list.isEmpty, let data = try? JSONEncoder().encode(list), let text = String(data: data, encoding: .utf8) else {
            return KeychainStore.delete(key)
        }
        try? KeychainStore.save(text, for: key)
    }
}

final class SweezyAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        try? KeychainStore.save(token, for: PushTokenStore.key)
        UserDefaults.standard.removeObject(forKey: PushTokenStore.key)
        guard NotificationPreference.isEnabled else { return }
        Task { await Self.register(token) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        AppLogger.notification("Remote push registration failed: \(error.localizedDescription)", isError: true)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // Nobody is signed in: a push from the server was meant for whoever has left.
        if notification.request.trigger is UNPushNotificationTrigger, KeychainStore.get("access_token")?.isEmpty != false { return [] }
        return [.banner, .sound, .badge]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let request = response.notification.request
        guard let link = Self.deepLink(for: request.content.userInfo, reminder: request.identifier) else { return }
        await MainActor.run { DeepLinkService.shared.navigate(to: link) }
    }

    /// Where a tapped notification should land. Each push opens the thing it talks about, not Home; nil leaves the app
    /// where it was. `reminder` is the identifier of a notification the phone has set for itself.
    ///
    /// New pushes name their target with "target_type" and "target_id"; older ones only have a field of their own.
    static func deepLink(for info: [AnyHashable: Any], reminder: String = "") -> DeepLink? {
        func text(_ key: String) -> String? { (info[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        let target = text("target_type"), targetID = text("target_id")
        func find(_ key: String, _ kinds: String...) -> String? {
            if let id = text(key) { return id }
            guard let target, kinds.contains(target) else { return nil }
            return targetID
        }

        switch text("type") {
        case "chat_message", "friend_match":
            if let id = find("conversation_id", "chat", "conversation") { return .chat(id: id) }
            if text("type") == "chat_message" { return .chats }
        case "event_nearby":
            guard let id = find("event_id", "event") else { return .events }
            return .event(id: id)
        case "listing_follow", "listing_views", "price_drop":
            if let id = find("listing_id", "listing") { return .listing(id: id) }
        case "job_alert", "job_application_status":
            if let id = find("job_id", "job") { return .job(id: id) }
        case "job_application_new":
            return .jobEmployer
        case "business_booking_request", "business_booking_cancelled":
            return .business(section: "calendar", id: find("booking_id", "booking", "business_booking"))
        case "business_booking_status":
            return .bookings
        case "business_profile_review":
            return .business(section: nil)
        case "business_review":
            return .business(section: "reviews")
        case "business_club_request":
            return .business(section: "club")
        case "business_club_membership":
            if let id = find("club_user_id", "club", "business") { return .businessPage(id: id) }
        case "business_team_invite":
            // The list of teams is on that page.
            guard let id = find("business_user_id", "team", "workspace", "business") else { return .myListings }
            return .workspace(ownerID: id)
        case "moderation":
            return link(to: target, id: targetID) ?? moderationLink(kind: text("kind"))
        case "appointment_reminder":
            return .appointments
        case "deadline_reminder":
            return .deadlines
        case "weekly_digest":
            return .digest
        case "generic_reminder":
            return link(forReminder: reminder)
        default:
            break
        }
        return link(to: target, id: targetID)
    }

    /// By the target alone, for pushes this version does not know yet.
    private static func link(to target: String?, id: String?) -> DeepLink? {
        switch target {
        case "booking": return .bookings
        case "appointment": return .appointments
        case "deadline": return .deadlines
        case "events": return .events
        case "profile": return .profile
        case "job_employer": return .jobEmployer
        case "business_booking": return .business(section: "calendar", id: id)
        case "review", "business_review": return .business(section: "reviews")
        case "club_request": return .business(section: "club")
        default: break
        }
        guard let id, !id.isEmpty else { return nil }
        switch target {
        case "chat", "conversation": return .chat(id: id)
        case "listing": return .listing(id: id)
        case "event": return .event(id: id)
        case "job": return .job(id: id)
        case "business", "club": return .businessPage(id: id)
        case "team", "workspace": return .workspace(ownerID: id)
        case "guide": return .guide(id: id)
        case "checklist": return .checklist(id: id)
        case "place": return .place(id: id)
        default: return nil
        }
    }

    /// These pushes carry only the number of the case, so the nearest page is where the person can act on it.
    private static func moderationLink(kind: String?) -> DeepLink {
        switch kind {
        case "approve", "reject", "profile_approved", "profile_rejected": return .profile
        case "hide": return .myListings
        default: return .settings
        }
    }

    private static func link(forReminder id: String) -> DeepLink? {
        switch UpcomingReminder.kind(of: id) {
        // Dates that Sweezy has worked out are in the plan, those of the person's own papers in the deadlines.
        case .plan, .deadline: return .plan
        case .document: return .deadlines
        case .appointment: return .appointments
        case .event: return .event(id: String(id.dropFirst("event.".count)))
        case .letters: return .letters
        case .digest: return .digest
        case .other: return nil
        }
    }

    @MainActor
    static func registerForChatPush() async {
        guard NotificationPreference.isEnabled else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        var allowed = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        if settings.authorizationStatus == .notDetermined {
            allowed = (try? await center.requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        }
        guard allowed else { return }
        UIApplication.shared.registerForRemoteNotifications()
        if let token = PushTokenStore.token { await register(token) }
        // The language of the pushes and the quiet hours. Every return to the app comes by here.
        let context = [KeychainStore.get("user_id") ?? "", AppLanguage.current.rawValue, TimeZone.current.identifier]
        guard context != sentContext else { return }
        if await NotificationsAPI.syncDeviceContext() { sentContext = context }
    }

    /// What the server has already heard since the app was started. Emptied when the phone is taken off the list.
    @MainActor private static var registered: [String]?
    @MainActor private static var sentContext: [String]?

    /// The person before this one goes first: while the phone is still theirs, the server refuses anybody else.
    @MainActor
    private static func register(_ token: String) async {
        await PushRelease.retry()
        guard let userID = KeychainStore.get("user_id"), KeychainStore.get("access_token")?.isEmpty == false else { return }
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        guard registered != [token, userID] else { return }
        let accessToken = KeychainStore.get("access_token"), refreshToken = KeychainStore.get("refresh_token")
        let isRegistered = (try? await ChatAPI.registerPush(token: token, environment: environment)) != nil
        guard NotificationPreference.isEnabled, KeychainStore.get("user_id") == userID else {
            // Signed out or switched off in the meantime: the server may have heard of the release before this request.
            PushRelease.remember(token: token, accessToken: accessToken, refreshToken: refreshToken)
            await PushRelease.retry()
            return
        }
        guard isRegistered else { return }
        registered = [token, userID]
        PushRelease.forget(token: token)
    }

    @MainActor
    static func disableChatPush() async {
        registered = nil
        PushRelease.remember(token: PushTokenStore.token, accessToken: KeychainStore.get("access_token"), refreshToken: KeychainStore.get("refresh_token"))
        UIApplication.shared.unregisterForRemoteNotifications()
        await PushRelease.retry()
    }

    /// Somebody signs out or their session is over. iOS stops showing their pushes at once, whatever the server knows,
    /// and what is already on the lock screen goes too.
    @MainActor
    static func forgetPushes(accessToken: String?, refreshToken: String?) {
        registered = nil
        PushRelease.remember(token: PushTokenStore.token, accessToken: accessToken, refreshToken: refreshToken)
        PushTokenStore.forget()
        UIApplication.shared.unregisterForRemoteNotifications()
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.setBadgeCount(0)
        Task { await PushRelease.retry() }
    }
}
