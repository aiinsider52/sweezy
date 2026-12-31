//
//  SessionManager.swift
//  sweezy
//
//  Guest mode + authentication state tracking.
//  This is used to comply with App Store Guideline 5.1.1:
//  - The app must be usable for general (non-account) content without sign-in.
//  - Only account-based features (saving, personalization, subscriptions/IAP) are gated.
//

import Foundation
import Combine
import os

extension Notification.Name {
    static let accountScopeDidChange = Notification.Name("account.scope.didChange")
    static let authenticationDidExpire = Notification.Name("authentication.didExpire")
}

enum AccountScopedStorage {
    private static let defaults = UserDefaults.standard

    /// A file in Application Support that belongs to the signed-in account (or the guest), so the
    /// next person who signs in on this phone does not see it. A legacy unscoped file with the same
    /// name is adopted by whoever is signed in when it is first read.
    static func fileURL(named name: String) -> URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let scoped = folder.appendingPathComponent("acct-\(currentAccountKey())-\(name)")
        let legacy = folder.appendingPathComponent(name)
        let manager = FileManager.default
        if !manager.fileExists(atPath: scoped.path), manager.fileExists(atPath: legacy.path) {
            try? manager.moveItem(at: legacy, to: scoped)
        }
        return scoped
    }

    private static let knownKey = OSAllocatedUnfairLock<(revision: Int, key: String)?>(initialState: nil)

    /// Lists ask for this once per row, so it is worked out once per sign-in or sign-out.
    static func currentAccountKey() -> String {
        let revision = KeychainStore.revision
        if let known = knownKey.withLock({ $0 }), known.revision == revision { return known.key }
        let answers = ["access_token", "user_id", "user_email"].map { KeychainStore.lookup($0) }
        let key = accountKey(token: answers[0].value, userID: answers[1].value, email: answers[2].value)
        if answers.allSatisfy(\.isFinal) { knownKey.withLock { $0 = (revision, key) } }
        return key
    }

    private static func accountKey(token: String?, userID: String?, email: String?) -> String {
        let isRegistered = token?.isEmpty == false
        let backendID = (userID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let email = (email ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        guard isRegistered else { return "guest" }
        let identity = backendID.isEmpty ? email : backendID
        guard !identity.isEmpty else { return "guest" }

        let sanitized = identity.map { char -> Character in
            if char.isLetter || char.isNumber { return char }
            return "_"
        }
        return String(sanitized)
    }

    static func namespaced(_ key: String) -> String {
        "acct.\(currentAccountKey()).\(key)"
    }

    static func notifyScopeChange(from oldScope: String) {
        let newScope = currentAccountKey()
        guard oldScope != newScope else { return }
        let checklistVersion = defaults.integer(forKey: "checklist_progress_version")
        defaults.set(checklistVersion + 1, forKey: "checklist_progress_version")
        NotificationCenter.default.post(
            name: .accountScopeDidChange,
            object: nil,
            userInfo: ["oldScope": oldScope, "newScope": newScope]
        )
    }

    static func checklistCompletedKey(for checklistId: UUID) -> String {
        namespaced("checklist.\(checklistId.uuidString).completed")
    }

    static func roadmapTaskCompletedKey(for taskId: String) -> String {
        namespaced("roadmap.task.\(taskId).completed")
    }

    static var roadmapProgressKey: String {
        namespaced("roadmap.progress.v1")
    }

    static var roadmapCompletedChecklistSlugsKey: String {
        namespaced("roadmap.completedChecklistSlugs")
    }

    static var roadmapCompletedStageIdsKey: String {
        namespaced("roadmap.completedStageIds")
    }

    static var roadmapTotalXPKey: String {
        namespaced("roadmap.totalXPEarned")
    }

    static var roadmapOnboardingSeededKey: String {
        namespaced("roadmap.onboardingSeeded.v1")
    }

    static var statsGuidesReadIdsKey: String {
        namespaced("stats.guidesReadIds")
    }

    static var statsActiveChecklistIdsKey: String {
        namespaced("stats.activeChecklistIds")
    }

    static var userProfileKey: String {
        namespaced("user_profile")
    }

    static func firstWeekTasksURL() -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("first_week_tasks_\(currentAccountKey()).json")
    }

    static func appointmentsFileName() -> String {
        "appointments_\(currentAccountKey()).json"
    }

    static var appointmentsICloudKey: String {
        namespaced("appointments")
    }

    static func jobsKey(_ suffix: String) -> String {
        namespaced("jobs.\(suffix)")
    }

    static func aiMatchKey(_ suffix: String) -> String {
        namespaced("aiMatch.\(suffix)")
    }
}

/// Lightweight representation of an authenticated user for app-wide session state.
/// We intentionally keep it minimal so it can be created from local persisted data (offline-safe).
struct User: Codable, Equatable, Hashable, Identifiable {
    let id: String
    let email: String
    let name: String?
}

/// Central session state used across the app to separate guest vs authenticated experiences.
enum UserSessionState: Equatable {
    /// User explicitly uses the app without an account.
    case guest
    /// User is signed in (or locally registered) and we can safely enable account-based features.
    case authenticated(User)
    /// Transitional state while restoring session (e.g., on launch).
    case unauthenticated
}

@MainActor
final class SessionManager: ObservableObject {
    @Published private(set) var state: UserSessionState = .unauthenticated

    private let lockManager: AppLockManager
    private var cancellables = Set<AnyCancellable>()
    private var currentScope: String

    init(lockManager: AppLockManager) {
        self.lockManager = lockManager
        self.currentScope = AccountScopedStorage.currentAccountKey()

        // Default to guest unless an existing authenticated session is found.
        recomputeStateFromStorage()

        // Authentication failures are delivered explicitly by APIClient. Observing
        // this narrow signal avoids the former objectWillChange feedback loop.
        NotificationCenter.default.publisher(for: .authenticationDidExpire)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in
                    await Task.yield()
                    self?.expireLocalSession()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Convenience

    var isGuest: Bool {
        if case .guest = state { return true }
        return false
    }

    var isAuthenticated: Bool {
        if case .authenticated = state { return true }
        return false
    }

    var currentUser: User? {
        if case .authenticated(let user) = state { return user }
        return nil
    }

    // MARK: - Intent API

    /// Called from the Login screen.
    /// We do NOT force sign-in on launch; guest mode is the default experience.
    func continueAsGuest() {
        // If user is already authenticated, we keep the current session.
        // "Continue as guest" is mainly for unauthenticated users dismissing the auth modal.
        if !lockManager.isRegistered {
            state = .guest
        }
    }

    /// Centralized sign out (keeps the app usable as a guest afterwards).
    /// Call this instead of manually toggling `isRegistered` + clearing Keychain in multiple places.
    func signOut() {
        // The home-screen widget must not keep showing the previous person's plan.
        Task { @MainActor in WidgetBridge.clear() }
        // After a rejected session the tokens are gone already, and the storage would name the guest here.
        let previousScope = currentScope
        SweezyAppDelegate.forgetPushes(accessToken: KeychainStore.get("access_token"), refreshToken: KeychainStore.get("refresh_token"))
        BusinessSavedCopy.removeAll()
        KeychainStore.delete("access_token")
        KeychainStore.delete("refresh_token")
        KeychainStore.delete("user_id")
        KeychainStore.delete("user_email")
        KeychainStore.delete("user_name")

        // Clear local identity fields
        lockManager.userName = ""
        lockManager.userEmail = ""
        lockManager.isRegistered = false

        // Guest is the default "logged out" experience in this app.
        state = .guest
        AccountScopedStorage.notifyScopeChange(from: previousScope)
        currentScope = AccountScopedStorage.currentAccountKey()
    }

    /// Force an immediate authenticated state update after login/registration.
    /// This avoids waiting for downstream storage propagation before the whole app reacts.
    func activateAuthenticatedSession(userID: String, email: String, name: String?) {
        TelemetryService.current?.track(.accountSignedIn, source: "auth")
        // The new tokens are saved already, so the storage names the new account and not the one before.
        let previousScope = currentScope
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        try? KeychainStore.save(userID, for: "user_id")
        try? KeychainStore.save(trimmedEmail, for: "user_email")
        if let trimmedName, !trimmedName.isEmpty {
            try? KeychainStore.save(trimmedName, for: "user_name")
        } else {
            KeychainStore.delete("user_name")
        }
        state = .authenticated(
            User(
                id: userID,
                email: trimmedEmail.isEmpty ? "user@local" : trimmedEmail,
                name: (trimmedName?.isEmpty == false) ? trimmedName : nil
            )
        )
        AccountScopedStorage.notifyScopeChange(from: previousScope)
        currentScope = AccountScopedStorage.currentAccountKey()
    }

    // MARK: - Internal

    private func recomputeStateFromStorage() {
        let previousScope = currentScope
        let hasToken = !(KeychainStore.get("access_token") ?? "").isEmpty
        if hasToken {
            let legacyEmail = lockManager.userEmail.trimmingCharacters(in: .whitespacesAndNewlines)
            let legacyName = lockManager.userName.trimmingCharacters(in: .whitespacesAndNewlines)
            let email = (KeychainStore.get("user_email") ?? legacyEmail).trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (KeychainStore.get("user_name") ?? legacyName).trimmingCharacters(in: .whitespacesAndNewlines)
            let backendID = (KeychainStore.get("user_id") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !backendID.isEmpty else {
                state = .guest
                currentScope = AccountScopedStorage.currentAccountKey()
                AccountScopedStorage.notifyScopeChange(from: previousScope)
                return
            }
            if KeychainStore.get("user_email") == nil, !email.isEmpty { try? KeychainStore.save(email, for: "user_email") }
            if KeychainStore.get("user_name") == nil, !name.isEmpty { try? KeychainStore.save(name, for: "user_name") }
            if !lockManager.isRegistered {
                lockManager.isRegistered = true
            }
            let user = User(
                id: backendID,
                email: email.isEmpty ? "user@local" : email,
                name: name.isEmpty ? nil : name
            )
            let restoredState = UserSessionState.authenticated(user)
            if state != restoredState {
                state = restoredState
            }
        } else {
            // IMPORTANT: default to guest so general content is accessible without an account.
            if state != .guest {
                state = .guest
            }
        }
        currentScope = AccountScopedStorage.currentAccountKey()
        AccountScopedStorage.notifyScopeChange(from: previousScope)
    }

    private func expireLocalSession() {
        let previousScope = currentScope
        // The server takes no token of this person any more, so only the phone itself can stop their pushes.
        if state != .guest { SweezyAppDelegate.forgetPushes(accessToken: nil, refreshToken: nil) }
        KeychainStore.delete("user_id")
        KeychainStore.delete("user_email")
        KeychainStore.delete("user_name")
        if lockManager.isRegistered {
            lockManager.isRegistered = false
        }
        if state != .guest {
            state = .guest
        }
        currentScope = AccountScopedStorage.currentAccountKey()
        AccountScopedStorage.notifyScopeChange(from: previousScope)
    }
}
