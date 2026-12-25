import Foundation
import Testing
@testable import sweezy

struct LocalPersonalDataTests {
    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func names(in folder: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
    }

    @Test func everythingPersonalGoesAndSettingsStay() throws {
        let suite = "erase-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let support = try makeFolder(), caches = try makeFolder(), documents = try makeFolder()
        defer { [support, caches, documents].forEach { try? FileManager.default.removeItem(at: $0) } }

        let personal = ["acct.guest.lifeadmin.documents", "acct.42.jobs.favorites", "lifeplans.active", "paperwork.tax.answers.de",
                        "cv_saved_data_guest", "glossary.saved_terms", "office_visit.checked", "business.offers.7"]
        let settings = ["selected_locale", "selectedTheme", "onboarding_completed", "festive.decor"]
        (personal + settings).forEach { defaults.set("x", forKey: $0) }

        for name in ["ProtectedData", "CVPhotos", "SweezyChat"] {
            let folder = support.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("someone"))
        }
        for name in ["acct-guest-letters.json", "acct-42-job-search-log.json", "letters.json", "SomethingOfTheSystem"] {
            try Data([1]).write(to: support.appendingPathComponent(name))
        }
        for name in ["first_week_tasks_guest.json", "MapTiles"] { try Data([1]).write(to: caches.appendingPathComponent(name)) }
        for name in ["appointments_guest.json", "notes.txt"] { try Data([1]).write(to: documents.appendingPathComponent(name)) }

        LocalPersonalData.erase(defaults: defaults, support: support, caches: caches, documents: documents)

        for key in personal { #expect(defaults.object(forKey: key) == nil, "\(key) is still there") }
        for key in settings { #expect(defaults.object(forKey: key) != nil, "\(key) is a setting and stays") }
        #expect(try names(in: support) == ["SomethingOfTheSystem"])
        #expect(try names(in: caches) == ["MapTiles"])
        #expect(try names(in: documents) == ["notes.txt"])
    }

    /// If one of these stores moves its file or key, deleting has to follow it.
    @Test func theStoresKeepTheirDataWhereErasingLooks() {
        #expect(LocalPersonalData.isPersonal(AccountScopedStorage.userProfileKey))
        #expect(LocalPersonalData.isPersonal(AccountScopedStorage.roadmapProgressKey))
        #expect(LocalPersonalData.isPersonal(AccountScopedStorage.jobsKey("favorites")))
        #expect(AccountScopedStorage.fileURL(named: "letters.json").lastPathComponent.hasPrefix("acct-"))
        #expect(AccountScopedStorage.firstWeekTasksURL().lastPathComponent.hasPrefix("first_week_tasks_"))
        #expect(AccountScopedStorage.appointmentsFileName().hasPrefix("appointments_"))
        #expect(ProtectedLocalStore.fileURL(for: "anything").deletingLastPathComponent().lastPathComponent == "ProtectedData")
    }

    /// With the real guides: read and written again they come out a little different, and the file must still be accepted.
    @MainActor
    @Test func aBackupComesBackAndAChangedOneDoesNot() async throws {
        let container = AppContainer()
        await container.contentService.loadContent()
        #expect(container.contentService.guides.count > 10)
        let data = try SweezyBackup(of: container).encoded()
        #expect(try SweezyBackup(checking: data).guides.count == container.contentService.guides.count)

        var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        fields["locale"] = fields["locale"] as? String == "de" ? "en" : "de"
        #expect(throws: CocoaError.self) { try SweezyBackup(checking: JSONSerialization.data(withJSONObject: fields)) }

        fields["version"] = "2"
        #expect(try SweezyBackup(checking: JSONSerialization.data(withJSONObject: fields)).version == "2", "older files open again")
    }

    @Test func theNewPagesHaveTextsInEveryLanguage() throws {
        let points = ["phone", "ai", "stats", "pay", "sell"].flatMap { ["privacy.point.\($0).title", "privacy.point.\($0).text"] }
            + ["info", "use", "plus"].flatMap { ["terms.point.\($0).title", "terms.point.\($0).text"] }
        let parts = ["map", "cv", "deadlines", "calculator", "events", "appointments"].map { "about.part.\($0)" }
        let deletion = [DataErasure.phone, .account].flatMap { erasure in
            erasure.goes + erasure.stays + ["data.delete.\(erasure.rawValue).question", "data.delete.\(erasure.rawValue).done"]
        }
        for language in ["uk", "en", "de"] {
            let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
            for key in points + parts + deletion {
                #expect(bundle.localizedString(forKey: key, value: "?", table: nil) != "?", "\(key) is missing in \(language)")
            }
        }
    }
}
