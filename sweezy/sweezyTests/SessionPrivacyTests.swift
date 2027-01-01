import Foundation
import Testing
@testable import sweezy

@MainActor
struct SessionPrivacyTests {
    // MARK: Pushes

    @Test func everyPushOpensWhatItTalksAbout() {
        let pushes: [([String: String], DeepLink?)] = [
            (["type": "chat_message", "conversation_id": "c1", "message_id": "m1"], .chat(id: "c1")),
            (["type": "chat_message"], .chats),
            (["type": "event_nearby", "event_id": "e1"], .event(id: "e1")),
            (["type": "listing_follow", "listing_id": "l1"], .listing(id: "l1")),
            (["type": "listing_views", "listing_id": "l1"], .listing(id: "l1")),
            (["type": "business_booking_status", "booking_id": "b1", "business_user_id": "u1", "status": "confirmed"], .bookings),
            (["type": "business_booking_request", "booking_id": "b1", "service_id": "s1"], .business(section: "calendar", id: "b1")),
            (["type": "business_booking_cancelled", "booking_id": "b1"], .business(section: "calendar", id: "b1")),
            (["type": "business_team_invite", "business_user_id": "u1", "role": "manager"], .workspace(ownerID: "u1")),
            (["type": "business_team_invite"], .myListings),
            (["type": "business_review", "business_user_id": "u1", "review_id": "r1"], .business(section: "reviews")),
            (["type": "business_club_request", "membership_id": "m1"], .business(section: "club")),
            (["type": "business_club_membership", "club_user_id": "u2"], .businessPage(id: "u2")),
            (["type": "business_profile_review", "business_user_id": "u1", "status": "approved"], .business(section: nil)),
            (["type": "moderation", "case_id": "9", "kind": "hide"], .myListings),
            (["type": "moderation", "case_id": "9", "kind": "profile_approved"], .profile),
            (["type": "moderation", "case_id": "9", "kind": "warn"], .settings),
            (["type": "appointment_reminder", "appointmentId": "a1"], .appointments),
            (["type": "weekly_digest"], .digest)
        ]
        for (info, link) in pushes { #expect(SweezyAppDelegate.deepLink(for: info) == link, "\(info)") }
        // Every cabinet page a push names has to exist, or the tap ends on the wrong tab.
        for section in ["reviews", "club"] { #expect(BusinessCabinetPage(rawValue: section) != nil) }
    }

    @Test func aTargetWorksWithoutTheOldFieldsAndForUnknownPushes() {
        func link(_ type: String, _ target: String, _ id: String?) -> DeepLink? {
            var info = ["type": type, "target_type": target]
            info["target_id"] = id
            return SweezyAppDelegate.deepLink(for: info)
        }
        #expect(link("chat_message", "chat", "c1") == .chat(id: "c1"))
        #expect(link("price_drop", "listing", "l1") == .listing(id: "l1"))
        #expect(link("job_alert", "job", "7") == .job(id: "7"))
        #expect(link("moderation", "listing", "l1") == .listing(id: "l1"))
        #expect(link("something_new", "event", "e1") == .event(id: "e1"))
        #expect(link("something_new", "appointment", nil) == .appointments)
        #expect(link("something_new", "listing", "") == nil)
        #expect(link("something_new", "something_else", "1") == nil)
        #expect(SweezyAppDelegate.deepLink(for: ["type": "price_drop", "listing_id": "old", "target_type": "listing", "target_id": "new"]) == .listing(id: "old"))
    }

    @Test func remindersOfThePhoneOpenTheirPage() {
        func link(_ id: String) -> DeepLink? { SweezyAppDelegate.deepLink(for: ["type": "generic_reminder"], reminder: id) }
        #expect(link("event.e1") == .event(id: "e1"))
        #expect(link("fw_2026-01-04") == .plan)
        #expect(link("life.deadline.tax") == .plan)
        #expect(link("\(LifeAdminService.reminderPrefix)permit") == .deadlines)
        #expect(link("festive.letters.1") == .letters)
        #expect(link("something") == nil)
    }

    // MARK: Signing out without internet

    private func entry(refresh: String? = "refresh", age: TimeInterval = 0) -> PushRelease.Entry {
        PushRelease.Entry(token: "phone", accessToken: "old", refreshToken: refresh, since: Date(timeIntervalSinceNow: -age))
    }

    @Test func aPhoneIsReleasedOnceTheServerAnswers() async {
        let noRefresh: (String) async -> (answer: PushRelease.Answer, accessToken: String?) = { _ in
            Issue.record("Nothing to refresh")
            return (.later, nil)
        }
        #expect(await PushRelease.release(entry(), now: Date(), send: { _, _ in .done }, refresh: noRefresh) == nil)
        let waiting = entry()
        #expect(await PushRelease.release(waiting, now: Date(), send: { _, _ in .later }, refresh: noRefresh) == waiting)
        #expect(await PushRelease.release(entry(age: 100 * 86_400), now: Date(), send: { _, _ in .later }, refresh: noRefresh) == nil)
        #expect(await PushRelease.release(entry(refresh: nil), now: Date(), send: { _, _ in .expired }, refresh: noRefresh) == nil)
    }

    @Test func aTokenThatRanOutIsRenewedOnce() async {
        let send: (String, String) async -> PushRelease.Answer = { _, access in access == "new" ? .done : .expired }
        #expect(await PushRelease.release(entry(), now: Date(), send: send, refresh: { _ in (.done, "new") }) == nil)
        #expect(await PushRelease.release(entry(), now: Date(), send: send, refresh: { _ in (.expired, nil) }) == nil)
        let waiting = entry()
        #expect(await PushRelease.release(waiting, now: Date(), send: send, refresh: { _ in (.later, nil) }) == waiting)
        let renewed = await PushRelease.release(entry(), now: Date(), send: { _, access in access == "new" ? .later : .expired }, refresh: { _ in (.done, "new") })
        #expect(renewed?.accessToken == "new")
    }

    @Test func onlyFinalAnswersEndTheWaiting() {
        func answer(_ code: Int) -> PushRelease.Answer { PushRelease.answer(to: NSError(domain: "ChatAPI", code: code)) }
        #expect(answer(401) == .expired)
        #expect(answer(404) == .done)
        for code in [0, 408, 429, 500, 503] { #expect(answer(code) == .later) }
        #expect(PushRelease.answer(to: URLError(.notConnectedToInternet)) == .later)
    }

    // MARK: Answers on the disk

    @Test func signedAnswersNeverReachTheSharedCache() {
        var request = URLRequest(url: URL(string: "https://example.com/chat")!)
        #expect(APIClient.session(for: request) === URLSession.shared)
        request.setValue("Bearer x", forHTTPHeaderField: "Authorization")
        let session = APIClient.session(for: request)
        guard ProcessInfo.processInfo.environment["UITESTS"] != "1" else { return }
        #expect(session !== URLSession.shared)
        #expect(session.configuration.urlCache == nil)
    }

    @Test func oldAnswersAreClearedOnce() throws {
        let suite = "cache-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cache = CountingCache()
        APIClient.forgetOldCachedAnswers(cache: cache, defaults: defaults)
        APIClient.forgetOldCachedAnswers(cache: cache, defaults: defaults)
        #expect(cache.cleared == 1)
    }

    // MARK: Chats after signing out

    @Test func signingOutRemovesTheChatsButNotUnsentWords() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = ChatCache(root: root)
        func message(_ id: String, _ state: ChatDeliveryState) -> ChatMessage {
            ChatMessage(id: id, conversationID: "c1", senderID: "me", clientMessageID: id, body: id, createdAt: Date(), deliveryState: state)
        }
        let all = ChatCache.Snapshot(messages: ["c1": [message("sent", .sent), message("waiting", .waiting)], "c2": [message("read", .read)]])
        for user in ["me", "other"] { #expect(await cache.save(all, userID: user, revision: 1)) }
        await cache.save(drafts: ["c1": "Hallo"], userID: "me", revision: 2)

        await cache.forget(userID: "me", keepingUnsent: true, revision: 3)
        #expect(await cache.load(userID: "me")?.messages.mapValues { $0.map(\.id) } == ["c1": ["waiting"]])
        #expect(await cache.loadDrafts(userID: "me") == ["c1": "Hallo"])

        await cache.forget(userID: "me", keepingUnsent: false, revision: 5)
        // This one was on its way before the person left.
        _ = await cache.save(all, userID: "me", revision: 4)
        #expect(await cache.load(userID: "me") == ChatCache.Snapshot())
        #expect(await cache.loadDrafts(userID: "me") == [:])
        #expect(await cache.load(userID: "other")?.messages.count == 2)
    }
}

private final class CountingCache: URLCache, @unchecked Sendable {
    private(set) var cleared = 0
    override func removeAllCachedResponses() { cleared += 1 }
}
