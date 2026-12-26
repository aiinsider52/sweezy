#if DEBUG
import SwiftUI

/// Vacancies, applications and answers of a server that does not exist, for tests and pictures of the screens.
/// All companies are invented, and nothing leaves the phone.
enum JobSamples {
    static func requirement(_ code: String, wish: Bool = false, group: Int? = nil) -> APIClient.JobRequirement {
        let known = JobCatalog.bundled.requirements[code]
        return APIClient.JobRequirement(code: code, kind: known?.kind ?? "skill", uk: known?.uk ?? code, en: known?.en ?? code, de: known?.de ?? code,
                                        words: nil, wish: wish ? true : nil, group: group)
    }

    private static func ago(_ days: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-days * 24 * 3_600))
    }

    static let kitchen = APIClient.JobItem(
        id: "sample-kitchen", source: "sweezy", title: "Küchenhilfe (m/w/d)", company: "Gasthaus Beispiel", location: "Zürich", canton: "ZH", country: "CH",
        url: "sweezy://jobs/sample-kitchen", posted_at: ago(0), employment_type: "part_time", workload_min: 60, workload_max: 80,
        salary_min: 4_200, salary_max: 4_800, salary_currency: "CHF", salary_period: "month",
        description: """
        Für unser Gasthaus am See suchen wir eine zuverlässige Küchenhilfe.

        Deine Aufgaben
        • Gemüse rüsten und einfache Speisen vorbereiten
        • Geschirr spülen und die Küche sauber halten
        • Waren annehmen und einräumen

        Das bringst du mit
        • Deutsch mindestens A2
        • Kochkenntnisse von Vorteil
        • Freude an der Arbeit im Team

        Wir bieten einen festen Dienstplan, Essen im Haus und fünf Wochen Ferien.
        """,
        languages: ["Deutsch A2"], permit_requirements: ["B", "C", "S"], no_experience_required: true, is_verified: true, is_promoted: false, can_message: true,
        status: "active", freshness: "fresh", occupation: "kitchen_help", german_level: "a2", german_level_stated: true,
        requirements: [requirement("teamwork"), requirement("cooking", wish: true), requirement("hygiene"), requirement("shifts")],
        apply_kind: "in_app", apply_open: true, apply_documents: .init(cv: "required", cover_letter: "optional", photo: "off", phone: "optional", questions: 0),
        attribution: .init(name: "Sweezy", url: "", style: "text"), has_full_text: true
    )

    static let hotel = APIClient.JobItem(
        id: "sample-hotel", source: "personio:muster", title: "Mitarbeiter:in Housekeeping 80–100 %", company: "Hotel Musterhof", location: "Luzern", canton: "LU", country: "CH",
        url: "https://example.com/jobs/housekeeping", posted_at: ago(1), employment_type: "full_time", workload_min: 80, workload_max: 100,
        description: """
        Zur Verstärkung unseres Teams suchen wir per sofort eine Person für die Zimmerreinigung.

        Aufgaben
        • Reinigung der Gästezimmer
        • Kontrolle und Bestellung der Wäsche

        Profil
        • Gute Deutschkenntnisse
        • Erfahrung in der Reinigung
        • Bereitschaft für Wochenendarbeit

        Bewerbung mit Lebenslauf an die unten stehende Adresse.
        """,
        occupation: "housekeeping", german_level: "b1", german_level_stated: false,
        requirements: [requirement("experience"), requirement("weekend"), requirement("driving_b"), requirement("teamwork"), requirement("english")],
        apply_kind: "email", apply_email: "jobs@hotel-musterhof.example", apply_documents: .init(cv: "required", cover_letter: "optional"),
        attribution: .init(name: "Personio", url: "https://example.com/personio", style: "text"), has_full_text: true
    )

    static let warehouse = APIClient.JobItem(
        id: "sample-warehouse", source: "recruitee:beispiel", title: "Lagermitarbeiter / Kommissionierer im Schichtbetrieb (w/m/d)", company: "Beispiel Logistik AG",
        location: "Winterthur", canton: "ZH", country: "CH", url: "https://example.com/jobs/lager", posted_at: ago(3), employment_type: "Vollzeit",
        workload_min: 100, workload_max: 100, salary_min: 27, salary_currency: "CHF", salary_period: "hour",
        description: "Du kommissionierst Waren und belädst Lastwagen. Deutsch B1, Staplerausweis und Führerausweis Kat. B.",
        occupation: "warehouse", german_level: "b1", german_level_stated: true,
        requirements: [requirement("forklift"), requirement("driving_b"), requirement("shifts"), requirement("physical"), requirement("experience")],
        apply_kind: "form", apply_documents: .init(cv: "required", cover_letter: "off", photo: "off", phone: "required", questions: 3),
        attribution: .init(name: "Recruitee", url: "https://example.com/recruitee", style: "text"), has_full_text: true
    )

    static let care = APIClient.JobItem(
        id: "sample-care", source: "jooble", title: "Pflegehelfer/in SRK", company: "Zentrum Muster", location: "Bern", canton: "BE", country: "CH",
        url: "https://example.com/jobs/pflege", posted_at: ago(6), employment_type: "part_time", workload_min: 50, workload_max: 50,
        snippet: "Unterstützung in der Pflege und Betreuung unserer Bewohnerinnen und Bewohner. Sehr gute Deutschkenntnisse …", permit_requirements: ["B", "C"],
        recognition_required: true, occupation: "care", german_level: "b2", german_level_stated: false, requirements: [requirement("recognition")],
        apply_kind: "website", attribution: .init(name: "Jooble", url: "https://example.com/jooble", style: "text"), has_full_text: false
    )

    static let sales = APIClient.JobItem(
        id: "sample-sales", source: "adzuna", title: "Verkäufer:in", company: "Muster Markt", location: "Basel", canton: "BS", country: "CH",
        url: "https://example.com/jobs/verkauf", posted_at: ago(9), employment_type: "part_time", snippet: "Beratung und Verkauf in unserer Filiale …",
        occupation: "sales", apply_kind: "website", attribution: .init(name: "Adzuna", url: "https://example.com/adzuna", style: "badge"), has_full_text: false
    )

    static let jobs = [kitchen, hotel, warehouse, care, sales]
    static let links = [APIClient.JobOutsideLink(title: "Job-Room", url: "https://example.com/job-room"), APIClient.JobOutsideLink(title: "EURES", url: "https://example.com/eures")]

    static func application(_ job: APIClient.JobItem, _ status: String, days: Double = 0, channel: String? = nil, letter: String? = nil, jobStatus: String = "active",
                            notified: Double? = nil, opened: Double? = nil) -> APIClient.JobApplication {
        APIClient.JobApplication(
            id: "application-\(job.id)", job_id: job.id, job_title: job.title, company: job.company, location: job.location, source: job.source, job_url: job.url,
            status: status, cover_letter: letter, applied_at: ["saved", "prepared"].contains(status) ? nil : ago(days), created_at: ago(days + 1), updated_at: ago(days),
            channel: channel, has_resume: channel == "in_app", job_status: jobStatus, apply_kind: job.apply_kind,
            employer_notified_at: notified.map(ago), employer_opened_at: opened.map(ago)
        )
    }

    static let applications = [
        application(kitchen, "applied", days: 2, channel: "in_app", letter: "Sehr geehrte Damen und Herren", notified: 2, opened: 1),
        application(hotel, "interview", days: 6, channel: "email"),
        application(warehouse, "applied", days: 12, channel: "form"),
        application(care, "saved", days: 1, jobStatus: "expired"),
        application(sales, "rejected", days: 20, channel: "website", jobStatus: "closed")
    ]

    static let alerts = [
        APIClient.JobAlert(id: "alert-1", name: "Помічник на кухні", keywords: "посудо", canton: "ZH", country: "CH", enabled: true),
        APIClient.JobAlert(id: "alert-2", name: "Lager", keywords: "Lager", canton: nil, country: "CH", enabled: false)
    ]

    @MainActor
    static func fill(_ draft: CVDraft) {
        draft.fillWithNothing()
        var cv = CVResume.empty
        cv.personal = CVPersonal(fullName: "Oksana Muster", title: "Помічниця на кухні", email: "oksana@example.com", phone: "+41 79 000 00 00", location: "Zürich",
                                 summary: "Працюю охайно й швидко, люблю порядок на кухні та роботу в команді.")
        cv.experience = [
            CVExperience(role: "Помічниця на кухні", company: "Кафе «Приклад»", period: "03.2019 – 02.2022", location: "Львів", achievements: "Готувала заготовки на 120 гостей\nСтежила за чистотою кухні"),
            CVExperience(role: "Прибирання", company: "Beispiel Reinigung", period: "05.2023 – дотепер", location: "Zürich", achievements: "Прибираю офіси та сходи")
        ]
        cv.education = [CVEducation(school: "Технологічний коледж, Львів", degree: "Кухар", period: "2015 – 2018")]
        cv.skills = ["Робота в команді", "Санітарні норми", "Приготування заготовок"]
        cv.languages = [CVLanguage(name: CVLanguageCatalog.name("uk"), level: CVLanguageLevel.native.stored), CVLanguage(name: CVLanguageCatalog.name("de"), level: "A2")]
        draft.resume = cv
    }

    /// The same words in German, as if the assistant had translated them.
    static func german(of resume: CVResume) -> CVResume {
        var cv = resume
        cv.personal.title = "Küchenhilfe"
        cv.personal.summary = "Ich arbeite sauber und zügig, mag Ordnung in der Küche und die Arbeit im Team."
        cv.experience = [
            CVExperience(role: "Küchenhilfe", company: "Café Beispiel", period: "03.2019 – 02.2022", location: "Lwiw", achievements: "Speisen für 120 Gäste vorbereitet\nFür Sauberkeit in der Küche gesorgt"),
            CVExperience(role: "Reinigungskraft", company: "Beispiel Reinigung", period: "05.2023 – heute", location: "Zürich", achievements: "Reinigung von Büros und Treppenhäusern")
        ]
        cv.education = [CVEducation(school: "Fachschule für Gastronomie, Lwiw", degree: "Köchin", period: "2015 – 2018")]
        cv.skills = ["Teamarbeit", "Hygienevorschriften", "Speisen vorbereiten"]
        cv.languages = [CVLanguage(name: "Ukrainisch", level: "Muttersprache"), CVLanguage(name: "Deutsch", level: "A2")]
        return cv
    }

    static let kit = CareerAPI.Kit(
        fitScore: 74, verdict: "Досвід на кухні пасує. Німецьку варто підтягнути.",
        strengths: ["Три роки на кухні"],
        gaps: [CareerAPI.Gap(title: "Німецька B1", advice: "Напиши, що зараз ходиш на курс B1, і вкажи дату іспиту."),
               CareerAPI.Gap(title: "Дозвіл на роботу", advice: "Напиши, що маєш статус S.")],
        cvSummary: "Küchenhilfe mit drei Jahren Erfahrung in der Vorbereitung von Speisen und in der Reinigung. Ich arbeite sauber, zügig und gern im Team.",
        coverLetter: """
        Sehr geehrte Damen und Herren

        mit Freude bewerbe ich mich als Küchenhilfe in Ihrem Haus. In den letzten Jahren habe ich in einem Café Speisen für bis zu 120 Gäste vorbereitet und für eine saubere Küche gesorgt.

        Ich arbeite zügig, mag klare Abläufe und bin ab [frühestmögliches Eintrittsdatum] verfügbar.

        Gern stelle ich mich persönlich vor.

        Freundliche Grüsse
        Oksana Muster
        """,
        emailSubject: "Bewerbung als Mitarbeiterin Housekeeping, Oksana Muster",
        emailBody: "Sehr geehrte Damen und Herren\n\nim Anhang finden Sie meinen Lebenslauf und mein Bewerbungsschreiben. Ich freue mich auf Ihre Antwort.\n\nFreundliche Grüsse\nOksana Muster",
        interviewQuestions: ["Warum möchten Sie bei uns arbeiten?"], letterLanguage: "de"
    )

    static func catalog(isInAppOpen: Bool = true) -> Data {
        let url = Bundle.main.url(forResource: "job_catalog", withExtension: "json")
        var file = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        file["occupation_scored"] = false
        file["in_app_countries"] = isInAppOpen ? ["CH"] : []
        file["consent_version"] = "2026-12"
        return (try? JSONSerialization.data(withJSONObject: file)) ?? Data()
    }

    // MARK: A server that lives in the app

    enum Answer: Equatable { case list, nothing, down, offline, old }

    static func service(_ answer: Answer = .list, isInAppOpen: Bool = true, applications: [APIClient.JobApplication] = []) -> JobsService {
        final class Memory { var rows: [APIClient.JobApplication]; var alerts = JobSamples.alerts; init(_ rows: [APIClient.JobApplication]) { self.rows = rows } }
        let memory = Memory(applications)
        var jobs = jobs
        jobs[0].apply_open = isInAppOpen
        let all = jobs
        var service = JobsService()
        service.search = { query in
            try await Task.sleep(for: .milliseconds(250))
            switch answer {
            case .list:
                let found = all.filter { job in
                    (query.occupation == nil || job.occupation == query.occupation)
                        && (query.text.isEmpty || job.title.localizedCaseInsensitiveContains(query.text))
                        && (query.region == nil || job.canton == query.region)
                        && (!query.noExperience || job.no_experience_required == true)
                }
                return .init(items: found, total: found.count, page: 1, pages: 1, catalog_status: found.isEmpty ? "empty" : "ready", outside_links: links)
            case .nothing: return .init(items: [], total: 0, page: 1, pages: 1, catalog_status: "empty", outside_links: links)
            case .down: return .init(items: [], total: 0, page: 1, pages: 1, catalog_status: "source_unavailable", outside_links: links)
            case .offline: throw URLError(.notConnectedToInternet)
            case .old:
                let plain = all.map { job in
                    APIClient.JobItem(id: job.id, source: job.source, title: job.title, company: job.company, location: job.location, canton: job.canton, url: job.url,
                                      posted_at: job.posted_at, employment_type: job.employment_type, salary: job.salary, snippet: job.snippet ?? job.description)
                }
                return .init(items: plain, total: plain.count, page: 1, pages: 1)
            }
        }
        service.stored = { _ in answer == .offline ? (.init(items: Array(all.prefix(2)), outside_links: links), Date().addingTimeInterval(-3_600)) : nil }
        service.match = { _, _, _ in all.reversed() }
        service.job = { id in all.first { $0.id == id } ?? kitchen }
        service.catalog = { catalog(isInAppOpen: isInAppOpen) }
        service.applications = { memory.rows }
        service.update = { id, change in
            let job = all.first { $0.id == id } ?? kitchen
            var row = memory.rows.first { $0.job_id == id } ?? application(job, change.status)
            row.status = change.status
            row.cover_letter = change.coverLetter ?? row.cover_letter
            row.notes = change.notes ?? row.notes
            row.channel = change.channel ?? row.channel
            if change.status == "applied", row.applied_at == nil { row.applied_at = ago(0) }
            memory.rows.removeAll { $0.job_id == id }
            memory.rows.insert(row, at: 0)
            return row
        }
        service.delete = { id in memory.rows.removeAll { $0.job_id == id } }
        service.apply = { id, _ in
            try await Task.sleep(for: .milliseconds(600))
            let row = application(all.first { $0.id == id } ?? kitchen, "applied", channel: "in_app")
            memory.rows.removeAll { $0.job_id == id }
            memory.rows.insert(row, at: 0)
            return row
        }
        service.report = { _, _ in }
        service.translate = { _, _ in "Шукаємо надійну помічницю або помічника на кухню нашого закладу біля озера.\n\nТвої завдання\n• Чистити овочі й готувати прості страви\n• Мити посуд і стежити за чистотою" }
        service.alerts = { memory.alerts }
        service.addAlert = { name, words, region in
            let alert = APIClient.JobAlert(id: UUID().uuidString, name: name, keywords: words, canton: region, country: "CH", enabled: true)
            memory.alerts.insert(alert, at: 0)
            return alert
        }
        service.changeAlert = { $0 }
        service.deleteAlert = { id in memory.alerts.removeAll { $0.id == id } }
        service.translateCV = { resume in
            try await Task.sleep(for: .milliseconds(400))
            return german(of: resume)
        }
        service.kit = { _, _, _ in
            try await Task.sleep(for: .milliseconds(500))
            return kit
        }
        return service
    }

    @MainActor
    static func store(_ service: JobsService, hasCV: Bool = true, isSignedIn: Bool = true) -> JobsStore {
        let defaults = UserDefaults(suiteName: "jobs.samples") ?? .standard
        defaults.removePersistentDomain(forName: "jobs.samples")
        let store = JobsStore(service: service, defaults: defaults)
        store.useSample(hasCV ? { fill($0) } : nil, isSignedIn: isSignedIn)
        return store
    }
}

/// The job screens with the answers above (`UITESTS=1`, `--ui-test-job-<screen>`).
struct JobsUITestHost: View {
    enum Screen: String { case search, closed, guest, nocv, old, none, down, offline, mine, `return`, employer }

    let screen: Screen
    @StateObject private var store: JobsStore

    init(screen: Screen) {
        self.screen = screen
        _store = StateObject(wrappedValue: Self.store(for: screen))
    }

    private static func store(for screen: Screen) -> JobsStore {
        switch screen {
        case .search, .employer: return JobSamples.store(JobSamples.service())
        case .closed: return JobSamples.store(JobSamples.service(isInAppOpen: false))
        case .guest: return JobSamples.store(JobSamples.service(), hasCV: false, isSignedIn: false)
        case .nocv: return JobSamples.store(JobSamples.service(), hasCV: false)
        case .old: return JobSamples.store(JobSamples.service(.old))
        case .none: return JobSamples.store(JobSamples.service(.nothing))
        case .down: return JobSamples.store(JobSamples.service(.down))
        case .offline: return JobSamples.store(JobSamples.service(.offline))
        case .mine: return JobSamples.store(JobSamples.service(applications: JobSamples.applications))
        case .return:
            let store = JobSamples.store(JobSamples.service())
            let job = JobSamples.warehouse
            store.pendingOutside = .init(jobID: job.id, title: job.title, company: job.company, channel: "form", openedAt: Date())
            return store
        }
    }

    static var requested: Screen? {
        let process = ProcessInfo.processInfo
        guard process.environment["UITESTS"] == "1" else { return nil }
        return process.arguments.first { $0.hasPrefix("--ui-test-job-") }.flatMap { Screen(rawValue: String($0.dropFirst("--ui-test-job-".count))) }
    }

    /// The routes older UI tests use.
    static var isHub: Bool { has("--ui-test-career-hub") }
    static var isGate: Bool { has("--ui-test-jobs-gate") }

    private static func has(_ argument: String) -> Bool {
        let process = ProcessInfo.processInfo
        return process.environment["UITESTS"] == "1" && process.arguments.contains(argument)
    }

    var body: some View {
        if screen == .employer {
            JobEmployerHubView(service: .sample)
        } else {
            JobsView(store: store, tab: screen == .mine ? .mine : .search)
        }
    }
}
#endif
