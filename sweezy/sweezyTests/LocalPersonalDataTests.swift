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
                        "cv_saved_data_guest", "glossary.saved_terms", "office_visit.checked", "business.offers.7",
                        "moments.scheduled.v1", "cityhub.zurich.visited", "cityhub.zurich.steps"]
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

        let cloud = CloudBox()
        for key in ["acct.guest.appointments", "acct.42.appointments", "sweezy.appointments"] { cloud.set(Data([1]), forKey: key) }

        LocalPersonalData.erase(defaults: defaults, support: support, caches: caches, documents: documents, iCloud: cloud)

        for key in personal { #expect(defaults.object(forKey: key) == nil, "\(key) is still there") }
        for key in settings { #expect(defaults.object(forKey: key) != nil, "\(key) is a setting and stays") }
        #expect(try names(in: support) == ["SomethingOfTheSystem"])
        #expect(try names(in: caches) == ["MapTiles"])
        #expect(try names(in: documents) == ["notes.txt"])
        #expect(cloud.values.isEmpty)
    }

    /// Several people may use one phone. "Sign out and delete data" is about the one who leaves.
    @Test func erasingOneAccountLeavesTheOthersAlone() throws {
        let suite = "erase-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let support = try makeFolder(), caches = try makeFolder(), documents = try makeFolder()
        defer { [support, caches, documents].forEach { try? FileManager.default.removeItem(at: $0) } }

        let gone = ["acct.4_2.lifeadmin.documents", "cv_saved_data_o@example.com", "business.offers.4-2", "paperwork.tax.answers.de"]
        let kept = ["acct.4.lifeadmin.documents", "acct.guest.jobs.favorites", "cv_saved_data_guest", "business.offers.7", "selected_locale"]
        (gone + kept).forEach { defaults.set("x", forKey: $0) }

        func write(_ names: [String], in path: String) throws {
            let folder = support.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for name in names { try Data([1]).write(to: folder.appendingPathComponent(name)) }
        }
        let cv = ProtectedLocalStore.fileURL(for: "cv_saved_data_o@example.com").lastPathComponent
        try write([cv, "acct.4_2.trainer.v1", "business.day.4-2", "acct.4.trainer.v1", "cv_saved_data_guest", "business.day.7"], in: "ProtectedData")
        try write(["o_example_com.jpg", "guest.jpg"], in: "CVPhotos")
        try write(["4-2.json", "4-2-drafts.json", "4-2-photos.json", "4.json", "7.json"], in: "SweezyChat")
        try write(["photo"], in: "SweezyChat/media/4-2")
        try write(["photo"], in: "SweezyChat/media/7")
        for name in ["acct-4_2-letters.json", "acct-4-letters.json", "acct-guest-letters.json"] { try Data([1]).write(to: support.appendingPathComponent(name)) }
        for name in ["first_week_tasks_4_2.json", "first_week_tasks_guest.json"] { try Data([1]).write(to: caches.appendingPathComponent(name)) }
        for name in ["appointments_4_2.json", "appointments_guest.json"] { try Data([1]).write(to: documents.appendingPathComponent(name)) }
        let cloud = CloudBox()
        for key in ["acct.4_2.appointments", "acct.guest.appointments"] { cloud.set(Data([1]), forKey: key) }

        let owner = LocalPersonalData.Owner(scope: "4_2", userID: "4-2", email: "O@example.com")
        LocalPersonalData.erase(of: owner, defaults: defaults, support: support, caches: caches, documents: documents, iCloud: cloud)

        for key in gone { #expect(defaults.object(forKey: key) == nil, "\(key) is still there") }
        for key in kept { #expect(defaults.object(forKey: key) != nil, "\(key) belongs to somebody else") }
        #expect(try names(in: support.appendingPathComponent("ProtectedData")) == ["acct.4.trainer.v1", "cv_saved_data_guest", "business.day.7"])
        #expect(try names(in: support.appendingPathComponent("CVPhotos")) == ["guest.jpg"])
        #expect(try names(in: support.appendingPathComponent("SweezyChat")) == ["4.json", "7.json", "media"])
        #expect(try names(in: support.appendingPathComponent("SweezyChat/media")) == ["7"])
        #expect(try Set(names(in: support).filter { $0.hasPrefix("acct-") }) == Set(["acct-4-letters.json", "acct-guest-letters.json"]))
        #expect(try names(in: caches) == ["first_week_tasks_guest.json"])
        #expect(try names(in: documents) == ["appointments_guest.json"])
        #expect(Set(cloud.values.keys) == ["acct.guest.appointments"])
    }

    @MainActor
    @Test func deletedAppointmentsDoNotComeBackFromICloud() throws {
        let suite = "erase-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let folder = try makeFolder()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let cloud = CloudBox(), files = OneFolder(folder)
        func open() -> AppointmentRepository {
            AppointmentRepository(notificationService: ReminderBox(), fileManager: files, iCloudStore: cloud)
        }
        open().add(Appointment(title: "Migrationsamt", category: .government, dateTime: Date().addingTimeInterval(86_400 * 7)))
        #expect(open().appointments.map(\.title) == ["Migrationsamt"])

        LocalPersonalData.erase(defaults: defaults, support: folder, caches: folder, documents: folder, iCloud: cloud)
        #expect(open().appointments.isEmpty)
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

    /// 2.4 gave the steps random ids and wrote them into the file. The list in the app has to stay, or its ticks are gone.
    @MainActor
    @Test func anOldBackupLeavesTheChecklistsAlone() throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let id = UUID()
        func plan() -> Checklist {
            Checklist(id: id, title: "Anmeldung", description: "", category: .integration, estimatedDuration: "",
                      steps: [ChecklistStep(title: "Termin", description: "", order: 0)])
        }
        let service = ContentService(cacheDirectory: folder, autoLoad: false)
        let shown = plan()
        service.checklists = [shown]

        var file: [String: Any] = ["version": "2", "createdAt": 0, "locale": "uk"]
        for part in ["guides", "templates", "places", "benefitRules", "news"] { file[part] = [Any]() }
        file["checklists"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode([plan()]))
        let backup = try SweezyBackup(checking: JSONSerialization.data(withJSONObject: file))
        backup.restoreContent(in: service)

        #expect(service.checklists == [shown])
    }

    @Test func theNewPagesHaveTextsInEveryLanguage() throws {
        let points = ["phone", "ai", "stats", "pay", "sell"].flatMap { ["privacy.point.\($0).title", "privacy.point.\($0).text"] }
            + ["info", "use", "plus"].flatMap { ["terms.point.\($0).title", "terms.point.\($0).text"] }
        let parts = ["map", "cv", "deadlines", "calculator", "events", "appointments"].map { "about.part.\($0)" }
        let deletion = [DataErasure.phone, .account].flatMap { erasure in
            erasure.goes + erasure.stays + ["data.delete.\(erasure.rawValue).question", "data.delete.\(erasure.rawValue).done"]
        }
        let leaving = ["question", "stays", "chats", "borrowed", "erase"].map { "data.signout.\($0)" }
        for language in ["uk", "en", "de"] {
            let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
            for key in points + parts + deletion + leaving {
                #expect(bundle.localizedString(forKey: key, value: "?", table: nil) != "?", "\(key) is missing in \(language)")
            }
        }
    }
}

/// iCloud without iCloud.
private final class CloudBox: NSUbiquitousKeyValueStore, @unchecked Sendable {
    private(set) var values: [String: Data] = [:]

    override var dictionaryRepresentation: [String: Any] { values }
    override func data(forKey key: String) -> Data? { values[key] }
    override func set(_ data: Data?, forKey key: String) { values[key] = data }
    override func removeObject(forKey key: String) { values[key] = nil }
}

/// Keeps the files of a test out of the app's own folders.
private final class OneFolder: FileManager, @unchecked Sendable {
    private let folder: URL

    init(_ folder: URL) { self.folder = folder; super.init() }

    override func urls(for directory: SearchPathDirectory, in domainMask: SearchPathDomainMask) -> [URL] { [folder] }
}
