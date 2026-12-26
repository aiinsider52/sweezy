import QuickLook
import SwiftUI

/// The calls of the pages for employers. Tests and pictures put their own answers in.
struct JobEmployerService {
    var profile: () async throws -> APIClient.JobEmployerProfile? = { try await APIClient.jobEmployerProfile() }
    var save: (APIClient.JobEmployerProfile) async throws -> APIClient.JobEmployerProfile = { try await APIClient.saveJobEmployerProfile($0) }
    var jobs: () async throws -> [APIClient.JobItem] = { try await APIClient.listEmployerJobs() }
    var create: (APIClient.EmployerJobPayload) async throws -> APIClient.JobItem = { try await APIClient.createEmployerJob($0) }
    var delete: (String) async throws -> Void = { try await APIClient.deleteEmployerJob(id: $0) }
    var applications: () async throws -> [APIClient.EmployerJobApplication] = { try await APIClient.listEmployerJobApplications() }
    var open: (String) async throws -> APIClient.EmployerJobApplication = { try await APIClient.openEmployerJobApplication(id: $0) }
    var update: (String, String) async throws -> APIClient.EmployerJobApplication = { try await APIClient.updateEmployerJobApplication(id: $0, status: $1) }
    var resume: (String) async throws -> Data = { try await APIClient.employerJobApplicationResume(id: $0) }
}

/// The company, its vacancies and the people who answered.
struct JobEmployerHubView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private enum Route: Identifiable {
        case company, vacancy, application(APIClient.EmployerJobApplication)

        var id: String { if case .application(let row) = self { return row.id } else { return "\(self)" } }
    }

    private enum Phase { case loading, ready, failed }

    var service = JobEmployerService()
    @EnvironmentObject private var lockManager: AppLockManager
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.loading
    @State private var profile: APIClient.JobEmployerProfile?
    @State private var jobs: [APIClient.JobItem] = []
    @State private var applications: [APIClient.EmployerJobApplication] = []
    @State private var sheet: Route?
    @State private var closing: APIClient.JobItem?
    @State private var note: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                JobRoundButton(icon: "xmark", label: "common.close".localized) { dismiss() }.accessibilityIdentifier("jobs.employer.close")
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 9)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    head
                    switch phase {
                    case .loading: VStack(spacing: 12) { ForEach(0..<2, id: \.self) { _ in JobCardSkeleton() } }.shimmering()
                    case .failed:
                        MascotEmptyState(title: "jobs.mine.failed".localized, subtitle: "jobs.state.down.text".localized, actionTitle: "jobs.state.retry".localized, spot: .offline) {
                            Task { await load() }
                        }
                    case .ready:
                        if let note { JobNote(icon: "checkmark.circle.fill", text: note) }
                        if let profile { company(profile) } else { start }
                        if profile != nil {
                            people
                            vacancies
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await load() }
        }
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .sheet(item: $sheet) { content(of: $0) }
        .alert("jobs.employer.delete.question".localized, isPresented: Binding { closing != nil } set: { if !$0 { closing = nil } }, presenting: closing) { job in
            Button("common.cancel".localized, role: .cancel) {}
            Button("jobs.employer.delete".localized, role: .destructive) { delete(job) }
        } message: { Text($0.title) }
        .task { await load() }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("jobs.employer.title".localized).jobsTitle(32)
            HStack(alignment: .bottom, spacing: 8) {
                Text("jobs.employer.text".localized).jobsFont(17, .medium).foregroundColor(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                PaperworkMascot(pose: .welcome, size: 96)
            }
        }
    }

    private var start: some View {
        Button { sheet = .company } label: { JobMainLabel(title: "jobs.employer.add_company".localized, icon: "building.2.fill") }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
            .accessibilityIdentifier("jobs.employer.company.add")
    }

    private func company(_ profile: APIClient.JobEmployerProfile) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { sheet = .company } label: {
                HStack(spacing: 14) {
                    if !typeSize.isAccessibilitySize { Image(systemName: "building.2.fill").jobsFont(20, .bold).foregroundColor(.black).frame(width: 54, height: 54).background(JourneyVisual.lime, in: Circle()) }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(profile.company_name).jobsFont(20, .heavy, relativeTo: .headline).foregroundColor(.white).multilineTextAlignment(.leading)
                            if profile.is_verified == true {
                                Image(systemName: "checkmark.seal.fill").jobsFont(16, .bold).foregroundColor(JourneyVisual.lime).accessibilityLabel("jobs.card.verified".localized)
                            }
                        }
                        Text(profile.contact_name).jobsFont(15, .medium, relativeTo: .subheadline).foregroundColor(PaperworkStyle.inkSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "pencil").jobsFont(16, .bold).foregroundColor(.white).frame(width: 44, height: 44).background(PaperworkStyle.inkRaised, in: Circle())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("jobs.employer.company")
            Button { sheet = .vacancy } label: { JobMainLabel(title: "jobs.employer.new".localized, icon: "plus", isLime: true) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .accessibilityIdentifier("jobs.employer.new")
        }
        .padding(18)
        .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private func heading(_ key: String) -> some View {
        Text(key.localized).jobsFont(24, .heavy, relativeTo: .title2).foregroundColor(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
    }

    private var people: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("jobs.employer.applications")
            if applications.isEmpty {
                Text("jobs.employer.empty".localized).jobsFont(17, .medium).foregroundColor(JourneyVisual.secondaryText)
            }
            ForEach(applications) { row in
                Button { sheet = .application(row) } label: {
                    HStack(spacing: 14) {
                        Text(verbatim: row.initial)
                            .jobsFont(19, .black, relativeTo: .headline)
                            .foregroundColor(row.isWithdrawn ? JourneyVisual.secondaryText : .black)
                            .frame(width: 50, height: 50)
                            .background(row.isWithdrawn ? JourneyVisual.softSurface : JourneyVisual.lime, in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.name).jobsFont(18, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText)
                            Text(row.job_title).jobsFont(15, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
                            Text("jobs.status.\(row.status)".localized).jobsFont(14, .bold, relativeTo: .footnote).foregroundColor(JourneyVisual.primaryText)
                        }
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").jobsFont(13, .bold).foregroundColor(JourneyVisual.secondaryText)
                    }
                    .jobsCard(radius: 26, padding: 14)
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                .accessibilityIdentifier("jobs.employer.application.\(row.id)")
            }
        }
    }

    private var vacancies: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading("jobs.employer.jobs")
            if jobs.isEmpty {
                Text("jobs.employer.jobs.empty".localized).jobsFont(17, .medium).foregroundColor(JourneyVisual.secondaryText)
            }
            ForEach(jobs) { job in
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(job.title).jobsFont(18, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText)
                        Text(JobText.place(job)).jobsFont(15, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
                        JobTag(text: state(of: job), icon: job.status == "active" ? "checkmark" : nil, isLime: job.status == "active")
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    if ["active", "pending"].contains(job.status ?? "") {
                        Button { closing = job } label: { Image(systemName: "trash").jobsFont(16, .bold).foregroundColor(JourneyVisual.secondaryText).frame(width: 44, height: 44) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("jobs.employer.delete".localized)
                    }
                }
                .jobsCard(radius: 26, padding: 16)
            }
        }
    }

    private func state(of job: APIClient.JobItem) -> String {
        let status = job.status ?? ""
        return "jobs.employer.state.\(["active", "pending", "rejected"].contains(status) ? status : "closed")".localized
    }

    // MARK: Data

    private func load() async {
        do {
            profile = try await service.profile()
            if profile != nil {
                async let own = service.jobs()
                async let answers = service.applications()
                (jobs, applications) = try await (own, answers)
            }
            phase = .ready
        } catch {
            if profile == nil { phase = .failed } else { note = JobsStore.text(of: error) }
        }
    }

    private func delete(_ job: APIClient.JobItem) {
        Task {
            do {
                try await service.delete(job.id)
                jobs.removeAll { $0.id == job.id }
            } catch { note = JobsStore.text(of: error) }
        }
    }

    @ViewBuilder
    private func content(of route: Route) -> some View {
        switch route {
        case .company:
            JobCompanySheet(service: service, profile: profile, email: lockManager.userEmail, name: lockManager.userName) { profile = $0 }
        case .vacancy:
            JobVacancySheet(service: service, country: profile?.country ?? APIClient.countryCode) { job in
                jobs.insert(job, at: 0)
                note = "jobs.employer.submitted".localized
            }
        case .application(let row):
            JobCandidateSheet(service: service, row: row) { changed in
                if let index = applications.firstIndex(where: { $0.id == changed.id }) { applications[index] = changed }
            }
        }
    }
}

extension APIClient.EmployerJobApplication {
    var isWithdrawn: Bool { status == "withdrawn" }

    var name: String {
        let name = candidate_name?.trimmed ?? ""
        if !name.isEmpty { return name }
        let email = [contact_email, candidate_email].compactMap { $0?.trimmed }.first { !$0.isEmpty }
        return email ?? "jobs.employer.nameless".localized
    }

    var initial: String { isWithdrawn ? "–" : String(name.prefix(1)).uppercased() }

    var answers: [String] {
        switch status {
        case "applied": return ["interview", "rejected"]
        case "interview": return ["offer", "rejected"]
        default: return []
        }
    }
}

// MARK: - Fields

private struct JobField: View {
    let title: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .default
    var isLong = false
    let id: String
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.localized).jobsFont(14, .semibold, relativeTo: .footnote).foregroundColor(JourneyVisual.secondaryText).accessibilityHidden(true)
            TextField("", text: $text, axis: isLong ? .vertical : .horizontal)
                .lineLimit(isLong ? 6...40 : 1...1)
                .jobsFont(18, isLong ? .regular : .semibold)
                .foregroundColor(JourneyVisual.primaryText)
                .keyboardType(keyboard)
                .textInputAutocapitalization(keyboard == .default ? .sentences : .never)
                .autocorrectionDisabled(keyboard != .default)
                .focused($isFocused)
                .padding(16)
                .frame(minHeight: 56)
                .cvBox(isFocused: isFocused)
                .accessibilityLabel(title.localized)
                .accessibilityIdentifier(id)
        }
    }
}

private struct JobAreaMenu: View {
    let country: ResidenceCountry
    @Binding var code: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(country.subdivisionTitle).jobsFont(14, .semibold, relativeTo: .footnote).foregroundColor(JourneyVisual.secondaryText).accessibilityHidden(true)
            Menu {
                Picker(country.subdivisionTitle, selection: $code) {
                    ForEach(CountryCatalog.subdivisions(for: country)) { Text($0.name).tag($0.code) }
                }
            } label: {
                HStack {
                    Text(code.isEmpty ? "jobs.employer.choose".localized : CountryCatalog.subdivisionName(country: country, code: code))
                        .jobsFont(18, .semibold)
                        .foregroundColor(code.isEmpty ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").jobsFont(13, .bold).foregroundColor(JourneyVisual.secondaryText)
                }
                .padding(16)
                .frame(minHeight: 56)
                .cvBox(isFocused: false)
            }
            .accessibilityLabel(country.subdivisionTitle)
            .accessibilityValue(code.isEmpty ? "" : CountryCatalog.subdivisionName(country: country, code: code))
            .accessibilityIdentifier("jobs.employer.area")
        }
    }
}

/// "example.ch" becomes a full address. Nil: this is no address.
enum JobAddress {
    static func web(_ text: String) -> String? {
        let text = text.trimmed
        guard !text.isEmpty else { return nil }
        let full = text.contains("://") ? text : "https://\(text)"
        return URL.webPage(full).flatMap { $0.host()?.contains(".") == true ? full : nil }
    }

    static func isEmail(_ text: String) -> Bool {
        let parts = text.trimmed.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !text.trimmed.contains(" ")
    }
}

// MARK: - The company

private struct JobCompanySheet: View {
    let service: JobEmployerService
    let onSave: (APIClient.JobEmployerProfile) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var profile: APIClient.JobEmployerProfile
    @State private var website: String
    @State private var isSaving = false
    @State private var problem: String?

    init(service: JobEmployerService, profile: APIClient.JobEmployerProfile?, email: String, name: String, onSave: @escaping (APIClient.JobEmployerProfile) -> Void) {
        self.service = service
        self.onSave = onSave
        _profile = State(initialValue: profile ?? .init(country: APIClient.countryCode, contact_name: name, contact_email: email))
        _website = State(initialValue: profile?.website ?? "")
    }

    private var country: ResidenceCountry { ResidenceCountry(rawValue: profile.country ?? "") ?? .switzerland }
    private var isReady: Bool {
        profile.company_name.trimmed.count >= 2 && profile.contact_name.trimmed.count >= 2 && JobAddress.isEmail(profile.contact_email) && !profile.canton.isEmpty
            && (website.trimmed.isEmpty || JobAddress.web(website) != nil)
    }

    var body: some View {
        PaperworkSheet(icon: "building.2.fill", title: "jobs.employer.company".localized) {
            JobField(title: "jobs.employer.field.company", text: $profile.company_name, id: "jobs.employer.name")
            JobAreaMenu(country: country, code: $profile.canton)
            JobField(title: "jobs.employer.field.contact", text: $profile.contact_name, id: "jobs.employer.contact")
            JobField(title: "jobs.employer.field.email", text: $profile.contact_email, keyboard: .emailAddress, id: "jobs.employer.email")
            JobField(title: "jobs.employer.field.website", text: $website, keyboard: .URL, id: "jobs.employer.website")
            if let problem { CVProblemText(text: problem) }
            Button(action: save) { JobMainLabel(title: "jobs.card.save".localized, icon: "checkmark", isWorking: isSaving) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .disabled(!isReady || isSaving)
                .opacity(isReady ? 1 : 0.4)
                .accessibilityIdentifier("jobs.employer.company.save")
        }
    }

    private func save() {
        isSaving = true
        problem = nil
        profile.website = JobAddress.web(website)
        Task {
            do {
                onSave(try await service.save(profile))
                dismiss()
            } catch { problem = JobsStore.text(of: error) }
            isSaving = false
        }
    }
}

// MARK: - A new vacancy

/// What an employer types, and what of it goes to the server.
struct JobVacancyDraft: Equatable {
    static let kinds = ["full_time", "part_time", "contract", "internship", "apprenticeship"]
    static let germanLevels = ["", "none", "A1", "A2", "B1", "B2", "C1"]

    var title = ""
    var place = ""
    var canton = ""
    var kind = "full_time"
    var hours = 50.0
    var payFrom = ""
    var payTo = ""
    var period = "month"
    var needsNoExperience = false
    var german = ""
    var text = ""
    var page = ""

    var isWhereReady: Bool { title.trimmed.count >= 3 && place.trimmed.count >= 2 && !canton.isEmpty }
    var isPayReady: Bool {
        guard let from = Self.number(payFrom), let to = Self.number(payTo) else { return true }
        return from <= to
    }
    var isTextReady: Bool { text.trimmed.count >= 30 && (page.trimmed.isEmpty || JobAddress.web(page) != nil) }

    /// "4'200" and "4 200" are the same number.
    static func number(_ text: String) -> Int? { Int(text.filter(\.isNumber)).flatMap { $0 > 0 ? min($0, 2_000_000) : nil } }

    func payload(country: String) -> APIClient.EmployerJobPayload {
        // The server reads the level from the text, so it stands there in the words it knows.
        let level = german == "none" ? "Deutschkenntnisse sind nicht erforderlich." : german.isEmpty ? "" : "Deutsch: mindestens \(german)"
        let from = Self.number(payFrom), to = Self.number(payTo)
        return .init(
            title: title.trimmed, description: [text.trimmed, level].filter { !$0.isEmpty }.joined(separator: "\n\n"), location: place.trimmed, canton: canton, country: country,
            employment_type: kind, workload_min: kind == "part_time" ? Int(hours) : nil, workload_max: kind == "part_time" ? Int(hours) : nil,
            salary_min: from, salary_max: to, salary_period: from == nil && to == nil ? nil : period,
            languages: german.isEmpty || german == "none" ? [] : ["de"], no_experience_required: needsNoExperience, apply_url: JobAddress.web(page)
        )
    }
}

private struct JobVacancySheet: View {
    let service: JobEmployerService
    let country: String
    let onDone: (APIClient.JobItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: JobVacancyDraft
    @State private var step = 0
    @State private var isSending = false
    @State private var problem: String?

    init(service: JobEmployerService, country: String, onDone: @escaping (APIClient.JobItem) -> Void) {
        self.service = service
        self.country = country
        self.onDone = onDone
        _draft = State(initialValue: JobVacancyDraft())
    }

    private static let titles = ["jobs.employer.step.what", "jobs.employer.step.conditions", "jobs.employer.step.text"]
    private var area: ResidenceCountry { ResidenceCountry(rawValue: country) ?? .switzerland }
    private var isReady: Bool { [draft.isWhereReady, draft.isPayReady, draft.isTextReady][step] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                JobRoundButton(icon: step == 0 ? "xmark" : "chevron.left", label: (step == 0 ? "common.close" : "Назад").localized) {
                    if step == 0 { dismiss() } else { withAnimation(.snappy) { step -= 1 } }
                }
                .accessibilityIdentifier("jobs.vacancy.back")
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule().fill(index <= step ? JourneyVisual.lime : JourneyVisual.softBorder).frame(height: 8)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("jobs.apply.step.spoken".localized(with: step + 1, 3, Self.titles[step].localized))
            }
            .padding(16)
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    Text(Self.titles[step].localized).jobsTitle(32)
                    switch step {
                    case 0: place
                    case 1: conditions
                    default: words
                    }
                    if let problem { CVProblemText(text: problem) }
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .id(step)
        }
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .safeAreaInset(edge: .bottom) {
            Button(action: next) { JobMainLabel(title: (step == 2 ? "jobs.employer.submit" : "jobs.apply.next").localized, icon: step == 2 ? "paperplane.fill" : "arrow.right", isWorking: isSending) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .disabled(!isReady || isSending)
                .opacity(isReady ? 1 : 0.4)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .accessibilityIdentifier("jobs.vacancy.next")
        }
        .interactiveDismissDisabled(draft != JobVacancyDraft())
    }

    @ViewBuilder
    private var place: some View {
        JobField(title: "jobs.employer.field.title", text: $draft.title, id: "jobs.vacancy.title")
        JobField(title: "jobs.employer.field.place", text: $draft.place, id: "jobs.vacancy.place")
        JobAreaMenu(country: area, code: $draft.canton)
    }

    @ViewBuilder
    private var conditions: some View {
        choices(JobVacancyDraft.kinds, selection: $draft.kind) { "jobs.employment.\($0)".localized }
        if draft.kind == "part_time" {
            VStack(alignment: .leading, spacing: 8) {
                Text("jobs.filter.workload".localized + ": \(Int(draft.hours)) %").jobsFont(18, .heavy, relativeTo: .headline, digits: true).foregroundColor(JourneyVisual.primaryText)
                Slider(value: $draft.hours, in: 10...90, step: 10).tint(JourneyVisual.accentStrong).accessibilityLabel("jobs.filter.workload".localized)
            }
        }
        VStack(alignment: .leading, spacing: 12) {
            Text("jobs.detail.pay".localized + ", \(area.currencyCode)").jobsFont(18, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText)
            HStack(alignment: .bottom, spacing: 10) {
                JobField(title: "jobs.employer.field.from", text: $draft.payFrom, keyboard: .numberPad, id: "jobs.vacancy.pay.from")
                JobField(title: "jobs.employer.field.to", text: $draft.payTo, keyboard: .numberPad, id: "jobs.vacancy.pay.to")
            }
            choices(["hour", "month", "year"], selection: $draft.period) { "jobs.pay.\($0)".localized }
        }
        Toggle(isOn: $draft.needsNoExperience) { Text("jobs.fit.experience.none".localized).jobsFont(17, .bold).foregroundColor(JourneyVisual.primaryText) }
            .tint(JourneyVisual.accentStrong)
            .frame(minHeight: 48)
    }

    @ViewBuilder
    private var words: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("jobs.filter.german".localized).jobsFont(18, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText)
            choices(JobVacancyDraft.germanLevels, selection: $draft.german) { level in
                level.isEmpty ? "jobs.pay.unknown".localized : level == "none" ? "jobs.fit.german.none".localized : level
            }
        }
        JobField(title: "jobs.employer.field.text", text: $draft.text, isLong: true, id: "jobs.vacancy.text")
        JobField(title: "jobs.employer.field.page", text: $draft.page, keyboard: .URL, id: "jobs.vacancy.page")
    }

    private func choices(_ values: [String], selection: Binding<String>, title: @escaping (String) -> String) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(values, id: \.self) { value in
                JobChoice(title: title(value), isOn: selection.wrappedValue == value) { withAnimation(.snappy) { selection.wrappedValue = value } }
            }
        }
    }

    private func next() {
        problem = nil
        guard step == 2 else { return withAnimation(.snappy) { step += 1 } }
        isSending = true
        Task {
            do {
                onDone(try await service.create(draft.payload(country: country)))
                Celebration.fire()
                dismiss()
            } catch {
                // The server lets only confirmed addresses publish.
                problem = (error as NSError).code == 403 ? "jobs.employer.verify".localized : JobsStore.text(of: error)
            }
            isSending = false
        }
    }
}

// MARK: - One application

private struct JobCandidateSheet: View {
    let service: JobEmployerService
    @State var row: APIClient.EmployerJobApplication
    let onChange: (APIClient.EmployerJobApplication) -> Void
    @Environment(\.openURL) private var openURL
    @State private var file: URL?
    @State private var isLoadingFile = false
    @State private var working: String?
    @State private var problem: String?
    @State private var asksToReject = false

    private var email: String? { [row.contact_email, row.candidate_email].compactMap { $0?.trimmed }.first { JobAddress.isEmail($0) } }

    var body: some View {
        PaperworkSheet(icon: "person.fill", title: row.name) {
            VStack(alignment: .leading, spacing: 8) {
                Text(row.job_title).jobsFont(17, .bold).foregroundColor(JourneyVisual.secondaryText)
                JobTag(text: "jobs.status.\(row.status)".localized)
            }
            if row.isWithdrawn {
                JobNote(icon: "arrow.uturn.backward", text: "jobs.employer.withdrawn".localized)
            } else {
                if row.has_resume == true {
                    Button(action: openResume) { JobMainLabel(title: "jobs.employer.open_cv".localized, icon: "doc.text.fill", isWorking: isLoadingFile) }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                        .disabled(isLoadingFile)
                        .accessibilityIdentifier("jobs.candidate.cv")
                } else {
                    Text("jobs.employer.no_cv".localized).jobsFont(16, .semibold).foregroundColor(JourneyVisual.secondaryText)
                }
                VStack(spacing: 0) {
                    if let phone = row.candidate_phone?.trimmed, !phone.isEmpty { contact(phone, icon: "phone.fill", url: URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })")) }
                    if let email { contact(email, icon: "envelope.fill", url: URL(string: "mailto:\(email)")) }
                }
                if let letter = row.cover_letter?.trimmed, !letter.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("jobs.apply.step.letter".localized).jobsFont(18, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
                        Text(letter).jobsFont(16).lineSpacing(3).foregroundColor(JourneyVisual.primaryText).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                    .jobsCard(radius: 26, padding: 16)
                }
                if let problem { CVProblemText(text: problem) }
                ForEach(row.answers, id: \.self) { status in
                    Button { if status == "rejected" { asksToReject = true } else { set(status) } } label: {
                        JobSecondLabel(title: title(status), icon: status == "rejected" ? "xmark" : status == "offer" ? "hands.clap" : "person.wave.2")
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                    .disabled(working != nil)
                    .opacity(working == nil || working == status ? 1 : 0.4)
                    .accessibilityIdentifier("jobs.candidate.\(status)")
                }
            }
        }
        .quickLookPreview($file)
        .alert("jobs.employer.reject.question".localized, isPresented: $asksToReject) {
            Button("common.cancel".localized, role: .cancel) {}
            Button("jobs.employer.reject".localized, role: .destructive) { set("rejected") }
        }
        .task {
            // Only this call tells the person that the company has looked at the application.
            if let fresh = try? await service.open(row.id) {
                row = fresh
                onChange(fresh)
            }
        }
        .onChange(of: file) { old, new in if new == nil, let old { try? FileManager.default.removeItem(at: old) } }
        .onDisappear { if let file { try? FileManager.default.removeItem(at: file) } }
    }

    private func title(_ status: String) -> String {
        switch status {
        case "interview": return "jobs.employer.invite".localized
        case "offer": return "jobs.employer.offer".localized
        default: return "jobs.employer.reject".localized
        }
    }

    private func contact(_ text: String, icon: String, url: URL?) -> some View {
        Button { if let url { openURL(url) } } label: {
            HStack(spacing: 13) {
                Image(systemName: icon).jobsFont(16, .bold).foregroundColor(JourneyVisual.primaryText).frame(width: 30)
                Text(verbatim: text).jobsFont(17, .semibold).foregroundColor(JourneyVisual.primaryText).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 54)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
        }
        .buttonStyle(.plain)
    }

    private func openResume() {
        isLoadingFile = true
        problem = nil
        Task {
            do {
                let data = try await service.resume(row.id)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("CV-\(row.id.filter { $0.isLetter || $0.isNumber || $0 == "-" }).pdf")
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                file = url
            } catch { problem = JobsStore.text(of: error) }
            isLoadingFile = false
        }
    }

    private func set(_ status: String) {
        working = status
        problem = nil
        Task {
            do {
                let fresh = try await service.update(row.id, status)
                withAnimation(.snappy) { row = fresh }
                onChange(fresh)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch { problem = JobsStore.text(of: error) }
            working = nil
        }
    }
}

#if DEBUG
extension JobEmployerService {
    static var sample: JobEmployerService {
        final class Memory {
            var profile: APIClient.JobEmployerProfile? = .init(company_name: "Seehaus Beispiel AG", canton: "ZH", country: "CH", contact_name: "Petra Muster", contact_email: "jobs@example.com", is_verified: true)
            var jobs: [APIClient.JobItem] = []
            var rows = [
                APIClient.EmployerJobApplication(id: "row-1", job_id: "kitchen", job_title: "Küchenhilfe (m/w/d)", status: "applied", cover_letter: "Guten Tag\n\nIch arbeite seit drei Jahren in der Küche und würde gern bei Ihnen anfangen.\n\nFreundliche Grüsse\nOksana Muster", candidate_id: "person-1", candidate_email: "oksana@example.com", candidate_name: "Oksana Muster", candidate_phone: "+41 79 000 00 00", contact_email: "oksana@example.com", has_resume: true, channel: "in_app"),
                APIClient.EmployerJobApplication(id: "row-2", job_id: "kitchen", job_title: "Küchenhilfe (m/w/d)", status: "withdrawn", candidate_id: "", candidate_email: "", has_resume: false, channel: "in_app")
            ]
        }
        let memory = Memory()
        var kitchen = JobSamples.kitchen
        kitchen.status = "active"
        var waiting = JobSamples.hotel
        waiting.status = "pending"
        memory.jobs = [kitchen, waiting]
        var service = JobEmployerService()
        service.profile = { memory.profile }
        service.save = { memory.profile = $0; return $0 }
        service.jobs = { memory.jobs }
        service.create = { payload in
            let job = APIClient.JobItem(id: UUID().uuidString, source: "sweezy", title: payload.title, company: memory.profile?.company_name, location: payload.location, canton: payload.canton, url: "sweezy://jobs/new", status: "pending")
            memory.jobs.insert(job, at: 0)
            return job
        }
        service.delete = { id in memory.jobs.removeAll { $0.id == id } }
        service.applications = { memory.rows }
        service.open = { id in memory.rows.first { $0.id == id }! }
        service.update = { id, status in
            let index = memory.rows.firstIndex { $0.id == id }!
            memory.rows[index].status = status
            return memory.rows[index]
        }
        service.resume = { _ in
            let draft = await MainActor.run { () -> CVPageContent in
                let draft = CVDraft()
                JobSamples.fill(draft)
                return CVPageContent(resume: JobSamples.german(of: draft.resume), language: .german, design: CVDesign(), photo: nil)
            }
            return CVPageDesigner.layout(draft).pdf(title: "CV")
        }
        return service
    }
}
#endif
