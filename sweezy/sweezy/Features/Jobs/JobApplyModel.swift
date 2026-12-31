import MessageUI
import SwiftUI

/// How an application for a vacancy reaches the employer.
enum JobApplyWay: Equatable {
    /// Posted in Sweezy, and the server sends applications here.
    case inApp
    /// Posted in Sweezy, but sending inside the app is not switched on in this country.
    case notYet
    case email(String)
    case form(URL)
    case website(URL)
    case nowhere

    init(_ job: APIClient.JobItem) {
        let address = job.apply_email?.trimmed ?? ""
        if job.canApplyInApp {
            self = .inApp
        } else if job.apply_kind == "email" || job.webPage == nil, address.contains("@") {
            self = .email(address)
        } else if let page = job.webPage {
            self = job.apply_kind == "form" ? .form(page) : .website(page)
        } else {
            self = job.apply_kind == "in_app" || job.can_message == true ? .notYet : .nowhere
        }
    }

    var channel: String {
        switch self {
        case .inApp: return "in_app"
        case .email: return "email"
        case .form: return "form"
        case .website: return "website"
        case .notYet, .nowhere: return "other"
        }
    }

    var canPrepare: Bool { self != .notYet && self != .nowhere }

    var icon: String {
        switch self {
        case .inApp: return "paperplane.fill"
        case .email: return "envelope.fill"
        case .form: return "list.bullet.rectangle.fill"
        case .website: return "safari.fill"
        case .notYet, .nowhere: return "clock.fill"
        }
    }

    var explanation: String {
        switch self {
        case .inApp: return "jobs.detail.how.in_app".localized
        case .email: return "jobs.detail.how.email".localized
        case .form: return "jobs.detail.how.form".localized
        case .website: return "jobs.detail.how.website".localized
        case .notYet: return "jobs.detail.how.not_yet".localized
        case .nowhere: return "jobs.detail.how.nowhere".localized
        }
    }
}

/// What the Mail window reports, and what may be said about it.
enum JobMailAnswer: Equatable {
    /// Mail took it over. Whether it arrived is not known.
    case handedOver, draft, nothing, failed

    init(_ result: MFMailComposeResult) {
        switch result {
        case .sent: self = .handedOver
        case .saved: self = .draft
        case .failed: self = .failed
        default: self = .nothing
        }
    }
}

/// One application from the look at the CV to the last button.
@MainActor
final class JobApplyModel: ObservableObject {
    enum Step: Int, CaseIterable {
        case cv, letter, send

        var title: String { "jobs.apply.step.\(self)".localized }
    }

    enum Done: Equatable { case sent, handedToMail, noted }

    struct Files { let cv: URL; let letter: URL? }

    let store: JobsStore
    let job: APIClient.JobItem
    let way: JobApplyWay

    @Published var step = Step.cv
    @Published var letter = ""
    @Published var language: String
    @Published private(set) var kit: CareerAPI.Kit?
    /// The profile the assistant wrote for this vacancy. Used only when the person says so, and only for this application.
    @Published var usesProfile = false
    @Published private(set) var isWriting = false
    @Published var showsPaywall = false
    @Published private(set) var letterProblem: String?

    @Published var form = APIClient.JobApplyForm()
    @Published var hasConsent = false
    @Published private(set) var isSending = false
    @Published private(set) var sendProblem: String?
    @Published private(set) var done: Done?

    /// Files of this application only. The folder goes when the screen closes.
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("application-\(UUID().uuidString)", isDirectory: true)
    private var writtenByAssistant: String?
    /// One application costs one file, however often it is made again after a change.
    private(set) var hasPaidForFile = false
    private var storedLetter = ""

    init(store: JobsStore, job: APIClient.JobItem) {
        self.store = store
        self.job = job
        way = JobApplyWay(job)
        language = CareerAPI.defaultLetterLanguage(for: job)
        letter = store.application(for: job.id)?.cover_letter ?? ""
        storedLetter = letter
        fillForm()
    }

    /// The CV can be changed on the way, so empty fields are filled again.
    func fillForm() {
        let person = store.draft.resume.personal
        if form.name.trimmed.isEmpty { form.name = PassportSpelling.latin(person.fullName) }
        if form.email.trimmed.isEmpty { form.email = person.email.trimmed.isEmpty ? store.email : person.email.trimmed }
        if form.phone.trimmed.isEmpty { form.phone = person.phone }
    }

    // MARK: The CV

    var needsTranslation: Bool { !store.draft.isTranslated && CVLocalTerms.needsTranslation(store.draft.resume) }
    var documentLanguage: CVDocumentLanguage { needsTranslation ? .ukrainian : .german }

    /// The CV for this vacancy. The stored one never changes here.
    var resume: CVResume {
        var resume = store.draft.document(in: documentLanguage)
        if usesProfile, let profile = kit?.cvSummary.trimmed, !profile.isEmpty { resume.personal.summary = profile }
        return resume
    }

    func content(design: CVDesign) -> CVPageContent {
        CVPageContent(resume: resume, language: documentLanguage, design: design, photo: store.draft.photo)
    }

    var hasContact: Bool { store.draft.resume.hasNameAndContact }

    // MARK: The letter

    var isLetterOff: Bool { job.apply_documents?.cover_letter == "off" }
    var isLetterRequired: Bool { job.apply_documents?.cover_letter == "required" }
    var hasLetter: Bool { !letter.trimmed.isEmpty && !isLetterOff }
    /// Places the assistant left open. With one of them nothing leaves the phone.
    var gaps: [String] { hasLetter ? JobLetter.missing(in: letter) : [] }
    var isLetterTooLong: Bool { letter.count > JobLetter.longest }
    var asksBeforeWriting: Bool { !letter.trimmed.isEmpty && letter != writtenByAssistant }

    /// Without the ones about permits: the assistant does not know the status of the person.
    var advice: [CareerAPI.Gap] {
        Array((kit?.gaps ?? []).filter { !JobLetter.isAboutPermit($0.title + " " + $0.advice) }.prefix(3))
    }

    func write() async {
        guard !isWriting else { return }
        isWriting = true
        letterProblem = nil
        defer { isWriting = false }
        do {
            let kit = try await store.service.kit(job, store.draft.document(in: documentLanguage), language)
            self.kit = kit
            letter = JobLetter.fill(kit.coverLetter, person: person, company: job.company, language: language)
            writtenByAssistant = letter
        } catch {
            if (error as NSError).code == 402 { showsPaywall = true } else { letterProblem = Self.explain(error) }
        }
    }

    private static func explain(_ error: Error) -> String {
        ["API", "CareerAPI"].contains((error as NSError).domain) ? error.localizedDescription : APIErrorText.statusMessage(0)
    }

    /// Kept on the server, so that the letter is there again after a break.
    func keepLetter() async {
        guard letter != storedLetter, !isLetterTooLong else { return }
        let text = letter
        do {
            try await store.saveLetter(text, for: job.id)
            storedLetter = text
        } catch { store.say(error) }
    }

    // MARK: Files and mail

    private var person: CVPersonal {
        var person = store.draft.document(in: documentLanguage).personal
        person.fullName = PassportSpelling.latin(person.fullName)
        return person
    }

    var mail: JobLetter.Mail {
        var mail = JobLetter.mail(person: person, jobTitle: job.title, hasLetter: hasLetter, language: language)
        guard let kit, kit.letterLanguage == language, hasLetter else { return mail }
        let subject = JobLetter.fill(kit.emailSubject, person: person, company: job.company, language: language).trimmed
        let body = JobLetter.fill(kit.emailBody, person: person, company: job.company, language: language).trimmed
        // Words with an open place would leave the phone unread, so the plain ones stay then.
        if !subject.isEmpty, JobLetter.gaps(in: subject).isEmpty { mail.subject = subject }
        if !body.isEmpty, JobLetter.gaps(in: body).isEmpty { mail.body = body }
        return mail
    }

    func makeFiles(design: CVDesign) throws -> Files {
        let content = content(design: design)
        guard !CVDocumentFormatter().text(from: content.resume, language: content.language).isEmpty else { throw PaginatedTextPDFExporter.ExportError.emptyContent }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        let cv = folder.appendingPathComponent(CVDocumentFormatter().filename(for: content.resume, language: content.language))
        try CVPageDesigner.layout(content).pdf(title: "CV").write(to: cv, options: .atomic)
        hasPaidForFile = true
        guard hasLetter else { return Files(cv: cv, letter: nil) }
        let text = JobLetter.page(letter, person: person, jobTitle: job.title, company: job.company, language: language)
        let made = try PaginatedTextPDFExporter().export(text: text, filename: JobLetter.filename(person, language: language), title: job.title)
        let letter = folder.appendingPathComponent(made.lastPathComponent)
        try? FileManager.default.removeItem(at: letter)
        try FileManager.default.moveItem(at: made, to: letter)
        return Files(cv: cv, letter: letter)
    }

    func removeFiles() { try? FileManager.default.removeItem(at: folder) }

    // MARK: Sending

    /// The reason why nothing can be sent yet, in the order the person can solve it.
    var obstacle: String? {
        if !hasContact { return "jobs.apply.cv.contact".localized }
        if !gaps.isEmpty { return "jobs.apply.gaps.block".localized }
        if isLetterTooLong { return "api.error.code.letter_too_long".localized }
        if isLetterRequired, !hasLetter { return "jobs.apply.letter.required".localized }
        return nil
    }

    var isFormReady: Bool {
        let email = form.email.trimmed
        return form.name.trimmed.count >= 2 && email.contains("@") && email.contains(".") && hasConsent && obstacle == nil
    }

    func send(design: CVDesign) async {
        guard way == .inApp, isFormReady, !isSending else { return }
        isSending = true
        sendProblem = nil
        defer { isSending = false }
        // The number of the consent text comes from the server. Without it nobody could prove what was agreed to.
        if store.catalog.consentVersion == nil { await store.refreshCatalog() }
        guard let version = store.catalog.consentVersion else { return sendProblem = APIErrorText.statusMessage(0) }
        do {
            let content = content(design: design)
            form.resume = CVPageDesigner.layout(content).pdf(title: "CV")
            form.filename = CVDocumentFormatter().filename(for: content.resume, language: content.language)
            form.letter = hasLetter ? letter : ""
            form.consentVersion = version
            try await store.apply(job, form)
            done = .sent
        } catch {
            sendProblem = Self.explain(error)
            // Sent earlier, perhaps with an answer that never arrived: then the list knows it.
            if (error as NSError).code == 409 { await store.reloadApplications() }
        }
    }

    func mailClosed(_ answer: JobMailAnswer) async {
        switch answer {
        case .handedOver:
            let pending = pending("email")
            done = .handedToMail
            do { try await store.setStatus("applied", channel: "email", for: job.id, of: job) } catch {
                // The mail is out. The question comes later, so that the list gets to know it.
                store.pendingOutside = pending
            }
        case .draft: store.notice = .init(text: "jobs.apply.mail.draft".localized)
        case .failed: sendProblem = "jobs.apply.mail.failed".localized
        case .nothing: break
        }
    }

    private func pending(_ channel: String) -> JobsStore.PendingApplication {
        .init(jobID: job.id, title: job.title, company: job.company, channel: channel, openedAt: Date())
    }

    /// From here on only the person knows what happens, so the question is kept even when the app is closed.
    func leaves(by channel: String) { store.pendingOutside = pending(channel) }

    func noted() { done = .noted }
}
