import XCTest
@testable import sweezy

@MainActor
final class JobsAPITests: XCTestCase {
    func testAnOldAnswerIsStillAList() throws {
        let json = """
        {"items": [{"id": "1", "source": "jooble", "title": "Verkäufer", "company": null, "location": "Bern", "canton": "BE", "url": "https://example.com/1",
                    "posted_at": null, "employment_type": null, "salary": null, "snippet": null}],
         "total": 1, "page": 1, "per_page": 20, "pages": 1, "providers": []}
        """
        let answer = try JSONDecoder().decode(APIClient.JobSearchResponse.self, from: Data(json.utf8))
        XCTAssertEqual(answer.items.first?.title, "Verkäufer")
        XCTAssertNil(answer.outside_links)
        XCTAssertNil(answer.items[0].requirements)
        XCTAssertEqual(JobApplyWay(answer.items[0]), .website(URL(string: "https://example.com/1")!))
        XCTAssertNil(JobFit.check(answer.items[0], .init(resume: .empty, residence: nil)).score)
    }

    func testANewAnswerKeepsEverything() throws {
        let json = """
        {"items": [{"id": "1", "source": "sweezy", "title": "Koch", "url": "sweezy://jobs/1", "german_level": "b1", "german_level_stated": false, "occupation": "cook",
          "apply_kind": "in_app", "apply_open": false, "can_message": true, "something_new": {"a": 1},
          "requirements": [{"code": "forklift", "kind": "document", "uk": "Навантажувач", "en": "Forklift", "de": "Staplerausweis", "words": ["stapler"], "wish": true, "group": 2}],
          "apply_documents": {"cv": "required", "cover_letter": "off", "photo": "off", "phone": "optional", "questions": 2},
          "attribution": {"name": "Adzuna", "url": "https://www.adzuna.ch", "style": "badge"}}],
         "pages": 3, "catalog_status": "ready", "outside_links": [{"title": "Job-Room", "url": "https://www.job-room.ch"}]}
        """
        let answer = try JSONDecoder().decode(APIClient.JobSearchResponse.self, from: Data(json.utf8))
        let job = try XCTUnwrap(answer.items.first)
        XCTAssertEqual(job.requirements?.first?.group, 2)
        XCTAssertEqual(job.apply_documents?.questions, 2)
        XCTAssertEqual(job.attribution?.style, "badge")
        XCTAssertEqual(answer.outside_links?.count, 1)
        XCTAssertFalse(job.canApplyInApp)
        XCTAssertEqual(JobApplyWay(job), .notYet)
    }

    func testAnOldApplicationRow() throws {
        let json = #"{"id": "a", "job_id": "1", "job_title": "Koch", "company": null, "source": "jooble", "job_url": "", "status": "applied", "created_at": "2026-12-01T10:00:00", "updated_at": "2026-12-01T10:00:00"}"#
        let row = try JSONDecoder().decode(APIClient.JobApplication.self, from: Data(json.utf8))
        XCTAssertNil(row.channel)
        XCTAssertNil(row.job_status)
        XCTAssertNotNil(JobDate.parse(row.created_at), "A time without a zone means UTC")
    }

    func testTheWayToApply() {
        func way(_ kind: String?, open: Bool? = nil, email: String? = nil, url: String = "https://example.com/job", chat: Bool? = nil) -> JobApplyWay {
            JobApplyWay(APIClient.JobItem(id: "1", title: "Koch", url: url, can_message: chat, apply_kind: kind, apply_open: open, apply_email: email))
        }
        let page = URL(string: "https://example.com/job")!
        XCTAssertEqual(way("in_app", open: true, url: "sweezy://jobs/1"), .inApp)
        XCTAssertEqual(way("in_app", open: false, url: "sweezy://jobs/1"), .notYet)
        XCTAssertEqual(way("in_app", url: "sweezy://jobs/1"), .notYet, "A server that does not say so has not switched it on")
        XCTAssertEqual(way("in_app", open: false, email: "a@b.ch", url: "sweezy://jobs/1"), .email("a@b.ch"))
        XCTAssertEqual(way("email", email: "a@b.ch"), .email("a@b.ch"))
        XCTAssertEqual(way("email"), .website(page), "No address, but a page")
        XCTAssertEqual(way("form", email: "a@b.ch"), .form(page))
        XCTAssertEqual(way("website"), .website(page))
        XCTAssertEqual(way(nil), .website(page))
        XCTAssertEqual(way("website", url: "javascript:alert(1)"), .nowhere)
        XCTAssertEqual(way(nil, url: "", chat: true), .notYet)
    }

    func testOnlyWebPagesAreOpened() {
        XCTAssertNotNil(URL.webPage(" https://example.com/a?b=c "))
        XCTAssertNotNil(URL.webPage("http://example.com"))
        for text in ["", "sweezy://jobs/1", "javascript:alert(1)", "file:///etc/passwd", "tel:123", "https://", "example.com"] { XCTAssertNil(URL.webPage(text), text) }
    }

    func testSearchParametersAndTheNameOfTheCopy() {
        var query = APIClient.JobSearchQuery(text: "Koch", country: "CH")
        let plain = Dictionary(uniqueKeysWithValues: query.items.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(plain["client"], "2")
        XCTAssertNil(plain["german_max"])
        XCTAssertNil(plain["no_experience"])
        let name = query.cacheName
        XCTAssertEqual(name.count, 32)
        XCTAssertEqual(name, APIClient.JobSearchQuery(text: "Koch", country: "CH").cacheName)
        query.germanMax = "a2"
        query.noExperience = true
        XCTAssertNotEqual(query.cacheName, name)
        XCTAssertTrue(query.items.contains(URLQueryItem(name: "no_experience", value: "true")))
    }

    func testStoredListComesBack() throws {
        var query = APIClient.JobSearchQuery(text: "test-\(UUID().uuidString)", country: "CH")
        XCTAssertNil(JobSearchCache.list(for: query))
        JobSearchCache.save(try JSONEncoder().encode(APIClient.JobSearchResponse(items: [JobSamples.hotel])), for: query)
        XCTAssertEqual(JobSearchCache.list(for: query)?.answer.items.first?.id, JobSamples.hotel.id)
        query.noDegree = true
        XCTAssertNil(JobSearchCache.list(for: query))
    }

    func testFormBody() throws {
        let form = APIClient.JobApplyForm(name: " Oksana Muster ", email: "o@example.com", phone: "", letter: "Guten Tag\nzusammen", resume: Data("%PDF-1.7".utf8),
                                          filename: "CV \"x\"\r\nX-Evil: 1.pdf", consentVersion: "2026-12")
        let body = String(decoding: form.body(boundary: "B"), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"candidate_name\"\r\n\r\nOksana Muster\r\n"))
        XCTAssertTrue(body.contains("name=\"consent\"\r\n\r\ntrue\r\n"))
        XCTAssertTrue(body.contains("name=\"consent_version\"\r\n\r\n2026-12\r\n"))
        XCTAssertFalse(body.contains("candidate_phone"), "An empty number is not sent")
        XCTAssertTrue(body.contains("filename=\"CV xX-Evil: 1.pdf\"\r\nContent-Type: application/pdf\r\n\r\n%PDF-1.7\r\n--B--"))
    }

    func testLinksAndPushes() {
        let service = DeepLinkService.shared
        XCTAssertEqual(service.parse(url: URL(string: "sweezy://jobs/abc-123")!), .job(id: "abc-123"))
        XCTAssertEqual(service.parse(url: URL(string: "sweezy://jobs/employer")!), .jobEmployer)
        XCTAssertNil(service.parse(url: URL(string: "sweezy://jobs/apply")!))
        XCTAssertEqual(SweezyAppDelegate.deepLink(for: ["type": "job_alert", "job_id": "7"]), .job(id: "7"))
        XCTAssertEqual(SweezyAppDelegate.deepLink(for: ["type": "job_application_status", "job_id": "7"]), .job(id: "7"))
        XCTAssertEqual(SweezyAppDelegate.deepLink(for: ["type": "job_application_new"]), .jobEmployer)
        XCTAssertNil(SweezyAppDelegate.deepLink(for: ["type": "job_alert"]))
    }

    func testEveryServerCodeHasWords() {
        for code in ["job_not_found", "job_closed", "apply_outside", "apply_not_available", "own_job", "already_applied", "resume_too_large", "resume_not_pdf", "resume_not_found",
                     "consent_required", "invalid_contact", "invalid_form", "letter_has_gaps", "letter_too_long", "apply_limit", "EMAIL_NOT_VERIFIED"] {
            let data = try? JSONSerialization.data(withJSONObject: ["detail": ["code": code]])
            XCTAssertNotEqual(APIErrorText.message(status: 422, data: data), APIErrorText.statusMessage(422), code)
        }
    }
}
