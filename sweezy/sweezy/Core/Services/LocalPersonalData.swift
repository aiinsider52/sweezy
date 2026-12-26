import Foundation
import UserNotifications

/// Everything personal that Sweezy keeps on this phone, whoever was signed in when it was written.
enum LocalPersonalData {
    /// Answers and choices of a person. Settings such as the language or the theme are not among them.
    private static let defaultsPrefixes = ["acct.", "lifeplans.", "paperwork.", "cv_saved_data_", "cv_german_", "cv_design_", "business.",
                                           "moments.", "cityhub."]
    private static let defaultsKeys: Set<String> = [
        "glossary.saved_terms", "office_visit.checked", "jobs.report.monthly_goal", "festive.todo.done",
        "festive.letters.reminder", "didSyncToBackend"
    ]
    private static let supportFolders: Set<String> = ["ProtectedData", "SweezyChat", "CVPhotos"]
    private static let unscopedFiles: Set<String> = ["letters.json", "job-search-log.json"]

    static func erase(
        defaults: UserDefaults = .standard,
        support: URL = folder(.applicationSupportDirectory),
        caches: URL = folder(.cachesDirectory),
        documents: URL = folder(.documentDirectory),
        iCloud: NSUbiquitousKeyValueStore = .default
    ) {
        for key in defaults.dictionaryRepresentation().keys where isPersonal(key) { defaults.removeObject(forKey: key) }
        // Every account has its own copy there, and so does the guest, which the app goes back to after this.
        for key in iCloud.dictionaryRepresentation.keys where key.hasSuffix("appointments") { iCloud.removeObject(forKey: key) }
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
    @MainActor
    func erasePersonalData(signOut: () -> Void) {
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

        LocalPersonalData.erase()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        // Signing out tells the stores to reload only when somebody was signed in, and before the files were gone.
        NotificationCenter.default.post(name: .accountScopeDidChange, object: nil)
        WidgetBridge.clear()
        // Loading the guides again can wait for the server for a minute, and nobody has to watch that.
        Task { await (contentService as? ContentService)?.resetContent() }
    }
}
