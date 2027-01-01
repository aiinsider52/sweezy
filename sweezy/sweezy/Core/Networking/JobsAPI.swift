import CryptoKit
import Foundation

/// Everything the job search asks the server for. Fields that came with version 2.6 are optional, so the answer of an
/// older server still gives a list.
extension APIClient {
    // MARK: Vacancies

    struct JobItem: Codable, Identifiable, Hashable {
        let id: String
        var source = ""
        let title: String
        var company: String?
        var location: String?
        var canton: String?
        var country: String?
        var url = ""
        var posted_at: String?
        var employment_type: String?
        var workplace_type: String?
        var workload_min: Int?
        var workload_max: Int?
        var salary: String?
        var salary_min: Int?
        var salary_max: Int?
        var salary_currency: String?
        var salary_period: String?
        var snippet: String?
        var description: String?
        var languages: [String]?
        var skills: [String]?
        var permit_requirements: [String]?
        var experience_level: String?
        var no_experience_required: Bool?
        var degree_required: Bool?
        var recognition_required: Bool?
        var latitude: Double?
        var longitude: Double?
        var is_verified: Bool?
        var is_promoted: Bool?
        var can_message: Bool?
        var status: String?
        var freshness: String?
        var expires_at: String?
        // Since 2.6
        var occupation: String?
        /// "none", "a1" … "c2". Nil: the vacancy says nothing.
        var german_level: String?
        /// False: read out of words such as "gute Deutschkenntnisse".
        var german_level_stated: Bool?
        var requirements: [JobRequirement]?
        var apply_kind: String?
        /// Only for `in_app`: whether sending inside Sweezy is switched on in this country.
        var apply_open: Bool?
        var apply_email: String?
        var apply_documents: JobApplyDocuments?
        var attribution: JobAttribution?
        var has_full_text: Bool?
    }

    /// Something the vacancy asks for, with the words that prove it in a CV.
    struct JobRequirement: Codable, Hashable {
        let code: String
        /// document, skill, experience or prepare
        let kind: String
        let uk: String
        let en: String
        let de: String
        var words: [String]?
        /// Nice to have.
        var wish: Bool?
        /// Requirements with the same number: one of them is enough.
        var group: Int?
    }

    struct JobAttribution: Codable, Hashable {
        let name: String
        let url: String
        /// badge or text
        let style: String
    }

    /// What the form of the employer wants: "required", "optional" or "off".
    struct JobApplyDocuments: Codable, Hashable {
        var cv: String?
        var cover_letter: String?
        var photo: String?
        var phone: String?
        var questions: Int?
    }

    struct JobOutsideLink: Codable, Hashable {
        let title: String
        let url: String
    }

    struct JobSearchResponse: Codable {
        let items: [JobItem]
        var total: Int?
        var page: Int?
        var per_page: Int?
        var pages: Int?
        /// ready, empty, source_unavailable or stale
        var catalog_status: String?
        var is_stale: Bool?
        /// Missing in the answers of older servers, which also do not know the new filters.
        var outside_links: [JobOutsideLink]?
    }

    /// The words and filters of one search. The same value names the stored copy.
    struct JobSearchQuery: Hashable {
        var text = ""
        var country = APIClient.countryCode
        var region: String?
        var place: String?
        var occupation: String?
        var employmentType: String?
        var workplaceType: String?
        var noExperience = false
        var noDegree = false
        var minSalary: Int?
        var germanMax: String?
        var workload: String?
        var applyKind: String?
        var postedWithin: Int?
        var sort: String?
        var page = 1
        var perPage = 20

        /// The vacancies carry the name of their source and the list is open, so the server may send all of them.
        static let client = 2

        var items: [URLQueryItem] {
            var items = [
                URLQueryItem(name: "q", value: text),
                URLQueryItem(name: "country", value: country),
                URLQueryItem(name: "client", value: String(Self.client)),
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "per_page", value: String(perPage))
            ]
            func add(_ name: String, _ value: String?) {
                if let value, !value.isEmpty { items.append(URLQueryItem(name: name, value: value)) }
            }
            add("canton", region)
            add("place", place.map { String($0.prefix(80)) })
            add("occupation", occupation)
            add("employment_type", employmentType)
            add("workplace_type", workplaceType)
            add("no_experience", noExperience ? "true" : nil)
            add("no_degree", noDegree ? "true" : nil)
            add("min_salary", minSalary.map(String.init))
            add("german_max", germanMax)
            add("workload", workload)
            add("apply_kind", applyKind)
            add("posted_within", postedWithin.map(String.init))
            add("sort", sort)
            return items
        }

        /// The same on every start of the app, unlike `hashValue`.
        var cacheName: String {
            let text = items.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
            return SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        }
    }

    static func searchJobs(_ query: JobSearchQuery) async throws -> JobSearchResponse {
        var components = URLComponents(url: url("jobs/search"), resolvingAgainstBaseURL: false)
        components?.queryItems = query.items
        // URLComponents leaves "+" alone, and the server reads it as a space.
        let encoded = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = encoded
        guard let address = components?.url else { throw URLError(.badURL) }
        let data = try await jobsData(URLRequest(url: address), context: "jobs_search")
        let answer = try JSONDecoder().decode(JobSearchResponse.self, from: data)
        if query.page == 1, !answer.items.isEmpty { JobSearchCache.save(data, for: query) }
        return answer
    }

    static func job(id: String) async throws -> JobItem {
        try await jobsAnswer(URLRequest(url: url("jobs/\(id)")), context: "job_detail")
    }

    /// Professions, words and switches. Public, and the same for everybody.
    static func jobCatalogData() async throws -> Data {
        try await jobsData(URLRequest(url: url("jobs/catalog")), context: "jobs_catalog")
    }

    // MARK: Saved and sent

    struct JobApplication: Codable, Identifiable, Hashable {
        let id: String
        let job_id: String
        let job_title: String
        var company: String?
        var location: String?
        var source = ""
        var job_url = ""
        var status: String
        var notes: String?
        var cover_letter: String?
        var applied_at: String?
        var next_action_at: String?
        var created_at = ""
        var updated_at = ""
        // Since 2.6
        /// in_app, email, form, website or other
        var channel: String?
        var has_resume: Bool?
        /// active, expired (no longer in our list) or closed (known to be gone)
        var job_status: String?
        var apply_kind: String?
        var employer_notified_at: String?
        var employer_opened_at: String?
    }

    /// Only the fields that are set are sent, and the server changes only those.
    struct JobApplicationChange: Equatable {
        var status: String
        var notes: String?
        var coverLetter: String?
        var channel: String?
    }

    static func listJobApplications() async throws -> [JobApplication] {
        try await jobsAnswer(URLRequest(url: url("jobs/applications")), context: "job_applications")
    }

    static func updateJobApplication(jobId: String, _ change: JobApplicationChange) async throws -> JobApplication {
        var body: [String: Any] = ["job_id": jobId, "status": change.status]
        if let notes = change.notes { body["notes"] = notes }
        if let letter = change.coverLetter { body["cover_letter"] = letter }
        if let channel = change.channel { body["channel"] = channel }
        return try await jobsAnswer(jobsRequest("PUT", "jobs/applications/\(jobId)", body), context: "job_application_update")
    }

    static func deleteJobApplication(jobId: String) async throws {
        _ = try await jobsData(jobsRequest("DELETE", "jobs/applications/\(jobId)"), context: "job_application_delete")
    }

    /// What goes to an employer who posted in Sweezy.
    struct JobApplyForm: Equatable {
        var name = ""
        var email = ""
        var phone = ""
        var letter = ""
        var resume = Data()
        var filename = "Lebenslauf.pdf"
        var consentVersion = ""
    }

    static func applyToJob(id: String, _ form: JobApplyForm) async throws -> JobApplication {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = jobsRequest("POST", "jobs/\(id)/apply")
        request.timeoutInterval = 90
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.body(boundary: boundary)
        return try await jobsAnswer(request, context: "job_apply")
    }

    // MARK: Alerts

    struct JobAlert: Codable, Identifiable, Hashable {
        let id: String
        var name: String
        var keywords: String
        var canton: String?
        var country: String?
        var employment_type: String?
        var workplace_type: String?
        var min_salary: Int?
        var enabled: Bool
    }

    static func listJobAlerts() async throws -> [JobAlert] {
        try await jobsAnswer(URLRequest(url: url("jobs/alerts")), context: "job_alerts")
    }

    static func createJobAlert(name: String, keywords: String, region: String?) async throws -> JobAlert {
        var body: [String: Any] = ["name": name, "keywords": keywords, "country": countryCode, "enabled": true]
        if let region { body["canton"] = region }
        return try await jobsAnswer(jobsRequest("POST", "jobs/alerts", body), context: "job_alert_create")
    }

    static func updateJobAlert(_ alert: JobAlert) async throws -> JobAlert {
        var body: [String: Any] = ["name": alert.name, "keywords": alert.keywords, "enabled": alert.enabled, "country": alert.country ?? countryCode]
        if let canton = alert.canton { body["canton"] = canton }
        if let type = alert.employment_type { body["employment_type"] = type }
        if let type = alert.workplace_type { body["workplace_type"] = type }
        if let salary = alert.min_salary { body["min_salary"] = salary }
        return try await jobsAnswer(jobsRequest("PUT", "jobs/alerts/\(alert.id)", body), context: "job_alert_update")
    }

    static func deleteJobAlert(id: String) async throws {
        _ = try await jobsData(jobsRequest("DELETE", "jobs/alerts/\(id)"), context: "job_alert_delete")
    }

    // MARK: One vacancy

    static func reportJob(id: String, reason: String) async throws {
        _ = try await jobsData(jobsRequest("POST", "jobs/\(id)/report", ["reason": reason]), context: "job_report")
    }

    struct JobTranslation: Decodable {
        let text: String
    }

    static func translateJob(id: String, language: String) async throws -> JobTranslation {
        try await jobsAnswer(jobsRequest("POST", "jobs/\(id)/translation", ["language": language]), context: "job_translation")
    }

    // MARK: Best for me

    struct JobMatchResponse: Decodable {
        struct Item: Decodable { let job: JobItem }
        let items: [Item]
    }

    /// Used only for the order of the list. The number of the server is not shown: the phone makes its own.
    static func matchJobs(resume: CVResume, region: String?, permit: String?) async throws -> [JobItem] {
        let titles = [resume.personal.title] + resume.experience.map(\.role)
        var body: [String: Any] = [
            "desired_position": String((titles.first { !$0.trimmed.isEmpty } ?? "").prefix(150)),
            "skills": Array(resume.skills.prefix(30)),
            "languages": resume.languages.compactMap { language -> String? in
                guard let code = CVLanguageCatalog.code(for: language.name) else { return nil }
                return "\(CVLanguageCatalog.name(code, in: "de")) \(CVLanguageLevel(language.level)?.code ?? "")".trimmed
            },
            "country": countryCode,
            "client": JobSearchQuery.client,
            "limit": 50
        ]
        if let region { body["canton"] = region }
        if let permit { body["permit"] = permit }
        let answer: JobMatchResponse = try await jobsAnswer(jobsRequest("POST", "jobs/match", body), context: "jobs_match")
        return answer.items.map(\.job)
    }

    // MARK: Employers

    struct JobEmployerProfile: Codable, Equatable {
        var company_name = ""
        var website: String?
        var canton = ""
        var country: String?
        var contact_name = ""
        var contact_email = ""
        var description: String?
        var is_verified: Bool?
    }

    struct EmployerJobPayload: Encodable, Equatable {
        var title = ""
        var description = ""
        var location = ""
        var canton = ""
        var country = APIClient.countryCode
        var employment_type: String?
        var workplace_type: String?
        var workload_min: Int?
        var workload_max: Int?
        var salary_min: Int?
        var salary_max: Int?
        var salary_period: String?
        var languages: [String] = []
        var no_experience_required = false
        var apply_url: String?
    }

    struct EmployerJobApplication: Codable, Identifiable, Hashable {
        let id: String
        let job_id: String
        var job_title: String
        var status: String
        var cover_letter: String?
        var applied_at: String?
        var employer_notes: String?
        /// Empty after the person has withdrawn.
        var candidate_id: String?
        var candidate_email: String?
        var candidate_name: String?
        var candidate_phone: String?
        var contact_email: String?
        var has_resume: Bool?
        var channel: String?
    }

    /// Nil: there is no company yet.
    static func jobEmployerProfile() async throws -> JobEmployerProfile? {
        do {
            return try await jobsAnswer(URLRequest(url: url("jobs/employer/profile")), context: "job_employer_profile") as JobEmployerProfile
        } catch let error as NSError where error.code == 404 {
            return nil
        }
    }

    static func saveJobEmployerProfile(_ profile: JobEmployerProfile) async throws -> JobEmployerProfile {
        var body: [String: Any] = [
            "company_name": profile.company_name, "canton": profile.canton, "country": profile.country ?? countryCode,
            "contact_name": profile.contact_name, "contact_email": profile.contact_email
        ]
        if let website = profile.website, !website.isEmpty { body["website"] = website }
        if let text = profile.description, !text.isEmpty { body["description"] = text }
        return try await jobsAnswer(jobsRequest("PUT", "jobs/employer/profile", body), context: "job_employer_profile_save")
    }

    static func listEmployerJobs() async throws -> [JobItem] {
        try await jobsAnswer(URLRequest(url: url("jobs/employer/jobs")), context: "job_employer_jobs")
    }

    static func createEmployerJob(_ payload: EmployerJobPayload) async throws -> JobItem {
        var request = jobsRequest("POST", "jobs/employer/jobs")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        return try await jobsAnswer(request, context: "job_employer_publish")
    }

    static func deleteEmployerJob(id: String) async throws {
        _ = try await jobsData(jobsRequest("DELETE", "jobs/employer/jobs/\(id)"), context: "job_employer_delete")
    }

    static func listEmployerJobApplications() async throws -> [EmployerJobApplication] {
        try await jobsAnswer(URLRequest(url: url("jobs/employer/applications")), context: "job_employer_applications")
    }

    /// Opening an application here is what the person later sees as "the company opened it".
    static func openEmployerJobApplication(id: String) async throws -> EmployerJobApplication {
        try await jobsAnswer(URLRequest(url: url("jobs/employer/applications/\(id)")), context: "job_employer_application")
    }

    static func updateEmployerJobApplication(id: String, status: String) async throws -> EmployerJobApplication {
        try await jobsAnswer(jobsRequest("PUT", "jobs/employer/applications/\(id)", ["status": status]), context: "job_employer_application_update")
    }

    static func employerJobApplicationResume(id: String) async throws -> Data {
        try await jobsData(URLRequest(url: url("jobs/employer/applications/\(id)/resume")), context: "job_employer_resume")
    }

    // MARK: Requests

    private static func jobsRequest(_ method: String, _ path: String, _ body: [String: Any]? = nil) -> URLRequest {
        var request = URLRequest(url: url(path))
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private static func jobsData(_ request: URLRequest, context: String) async throws -> Data {
        let (data, response) = try await authorizedData(for: request, context: context)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw httpError(data: data, response: response)
        }
        return data
    }

    private static func jobsAnswer<Answer: Decodable>(_ request: URLRequest, context: String) async throws -> Answer {
        try JSONDecoder().decode(Answer.self, from: await jobsData(request, context: context))
    }
}

extension APIClient.JobItem {
    /// Only a web page can be opened. Vacancies posted in Sweezy carry an address of the app itself.
    var webPage: URL? { URL.webPage(url) }

    /// Only when the server says that sending inside Sweezy is switched on. An older server does not know this way at all.
    var canApplyInApp: Bool { apply_kind == "in_app" && apply_open == true }
}

extension URL {
    static func webPage(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmed), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host()?.isEmpty == false else { return nil }
        return url
    }
}

extension APIClient.JobApplyForm {
    func body(boundary: String) -> Data {
        var body = Data()
        func open(_ disposition: String) { body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; \(disposition)\r\n".utf8)) }
        func field(_ name: String, _ value: String) {
            open("name=\"\(name)\"")
            body.append(Data("\r\n\(value)\r\n".utf8))
        }
        field("candidate_name", name.trimmed)
        field("contact_email", email.trimmed)
        if !phone.trimmed.isEmpty { field("candidate_phone", phone.trimmed) }
        if !letter.trimmed.isEmpty { field("cover_letter", letter.trimmed) }
        field("consent", "true")
        field("consent_version", consentVersion)
        // The name of the file stands inside a header.
        let file = filename.filter { !"\"\\\r\n".contains($0) }
        open("name=\"resume\"; filename=\"\(file)\"")
        body.append(Data("Content-Type: application/pdf\r\n\r\n".utf8))
        body.append(resume)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }
}

/// The last lists, for the moments without a network. They hold public vacancies, nothing about the person.
enum JobSearchCache {
    private static let limit = 20
    /// Older lists would mostly show vacancies that are gone.
    private static let longest: TimeInterval = 3 * 24 * 3_600

    private static var folder: URL? {
        try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("jobs", isDirectory: true)
    }

    static func save(_ data: Data, for query: APIClient.JobSearchQuery) {
        guard let folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appendingPathComponent(query.cacheName + ".json"), options: .atomic)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard files.count > limit else { return }
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
        for file in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(limit) { try? FileManager.default.removeItem(at: file.0) }
    }

    static func list(for query: APIClient.JobSearchQuery) -> (answer: APIClient.JobSearchResponse, date: Date)? {
        guard let file = folder?.appendingPathComponent(query.cacheName + ".json"),
              let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
              Date().timeIntervalSince(date) < longest,
              let data = try? Data(contentsOf: file),
              let answer = try? JSONDecoder().decode(APIClient.JobSearchResponse.self, from: data) else { return nil }
        return (answer, date)
    }
}
