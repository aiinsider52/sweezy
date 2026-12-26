import SwiftUI
import UniformTypeIdentifiers

/// Three short steps: the CV, the letter, the way out. Everything known is filled in already.
struct JobApplyFlow: View {
    private enum Route: Identifiable {
        case mail(JobApplyModel.Files), share(JobApplyModel.Files), page(URL), question, reader, report
        case cv(CVStep)

        var id: String {
            switch self {
            case .mail: return "mail"
            case .share: return "share"
            case .page: return "page"
            case .question: return "question"
            case .reader: return "reader"
            case .report: return "report"
            case .cv: return "cv"
            }
        }
    }

    @ObservedObject var store: JobsStore
    @StateObject private var model: JobApplyModel
    @StateObject private var assistant = CVAssistant()
    @StateObject private var consent = AIConsent()
    @EnvironmentObject private var lockManager: AppLockManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("cv_design_template") private var template = CVTemplate.modern
    @AppStorage("cv_design_accent") private var accent = CVAccent.lime
    @AppStorage("cv_design_photo") private var showsPhoto = true
    @State private var sheet: Route?
    @State private var cover: Route?
    @State private var goesForward = true
    @State private var keyboardIsUp = false
    @State private var asksToReplace = false
    @State private var file: JobPDF?
    @State private var isFileSaved = false
    @FocusState private var focus: JobApplyFocus?

    init(store: JobsStore, job: APIClient.JobItem) {
        self.store = store
        _model = StateObject(wrappedValue: JobApplyModel(store: store, job: job))
    }

    private var design: CVDesign { CVDesign(template: template, accent: accent, showsPhoto: showsPhoto) }

    var body: some View {
        VStack(spacing: 0) {
            if let done = model.done {
                JobApplyDoneView(done: done, company: model.job.company, hasList: store.hasList, openReport: { sheet = .report }) {
                    store.opensMine = true
                    dismiss()
                } close: { dismiss() }
                    .transition(.opacity)
            } else {
                topBar
                stepBar
                page
            }
        }
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .safeAreaInset(edge: .bottom, spacing: 0) { if model.done == nil, !keyboardIsUp { bottomBar } }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : JobsMotion.spring, value: model.done)
        .jobNotices(store, isShown: sheet == nil && cover == nil)
        .onKeyboard($keyboardIsUp)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово".localized) { focus = nil }.accessibilityIdentifier("jobs.apply.keyboard.done")
            }
        }
        .sheet(item: $sheet, onDismiss: closed) { content(of: $0) }
        .fullScreenCover(item: $cover, onDismiss: closed) { content(of: $0) }
        .fullScreenCover(isPresented: $model.showsPaywall) { SubscriptionView(source: .jobs) }
        .fileExporter(isPresented: Binding { file != nil } set: { if !$0 { file = nil } }, document: file, contentType: .pdf, defaultFilename: file?.name) { result in
            if case .success = result { isFileSaved = true }
        }
        .cvAssistantQuestions(assistant, on: .page)
        .aiConsentQuestion(consent)
        .alert("jobs.apply.letter.replace".localized, isPresented: $asksToReplace) {
            Button("common.cancel".localized, role: .cancel) {}
            Button("jobs.apply.letter.replace.yes".localized, role: .destructive) { write() }
        }
        .task {
            await store.startApplication(for: model.job)
            await assistant.prepare(email: store.email) { store.isSignedIn }
        }
        .onChange(of: model.done) { _, done in if done != nil { Celebration.fire() } }
        .onDisappear { model.removeFiles() }
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 10) {
            JobRoundButton(icon: "xmark", label: "common.close".localized, action: close).accessibilityIdentifier("jobs.apply.close")
            VStack(spacing: 1) {
                Text("jobs.apply.title".localized).jobsFont(17, .heavy, relativeTo: .headline).foregroundColor(JourneyVisual.primaryText)
                Text(model.job.title).jobsFont(13, .semibold, relativeTo: .footnote).foregroundColor(JourneyVisual.secondaryText)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            Color.clear.frame(width: 46, height: 1)
        }
        .padding(.horizontal, 16)
        .padding(.top, 9)
    }

    private var stepBar: some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(JobApplyModel.Step.allCases, id: \.self) { item in
                let isPast = item.rawValue <= model.step.rawValue
                Button { go(item) } label: {
                    VStack(spacing: 5) {
                        Capsule()
                            .fill(isPast ? JourneyVisual.lime : JourneyVisual.softBorder)
                            .overlay { if item == model.step { Capsule().strokeBorder(JourneyVisual.primaryText, lineWidth: 2) } }
                            .frame(height: item == model.step ? 12 : 8)
                            .frame(height: 12)
                        Text(item.title)
                            .jobsFont(13, item == model.step ? .heavy : .semibold, relativeTo: .footnote)
                            .foregroundColor(item == model.step ? JourneyVisual.primaryText : JourneyVisual.secondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("jobs.apply.step.spoken".localized(with: item.rawValue + 1, JobApplyModel.Step.allCases.count, item.title))
                .accessibilityAddTraits(item == model.step ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("jobs.apply.step.\(item)")
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .animation(JobsMotion.spring, value: model.step)
    }

    private var page: some View {
        ScrollView(showsIndicators: false) {
            Group {
                switch model.step {
                case .cv:
                    JobApplyCVStep(store: store, model: model, assistant: assistant, design: design, read: { sheet = .reader }, edit: { cover = .cv($0) })
                case .letter:
                    JobApplyLetterStep(model: model, focus: $focus) {
                        if model.asksBeforeWriting { asksToReplace = true } else { write() }
                    }
                case .send:
                    JobApplySendStep(store: store, model: model, assistant: assistant, focus: $focus, isFileSaved: isFileSaved, saveFile: saveFile, go: go, edit: { cover = .cv(.person) })
                }
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 16)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .id(model.step)
        .transition(reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: goesForward ? .trailing : .leading).combined(with: .opacity),
            removal: .opacity.animation(.easeOut(duration: 0.12))
        ))
    }

    // MARK: Bottom

    private var bottomBar: some View {
        VStack(spacing: 6) {
            switch model.step {
            case .cv:
                main("jobs.apply.next") { go(.letter) }
                    .disabled(!model.hasContact)
                    .opacity(model.hasContact ? 1 : 0.4)
            case .letter:
                main(model.hasLetter || model.isLetterOff || model.isLetterRequired ? "jobs.apply.next" : "jobs.apply.letter.skip") { go(.send) }
            case .send: send
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
    }

    private func main(_ title: String, icon: String = "arrow.right", isWorking: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { JobMainLabel(title: title.localized, icon: icon, isWorking: isWorking) }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
            .accessibilityIdentifier("jobs.apply.next")
    }

    @ViewBuilder
    private var send: some View {
        let isBlocked = model.obstacle != nil
        Group {
            switch model.way {
            case .inApp:
                main(model.isSending ? "jobs.apply.sending" : "jobs.apply.send", icon: "paperplane.fill", isWorking: model.isSending) {
                    focus = nil
                    Task { await model.send(design: design) }
                }
                .disabled(!model.isFormReady || model.isSending)
                .opacity(model.isFormReady ? 1 : 0.4)
            case .email(let address):
                main(JobMailComposer.canSend ? "jobs.apply.mail" : "jobs.apply.mail.share", icon: "envelope.fill") { openMail(address) }
            case .form(let url), .website(let url):
                main(model.way == .form(url) ? "jobs.apply.form.open" : "jobs.detail.open_page", icon: "arrow.up.right") { open(url) }
                if let address = model.job.apply_email?.trimmed, address.contains("@") {
                    Button { openMail(address) } label: { JobSecondLabel(title: "jobs.apply.mail.instead".localized, icon: "envelope") }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                }
            case .notYet, .nowhere: EmptyView()
            }
        }
        .disabled(isBlocked)
        .opacity(isBlocked ? 0.4 : 1)
    }

    // MARK: Moving

    private func go(_ target: JobApplyModel.Step) {
        guard target != model.step else { return }
        focus = nil
        // Without a name or with an open place in the letter the next step would be a dead end.
        if target.rawValue > 0, !model.hasContact { return }
        if target == .send, !model.gaps.isEmpty {
            goesForward = true
            withAnimation(JobsMotion.spring) { model.step = .letter }
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            UIAccessibility.post(notification: .announcement, argument: "jobs.apply.gaps.block".localized)
            return
        }
        if model.step == .letter { Task { await model.keepLetter() } }
        model.fillForm()
        goesForward = target.rawValue > model.step.rawValue
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.88)) { model.step = target }
    }

    private func close() {
        focus = nil
        Task { await model.keepLetter() }
        dismiss()
    }

    private func write() {
        focus = nil
        consent.beforeSending { Task { await model.write() } }
    }

    // MARK: Leaving the app

    /// The first file of an application counts as before, a new one after a change does not.
    private func withFiles(_ work: @escaping (JobApplyModel.Files) throws -> Void) {
        guard model.obstacle == nil else { return }
        if model.hasPaidForFile {
            guard let files = try? model.makeFiles(design: design) else { return }
            try? work(files)
        } else {
            assistant.makeFile { try work(model.makeFiles(design: design)) }
        }
    }

    private func saveFile() {
        withFiles { files in file = try JobPDF(url: files.cv) }
    }

    private func openMail(_ address: String) {
        withFiles { files in
            if JobMailComposer.canSend {
                sheet = .mail(files)
            } else {
                // No mail account on this phone: the files go to another app, the address is ready to paste.
                UIPasteboard.general.string = address
                sheet = .share(files)
            }
        }
    }

    private func open(_ url: URL) {
        model.leaves(by: model.way.channel)
        cover = .page(url)
    }

    /// Something above this page was closed.
    private func closed() {
        store.reloadResume()
        model.fillForm()
        if store.pendingOutside?.jobID == model.job.id, model.done == nil, sheet == nil, cover == nil, store.shouldAskAboutPending() { sheet = .question }
    }

    @ViewBuilder
    private func content(of route: Route) -> some View {
        switch route {
        case .mail(let files):
            let mail = model.mail
            JobMailComposer(address: model.job.apply_email?.trimmed ?? "", subject: mail.subject, text: mail.body, files: [files.cv, files.letter].compactMap { $0 }) { answer in
                sheet = nil
                Task { await model.mailClosed(answer) }
            }
            .ignoresSafeArea()
        case .share(let files):
            JobShareSheet(text: model.mail.body, files: [files.cv, files.letter].compactMap { $0 }) { model.leaves(by: "email") }
                .ignoresSafeArea()
                .presentationDetents([.medium, .large])
        case .page(let url): JobSafariView(url: url) { cover = nil }.ignoresSafeArea()
        case .question: JobReturnSheet(store: store) { answer in if answer == .sent { model.noted() } }
        case .reader: CVPaperReader(content: model.content(design: design))
        case .report: JobSearchReportView(applications: store.applications, applicantName: store.resume?.personal.fullName ?? "")
        case .cv(let step): CVBuilderView(step: step, onClose: { cover = nil })
        }
    }
}

/// The CV on its way to the Files app.
struct JobPDF: FileDocument {
    static let readableContentTypes = [UTType.pdf]
    let name: String
    let data: Data

    init(url: URL) throws {
        name = url.deletingPathExtension().lastPathComponent
        data = try Data(contentsOf: url)
    }

    init(configuration: ReadConfiguration) throws {
        name = "CV"
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
