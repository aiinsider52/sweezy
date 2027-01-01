import SwiftUI

/// The vacancies a person keeps, has applied for or is done with. Every card names one next step.
struct MyJobsScreen: View {
    private enum Part: String, CaseIterable {
        case saved, sent, archive

        var statuses: [String] {
            switch self {
            case .saved: return ["saved", "prepared"]
            case .sent: return ["applied", "interview", "offer"]
            case .archive: return ["rejected", "withdrawn"]
            }
        }
    }

    @ObservedObject var store: JobsStore
    let go: (JobsView.Route) -> Void
    let toSearch: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chosen: Part?
    @State private var opening: String?

    private func rows(_ part: Part) -> [APIClient.JobApplication] { store.applications.filter { part.statuses.contains($0.status) } }

    /// Until the person picks one, the first part with something in it.
    private var part: Part { chosen ?? [.sent, .saved, .archive].first { !rows($0).isEmpty } ?? .saved }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                Text("jobs.mine.title".localized).jobsTitle(38)
                if !store.isSignedIn {
                    MascotEmptyState(title: "jobs.guest.title".localized, subtitle: "jobs.guest.text".localized, actionTitle: "jobs.guest.action".localized,
                                     actionIdentifier: "jobs.mine.signIn", spot: .locked) { go(.signIn) }
                } else if store.applications.isEmpty {
                    empty
                } else {
                    if store.isListFromPhone, let date = store.applicationsDate {
                        JobNote(icon: "wifi.slash", text: "jobs.state.offline".localized(with: date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)))
                            .accessibilityIdentifier("jobs.mine.offline")
                    }
                    parts
                    list
                    report
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .refreshable { await store.reloadApplications() }
    }

    @ViewBuilder
    private var empty: some View {
        if store.applicationsFailed {
            MascotEmptyState(title: "jobs.mine.failed".localized, subtitle: (store.isListFromPhone ? "jobs.state.offline.text" : "jobs.state.down.text").localized, actionTitle: "jobs.state.retry".localized,
                             actionIdentifier: "jobs.mine.retry", spot: .offline) { Task { await store.reloadApplications() } }
        } else if store.hasApplications {
            MascotEmptyState(title: "jobs.mine.empty.title".localized, subtitle: "jobs.mine.empty.text".localized, actionTitle: "jobs.mine.empty.action".localized,
                             actionIdentifier: "jobs.mine.toSearch", spot: .savedEmpty, action: toSearch)
        } else {
            VStack(spacing: 12) { ForEach(0..<3, id: \.self) { _ in JobCardSkeleton() } }.shimmering()
        }
    }

    private var parts: some View {
        FlowLayout(spacing: 8) {
            ForEach(Part.allCases, id: \.self) { item in
                let count = rows(item).count
                JobChoice(title: "jobs.mine.\(item.rawValue)".localized + (count > 0 ? "  \(count)" : ""), isOn: part == item) {
                    withAnimation(reduceMotion ? nil : JobsMotion.spring) { chosen = item }
                }
                .accessibilityIdentifier("jobs.mine.\(item.rawValue)")
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        let rows = rows(part)
        if rows.isEmpty {
            Text("jobs.mine.part_empty".localized)
                .jobsFont(17, .medium)
                .foregroundColor(JourneyVisual.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(rows) { row in
                    MyJobCard(store: store, row: row, isOpening: opening == row.job_id, open: { go(.job(store.vacancy(of: row))) }, words: { go(.letter(row)) }) { next($0, row) }
                        .transition(.opacity)
                }
            }
        }
    }

    private var report: some View {
        Button { go(.report) } label: {
            HStack(spacing: 14) {
                Image(systemName: "list.clipboard.fill")
                    .jobsFont(18, .bold)
                    .foregroundColor(.black)
                    .frame(width: 48, height: 48)
                    .background(JourneyVisual.lime, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("career.report.title".localized).jobsFont(17, .heavy).foregroundColor(JourneyVisual.primaryText)
                    Text("jobs.mine.report.text".localized).jobsFont(15, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").jobsFont(13, .bold).foregroundColor(JourneyVisual.secondaryText)
            }
            .jobsCard(radius: 28, padding: 16)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .accessibilityIdentifier("jobs.tracker.report")
    }

    private func next(_ step: MyJobStep, _ row: APIClient.JobApplication) {
        switch step {
        case .practise: go(.practise(store.vacancy(of: row)))
        case .ask: go(.followUp(row))
        case .apply:
            guard opening == nil else { return }
            opening = row.job_id
            Task {
                // The row knows only the title. How to apply stands in the vacancy.
                do { go(.apply(try await store.service.job(row.job_id))) } catch { go(.job(store.vacancy(of: row))) }
                opening = nil
            }
        }
    }
}

/// The one thing that helps most right now.
enum MyJobStep: Equatable {
    case apply, ask, practise

    static let waiting: TimeInterval = 10 * 24 * 3_600

    init?(_ row: APIClient.JobApplication, now: Date = Date()) {
        switch row.status {
        case "saved", "prepared":
            guard row.job_status != "closed", row.job_status != "expired" else { return nil }
            self = .apply
        case "applied":
            guard row.job_status != "closed", let sent = row.applied_at.flatMap(JobDate.parse), now.timeIntervalSince(sent) >= Self.waiting else { return nil }
            self = .ask
        case "interview": self = .practise
        default: return nil
        }
    }
}

extension APIClient.JobApplication {
    /// Enough to show the page at once. The rest comes from the server.
    var job: APIClient.JobItem {
        APIClient.JobItem(id: job_id, source: source, title: job_title, company: company, location: location, url: job_url, apply_kind: apply_kind)
    }

    /// What the server allows next, without the ways that have a button of their own.
    var nextStatuses: [String] {
        switch status {
        case "saved", "prepared": return ["applied"]
        case "applied": return ["interview", "rejected"]
        case "interview": return ["offer", "rejected"]
        case "rejected", "withdrawn": return ["saved"]
        default: return []
        }
    }

    var isSent: Bool { ["applied", "interview", "offer"].contains(status) }
}

private struct MyJobCard: View {
    @ObservedObject var store: JobsStore
    let row: APIClient.JobApplication
    let isOpening: Bool
    let open: () -> Void
    let words: () -> Void
    let next: (MyJobStep) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 4) {
                Button(action: open) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.job_title).jobsFont(19, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText)
                        let place = [row.company, row.location].compactMap { $0?.trimmed }.filter { !$0.isEmpty }.joined(separator: " · ")
                        if !place.isEmpty { Text(place).jobsFont(15, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText) }
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("jobs.mine.row.\(row.job_id)")
                JobStatusMenu(store: store, application: row, words: words) {
                    Image(systemName: "ellipsis")
                        .jobsFont(17, .bold)
                        .foregroundColor(JourneyVisual.primaryText)
                        .frame(width: 44, height: 44)
                        .background(JourneyVisual.softSurface, in: Circle())
                }
                .accessibilityLabel("jobs.detail.change_status".localized)
                .accessibilityIdentifier("jobs.mine.menu.\(row.job_id)")
            }
            if row.isSent { JobTrack(status: row.status) } else { state }
            if store.waiting.contains(row.job_id) {
                JobTag(text: "jobs.offline.waiting".localized, icon: "arrow.triangle.2.circlepath")
            } else if store.refused.contains(row.job_id) {
                JobTag(text: "jobs.offline.only_here".localized, icon: "iphone")
            }
            if let line { Text(line).jobsFont(15, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true) }
            if let step = MyJobStep(row) {
                Button { next(step) } label: { JobSecondLabel(title: title(of: step), icon: icon(of: step)) }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                    .disabled(isOpening)
                    .overlay(alignment: .trailing) { if isOpening { ProgressView().padding(.trailing, 20) } }
                    .accessibilityIdentifier("jobs.mine.next.\(row.job_id)")
            }
        }
        .jobsCard(radius: 28, padding: 18)
    }

    private var state: some View {
        JobTag(text: "jobs.status.\(row.status)".localized, icon: row.status == "prepared" ? "pencil" : row.status == "saved" ? "bookmark.fill" : "archivebox")
    }

    private func title(of step: MyJobStep) -> String {
        switch step {
        case .apply: return (row.status == "prepared" ? "jobs.detail.apply_on" : "jobs.detail.apply").localized
        case .ask: return "jobs.mine.next.ask".localized
        case .practise: return "jobs.mine.next.practise".localized
        }
    }

    private func icon(of step: MyJobStep) -> String {
        switch step {
        case .apply: return "paperplane"
        case .ask: return "envelope"
        case .practise: return "person.wave.2"
        }
    }

    /// Only what is known: the vacancy, the day, and for applications inside Sweezy what the company did.
    private var line: String? {
        var parts: [String] = []
        if row.isSent, let date = row.applied_at.flatMap(JobDate.parse) {
            let way = ["in_app", "email", "form", "website"].contains(row.channel ?? "") ? " · " + "jobs.channel.\(row.channel ?? "")".localized : ""
            parts.append("jobs.detail.applied_on".localized(with: PaperworkDate.dayMonth(date)) + way)
        }
        if row.channel == "in_app", row.status == "applied" {
            if let opened = row.employer_opened_at.flatMap(JobDate.parse) {
                parts.append("jobs.mine.opened".localized(with: PaperworkDate.dayMonth(opened)))
            } else {
                parts.append((row.employer_notified_at == nil ? "jobs.mine.waiting" : "jobs.mine.notified").localized)
            }
        }
        if row.status == "offer" { parts.append("jobs.mine.offer".localized) }
        if row.job_status == "closed" { parts.append("jobs.mine.closed".localized) } else if row.job_status == "expired" { parts.append("jobs.mine.expired".localized) }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}

/// Sent, interview, offer. The present step is lime with a ring, so that it is not told by colour alone.
struct JobTrack: View {
    let status: String
    private let steps = ["applied", "interview", "offer"]
    private var current: Int { steps.firstIndex(of: status) ?? 0 }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                VStack(spacing: 7) {
                    ZStack {
                        HStack(spacing: 0) {
                            Rectangle().fill(index == 0 ? .clear : index <= current ? JourneyVisual.primaryText : JourneyVisual.softBorder)
                            Rectangle().fill(index == steps.count - 1 ? .clear : index < current ? JourneyVisual.primaryText : JourneyVisual.softBorder)
                        }
                        .frame(height: 3)
                        if index == current {
                            Circle().fill(JourneyVisual.lime).overlay { Circle().strokeBorder(JourneyVisual.primaryText, lineWidth: 3) }.frame(width: 24, height: 24)
                        } else {
                            Circle().fill(index < current ? JourneyVisual.primaryText : JourneyVisual.elevatedSurface)
                                .overlay { if index > current { Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 3) } }
                                .frame(width: 16, height: 16)
                        }
                    }
                    .frame(height: 24)
                    Text("jobs.status.\(step)".localized)
                        .jobsFont(13, index == current ? .heavy : .semibold, relativeTo: .footnote)
                        .foregroundColor(index == current ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("jobs.status.\(status)".localized)
        .accessibilityValue("\(current + 1)/\(steps.count)")
    }
}

/// Only the steps the server allows, so that no choice ends in an error.
struct JobStatusMenu<Label: View>: View {
    @ObservedObject var store: JobsStore
    let application: APIClient.JobApplication
    var words: (() -> Void)?
    @ViewBuilder let label: () -> Label
    @State private var asksToWithdraw = false

    var body: some View {
        Menu {
            if let words { Button(action: words) { SwiftUI.Label("jobs.mine.words".localized, systemImage: "note.text") } }
            Section {
                ForEach(application.nextStatuses, id: \.self) { status in
                    Button { set(status) } label: { SwiftUI.Label("jobs.status.\(status)".localized, systemImage: Self.icon(status)) }
                }
            }
            if application.isSent {
                Button(role: .destructive) { asksToWithdraw = true } label: { SwiftUI.Label("jobs.mine.withdraw".localized, systemImage: "arrow.uturn.backward") }
            } else {
                Button(role: .destructive) { Task { await store.remove(application) } } label: { SwiftUI.Label("jobs.mine.remove".localized, systemImage: "trash") }
            }
        } label: { label() }
        .alert("jobs.mine.withdraw.question".localized, isPresented: $asksToWithdraw) {
            Button("common.cancel".localized, role: .cancel) {}
            Button("jobs.mine.withdraw".localized, role: .destructive) { set("withdrawn") }
        } message: {
            // Outside Sweezy the app can take nothing back, and says so.
            Text((application.channel == "in_app" ? "jobs.mine.withdraw.text" : "jobs.mine.withdraw.outside").localized)
        }
    }

    private static func icon(_ status: String) -> String {
        switch status {
        case "applied": return "paperplane"
        case "interview": return "person.wave.2"
        case "offer": return "hands.clap"
        case "rejected": return "xmark.circle"
        default: return "bookmark"
        }
    }

    private func set(_ status: String) {
        Task {
            do {
                try await store.setStatus(status, for: application.job_id)
                if status == "offer" { Celebration.fire() }
            } catch { store.say(error) }
        }
    }
}

// MARK: - Letter and notes

struct MyJobLetterSheet: View {
    @ObservedObject var store: JobsStore
    let application: APIClient.JobApplication
    @Environment(\.dismiss) private var dismiss
    @State private var letter: String
    @State private var notes: String
    @State private var isSaving = false
    @State private var problem: String?

    init(store: JobsStore, application: APIClient.JobApplication) {
        self.store = store
        self.application = application
        _letter = State(initialValue: application.cover_letter ?? "")
        _notes = State(initialValue: application.notes ?? "")
    }

    /// What was sent inside Sweezy is what the company reads. It stays as it was.
    private var isLetterFixed: Bool { application.isSent && application.channel == "in_app" }
    private var isChanged: Bool { letter != application.cover_letter ?? "" || notes != application.notes ?? "" }

    var body: some View {
        PaperworkSheet(icon: "note.text", title: "jobs.mine.words".localized) {
            Text(application.job_title).jobsFont(17, .bold).foregroundColor(JourneyVisual.secondaryText)
            box("jobs.mine.notes", text: $notes, isFixed: false, id: "jobs.mine.notes.field")
            box("jobs.mine.letter", text: $letter, isFixed: isLetterFixed, id: "jobs.mine.letter.field")
            if let problem { CVProblemText(text: problem) }
            Button(action: save) { JobMainLabel(title: "jobs.card.save".localized, icon: "checkmark", isWorking: isSaving) }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                .disabled(!isChanged || isSaving)
                .opacity(isChanged ? 1 : 0.4)
                .accessibilityIdentifier("jobs.mine.words.save")
        }
        .interactiveDismissDisabled(isChanged)
    }

    private func box(_ title: String, text: Binding<String>, isFixed: Bool, id: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title.localized).jobsFont(18, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !text.wrappedValue.trimmed.isEmpty {
                    ShareLink(item: text.wrappedValue) { Image(systemName: "square.and.arrow.up").jobsFont(16, .bold).frame(width: 44, height: 44) }
                        .foregroundColor(JourneyVisual.primaryText)
                        .accessibilityLabel("jobs.card.share".localized)
                }
            }
            if isFixed {
                Text(text.wrappedValue.isEmpty ? "jobs.apply.letter.skip".localized : text.wrappedValue)
                    .jobsFont(16)
                    .lineSpacing(3)
                    .foregroundColor(JourneyVisual.primaryText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .jobsCard(radius: 24, padding: 16)
            } else {
                TextField("", text: text, axis: .vertical)
                    .jobsFont(17)
                    .lineLimit(4...)
                    .foregroundColor(JourneyVisual.primaryText)
                    .padding(16)
                    .cvBox(isFocused: false, cornerRadius: 24)
                    .accessibilityLabel(title.localized)
                    .accessibilityIdentifier(id)
            }
        }
    }

    private func save() {
        isSaving = true
        problem = nil
        Task {
            do {
                if notes != application.notes ?? "" { try await store.saveNotes(notes, for: application.job_id) }
                if !isLetterFixed, letter != application.cover_letter ?? "" { try await store.saveLetter(letter, for: application.job_id) }
                dismiss()
            } catch { problem = JobsStore.text(of: error) }
            isSaving = false
        }
    }
}

// MARK: - Asking again

/// A short polite question after a week and a half of silence, ready to send.
struct JobFollowUpSheet: View {
    @ObservedObject var store: JobsStore
    let application: APIClient.JobApplication
    @Environment(\.openURL) private var openURL
    @State private var text = ""
    @State private var address: String?
    @State private var isCopied = false

    private var language: String { CareerAPI.defaultLetterLanguage(for: store.vacancy(of: application)) }

    var body: some View {
        PaperworkSheet(icon: "envelope.fill", title: "jobs.mine.next.ask".localized) {
            Text("jobs.mine.ask.text".localized).jobsFont(17, .medium).foregroundColor(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
            TextField("", text: $text, axis: .vertical)
                .jobsFont(17)
                .lineSpacing(3)
                .foregroundColor(JourneyVisual.primaryText)
                .padding(16)
                .cvBox(isFocused: false, cornerRadius: 24)
                .accessibilityLabel("jobs.apply.step.letter".localized)
                .accessibilityIdentifier("jobs.ask.field")
            if let mail {
                Button { openURL(mail) } label: { JobMainLabel(title: "jobs.apply.mail".localized, icon: "envelope.fill") }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                    .accessibilityIdentifier("jobs.ask.mail")
            }
            Button(action: copy) { JobSecondLabel(title: (isCopied ? "jobs.apply.form.copied" : "jobs.mine.ask.copy").localized, icon: isCopied ? "checkmark" : "doc.on.doc") }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityIdentifier("jobs.ask.copy")
        }
        .task {
            if text.isEmpty {
                let date = application.applied_at.flatMap(JobDate.parse) ?? Date()
                text = JobLetter.question(person: store.draft.resume.personal, jobTitle: application.job_title, sent: date, language: language)
            }
            let job = (try? await store.service.job(application.job_id)) ?? store.vacancy(of: application)
            address = job.apply_email
        }
    }

    private var mail: URL? {
        guard let address, address.contains("@") else { return nil }
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = address
        parts.queryItems = [URLQueryItem(name: "subject", value: application.job_title), URLQueryItem(name: "body", value: text)]
        return parts.url
    }

    private func copy() {
        UIPasteboard.general.string = text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.snappy) { isCopied = true }
    }
}
