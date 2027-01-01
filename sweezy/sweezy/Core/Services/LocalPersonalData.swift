import Foundation
import UserNotifications

/// Everything personal that Sweezy keeps on this phone, whoever was signed in when it was written.
enum LocalPersonalData {
    /// One account, by the names its files and keys carry.
    struct Owner {
        let scope: String
        let userID: String
        let email: String

        /// Whoever is signed in now. It has to be asked before signing out.
        static func current(email: String) -> Owner {
            Owner(scope: AccountScopedStorage.currentAccountKey(), userID: KeychainStore.get("user_id") ?? "", email: email)
        }

        private var cvNames: [String] { email.isEmpty ? [] : ["cv_saved_data_\(email.lowercased())", "cv_german_\(email.lowercased())"] }

        /// Answers without an account in their name are what the app shows now, so they go with whoever leaves.
        func owns(key: String) -> Bool {
            if key.hasPrefix("acct.") { return key.hasPrefix("acct.\(scope).") }
            if key.hasPrefix("cv_saved_data_") || key.hasPrefix("cv_german_") { return cvNames.contains(key) }
            if key.hasPrefix("business.") { return !userID.isEmpty && key.hasSuffix(".\(userID)") }
            return true
        }

        func owns(protectedFile name: String) -> Bool {
            func fileName(_ key: String) -> String { ProtectedLocalStore.fileURL(for: key).lastPathComponent }
            return name.hasPrefix("acct.\(scope).") || cvNames.map(fileName).contains(name)
                || (!userID.isEmpty && name.hasSuffix(fileName(".\(userID)")))
        }

        func owns(photo name: String) -> Bool {
            !email.isEmpty && name == email.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined() + ".jpg"
        }

        /// A folder of the person, or one of the files beside it: "<id>.json", "<id>-drafts.json".
        func owns(chat name: String) -> Bool {
            let id = ChatFolders.safeName(userID)
            return !id.isEmpty && (name == id || name.hasPrefix("\(id).") || name.hasPrefix("\(id)-"))
        }
    }

    /// Answers and choices of a person. Settings such as the language or the theme are not among them.
    private static let defaultsPrefixes = ["acct.", "lifeplans.", "paperwork.", "cv_saved_data_", "cv_german_", "cv_design_", "business.",
                                           "moments.", "cityhub."]
    private static let defaultsKeys: Set<String> = [
        "glossary.saved_terms", "office_visit.checked", "jobs.report.monthly_goal", "festive.todo.done",
        "festive.letters.reminder", "didSyncToBackend"
    ]
    private static let supportFolders: Set<String> = ["ProtectedData", "SweezyChat", "CVPhotos"]
    private static let unscopedFiles: Set<String> = ["letters.json", "job-search-log.json"]

    /// Without an owner everything goes. With one, whatever belongs to other accounts and to the guest stays.
    static func erase(
        of owner: Owner? = nil,
        defaults: UserDefaults = .standard,
        support: URL = folder(.applicationSupportDirectory),
        caches: URL = folder(.cachesDirectory),
        documents: URL = folder(.documentDirectory),
        iCloud: NSUbiquitousKeyValueStore = .default
    ) {
        for key in defaults.dictionaryRepresentation().keys where isPersonal(key) && owner?.owns(key: key) != false {
            defaults.removeObject(forKey: key)
        }
        // Every account has its own copy there, and so does the guest, which the app goes back to after this.
        for key in iCloud.dictionaryRepresentation.keys
        where owner.map({ key == "acct.\($0.scope).appointments" }) ?? key.hasSuffix("appointments") {
            iCloud.removeObject(forKey: key)
        }
        if let owner {
            remove(in: support.appendingPathComponent("ProtectedData"), where: owner.owns(protectedFile:))
            remove(in: support.appendingPathComponent("CVPhotos"), where: owner.owns(photo:))
            for folder in ["SweezyChat", "SweezyChat/media", "SweezyChat/outbox"] {
                remove(in: support.appendingPathComponent(folder), where: owner.owns(chat:))
            }
            remove(in: support) { $0.hasPrefix("acct-\(owner.scope)-") || unscopedFiles.contains($0) }
            remove(in: caches) { $0 == "first_week_tasks_\(owner.scope).json" }
            remove(in: documents) { $0 == "appointments_\(owner.scope).json" }
            return
        }
        remove(in: support) { supportFolders.contains($0) || unscopedFiles.contains($0) || $0.hasPrefix("acct-") }
        remove(in: caches) { $0.hasPrefix("first_week_tasks_") }
        remove(in: documents) { $0.hasPrefix("appointments") }
    }

    static func isPersonal(_ key: String) -> Bool {
        defaultsKeys.contains(key) || defaultsPrefixes.contains(where: key.hasPrefix)
    }

    static func folder(_ directory: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: directory, in: .userDomainMask)[0]
    }

    private static func remove(in folder: URL, where matches: (String) -> Bool) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where matches(name) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }
}

extension AppContainer {
    /// "Delete the data on this phone": empties every store, signs out and lets the app start again from nothing.
    /// With an owner only their data goes, and other people who use this phone keep theirs.
    @MainActor
    func erasePersonalData(of owner: LocalPersonalData.Owner? = nil, signOut: () -> Void) {
        chatStore.forgetCopy(of: KeychainStore.get("user_id") ?? "", keepingUnsent: false)
        chatStore.stop()
        LetterStore.shared.removeAll()
        JobSearchLogStore.shared.removeAll()
        LifePlanStore.shared.removeAll()
        VocabularyStore.shared.removeAll()
        PaperworkStore.shared.removeAll()
        OfficeChecklistStore.shared.removeAll()
        appointmentRepository.removeAll()
        userStats.reset()
        gamification.resetForNewUser()
        userProfile = nil
        signOut()

        LocalPersonalData.erase(of: owner)
        URLCache.shared.removeAllCachedResponses()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        // Signing out tells the stores to reload only when somebody was signed in, and before the files were gone.
        NotificationCenter.default.post(name: .accountScopeDidChange, object: nil)
        WidgetBridge.clear()
        guard owner == nil else { return }
        // Loading the guides again can wait for the server for a minute, and nobody has to watch that.
        Task { await (contentService as? ContentService)?.resetContent() }
    }
}
