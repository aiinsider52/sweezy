import SwiftUI

enum CVStep: Int, CaseIterable {
    case person, experience, education, skills, profile, finish

    var title: String {
        switch self {
        case .person: return "Особисті дані".localized
        case .experience: return "Досвід".localized
        case .education: return "Освіта".localized
        case .skills: return "Навички".localized
        case .profile: return "Профіль".localized
        case .finish: return "cv.step.finish".localized
        }
    }

    /// The part of the paper this step writes on.
    var section: CVSection {
        switch self {
        case .person, .finish: return .personal
        case .experience: return .experience
        case .education: return .education
        case .skills: return .skills
        case .profile: return .profile
        }
    }
}

/// Six short steps, with the CV itself above them: everything typed appears on the paper at once.
struct CVBuilderView: View {
    private enum Editing: Identifiable {
        case job(CVExperience), school(CVEducation)

        var id: UUID {
            switch self {
            case .job(let job): return job.id
            case .school(let school): return school.id
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var lockManager: AppLockManager
    @EnvironmentObject private var sessionManager: SessionManager
    @StateObject private var draft = CVDraft()
    @StateObject private var assistant = CVAssistant()
    @AppStorage("cv_design_template") private var template = CVTemplate.modern
    @AppStorage("cv_design_accent") private var accent = CVAccent.lime
    @AppStorage("cv_design_photo") private var showsPhoto = true
    @FocusState private var focus: CVFocus?
    @State private var step = CVStep.person
    @State private var goesForward = true
    @State private var language: CVDocumentLanguage?
    @State private var editing: Editing?
    @State private var keyboardIsUp = false
    /// Height without the keyboard, so that small phones get a smaller paper.
    @State private var fullHeight: CGFloat = 790
    /// Skills and languages share a step. The paper shows the one being changed.
    @State private var writesLanguages = false
    @State private var showsTips = false
    @State private var showsReader = false
    private let onClose: (() -> Void)?

    /// A vacancy that asks for something opens the step where it belongs.
    init(step: CVStep = .person, onClose: (() -> Void)? = nil) {
        _step = State(initialValue: step)
        self.onClose = onClose
    }

    private var country: ResidenceCountry { ResidenceCountry(rawValue: APIClient.countryCode) ?? .switzerland }

    private var completion: Int { CareerProfileSnapshot(resume: draft.resume).completion }

    private var design: Binding<CVDesign> {
        Binding { CVDesign(template: template, accent: accent, showsPhoto: showsPhoto) } set: {
            template = $0.template
            accent = $0.accent
            showsPhoto = $0.showsPhoto
        }
    }

    /// German as soon as the CV can be in German, because that is what employers here read.
    private var documentLanguage: CVDocumentLanguage {
        language ?? (draft.isTranslated || !CVLocalTerms.needsTranslation(draft.resume) ? .german : .ukrainian)
    }

    /// What goes into the file.
    private var finished: CVPageContent {
        CVPageContent(resume: draft.document(in: documentLanguage), language: documentLanguage, design: design.wrappedValue, photo: draft.photo)
    }

    /// What the paper shows while writing: the person's own words with headings in the same language, and grey shapes for the rest.
    private var unfinished: CVPageContent {
        let isUkrainian = draft.resume.languages.contains { $0.name.hasCyrillic } || CVLocalTerms.needsTranslation(draft.resume)
        return CVPageContent(
            resume: CVLocalTerms.apply(to: draft.resume, in: isUkrainian ? .ukrainian : .german), language: isUkrainian ? .ukrainian : .german,
            design: design.wrappedValue, photo: draft.photo,
            showsGaps: true, nameHint: "cv.hint.name".localized, titleHint: "cv.hint.title".localized
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            stepBar
            if step != .finish {
                CVPaperWindow(content: unfinished, section: step == .skills && writesLanguages ? .languages : step.section) {
                    focus = nil
                    showsReader = true
                }
                .frame(height: keyboardIsUp ? 104 : min(186, fullHeight * 0.235))
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 4)
                .transition(.opacity)
            }
            page
        }
        .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
        .background {
            Color.clear
                .ignoresSafeArea(.keyboard)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !keyboardIsUp { fullHeight = $0 } }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !keyboardIsUp { if draft.other == nil { bottomBar } else { twoVersions } }
        }
        .navigationBarHidden(true)
        .interactiveSwipeBackEnabled()
        .simultaneousGesture(
            DragGesture(minimumDistance: 18, coordinateSpace: .global).onEnded { value in
                guard value.startLocation.x <= 28, value.translation.width >= 88, abs(value.translation.height) <= 90 else { return }
                close()
            }
        )
        .onKeyboard($keyboardIsUp)
        .onChange(of: draft.resume.languages) { writesLanguages = true }
        .onChange(of: draft.resume.skills) { writesLanguages = false }
        .onChange(of: step) { writesLanguages = false }
        .onChange(of: lockManager.userEmail) { _, email in
            draft.signIn(email: email, name: lockManager.userName)
            Task { await assistant.prepare(email: email) { sessionManager.isAuthenticated } }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово".localized) { focus = nil }.accessibilityIdentifier("cv.keyboard.done")
            }
        }
        .sheet(item: $editing) { entry in
            switch entry {
            case .job(let job): CVExperienceSheet(draft: draft, assistant: assistant, job: job)
            case .school(let school): CVEducationSheet(draft: draft, school: school)
            }
        }
        .sheet(isPresented: $showsReader) { CVPaperReader(content: step == .finish ? finished : unfinished) }
        .sheet(isPresented: $showsTips) { tips }
        .cvAssistantQuestions(assistant, on: .page)
        .onAppear {
            draft.load(email: lockManager.userEmail, name: lockManager.userName)
            openStepForScreenshots()
            NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: true)
        }
        .task {
            await PaperworkMascot.prepare([.documents, .guide, .welcome, .celebrate], size: 146)
            await assistant.prepare(email: lockManager.userEmail) { sessionManager.isAuthenticated }
        }
        .onDisappear {
            draft.save()
            NotificationCenter.default.post(name: .setJourneyBottomBarHidden, object: false)
        }
        .featureOnboarding(.cvBuilder)
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 12) {
            roundButton("chevron.left", label: "Назад".localized, action: close).accessibilityIdentifier("cv.builder.back")
            Spacer(minLength: 0)
            VStack(spacing: 1) {
                Text(step.title)
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                    .contentTransition(.opacity)
                Text("cv.filled".localized(with: "\(completion)"))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundColor(JourneyVisual.secondaryText)
                    .contentTransition(.numericText(value: Double(completion)))
                    .animation(.snappy, value: completion)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            roundButton("lightbulb.fill", label: "Поради для швейцарського CV".localized) {
                focus = nil
                showsTips = true
            }
        }
        .padding(.horizontal, 16)
        // Clear of the festive lights that hang below the status bar.
        .padding(.top, 9)
    }

    private func roundButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(JourneyVisual.primaryText)
                .frame(width: 46, height: 46)
                .background(JourneyVisual.softSurface, in: Circle())
                .overlay { Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1) }
                .contentShape(Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
        .accessibilityLabel(label)
    }

    private var stepBar: some View {
        HStack(spacing: 5) {
            ForEach(CVStep.allCases, id: \.self) { item in
                Button { go(item) } label: {
                    Capsule()
                        .fill(item.rawValue <= step.rawValue ? JourneyVisual.lime : JourneyVisual.softBorder)
                        .overlay { if item == step { Capsule().strokeBorder(JourneyVisual.primaryText, lineWidth: 2) } }
                        .frame(height: item == step ? 12 : 8)
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Крок %@ з %@: %@".localized(with: "\(item.rawValue + 1)", "\(CVStep.allCases.count)", item.title))
                .accessibilityAddTraits(item == step ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("cv.step.\(item.rawValue + 1)")
            }
        }
        .padding(.horizontal, 18)
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: step)
    }

    // MARK: Page

    private var page: some View {
        ScrollView(showsIndicators: false) {
            Group {
                switch step {
                case .person: CVPersonStep(draft: draft, focus: $focus, country: country)
                case .experience: CVExperienceStep(draft: draft) { editing = .job($0) }
                case .education: CVEducationStep(draft: draft) { editing = .school($0) }
                case .skills: CVSkillsStep(draft: draft, focus: $focus)
                case .profile: CVProfileStep(draft: draft, assistant: assistant, focus: $focus)
                case .finish:
                    CVFinishStep(draft: draft, assistant: assistant, design: design, language: Binding { documentLanguage } set: { language = $0 },
                                 content: finished, open: { showsReader = true }, go: go)
                }
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.top, 14)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .id(step)
        .transition(reduceMotion ? .opacity : .asymmetric(
            insertion: .move(edge: goesForward ? .trailing : .leading).combined(with: .opacity),
            removal: .opacity.animation(.easeOut(duration: 0.12))
        ))
    }

    // MARK: Bottom

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if let previous = CVStep(rawValue: step.rawValue - 1) {
                Button { go(previous) } label: {
                    Image(systemName: "arrow.left")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .frame(width: 58, height: 58)
                        .background(JourneyVisual.softSurface, in: Circle())
                        .overlay { Circle().strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
                .accessibilityLabel("Попередній крок".localized)
                .accessibilityIdentifier("cv.navigation.previous")
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            Button {
                if let next = CVStep(rawValue: step.rawValue + 1) { go(next) } else if draft.resume.hasNameAndContact { export() } else { go(.person) }
            } label: {
                if let next = CVStep(rawValue: step.rawValue + 1) {
                    PaperworkButtonLabel(title: "cv.next".localized(with: next.title))
                } else if !draft.resume.hasNameAndContact {
                    PaperworkButtonLabel(title: "cv.finish.contacts".localized)
                } else {
                    PaperworkButtonLabel(title: "cv.download".localized, icon: "square.and.arrow.up")
                }
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
            .accessibilityIdentifier("cv.navigation.next")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
    }

    /// Instead of the usual buttons, until the person has said which CV stays.
    private var twoVersions: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                CVGroupTitle(text: "cv.two".localized)
                Text((draft.isOfAccount ? "cv.two.account" : "cv.two.guest").localized)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button {
                    draft.showOther()
                    language = nil
                    // From the start, because the open step can still hold an "undo" of the first CV.
                    go(.person)
                } label: {
                    Text("cv.two.show".localized)
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundColor(JourneyVisual.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .overlay { Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
                        .contentShape(Capsule())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityIdentifier("cv.two.show")
                Button { withAnimation(.snappy) { draft.keepShown() } } label: { PaperworkButtonLabel(title: "cv.two.keep".localized, icon: "checkmark") }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                    .accessibilityIdentifier("cv.two.keep")
            }
            .disabled(assistant.working != nil)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
    }

    private func go(_ target: CVStep) {
        guard target != step else { return }
        focus = nil
        draft.save()
        goesForward = target.rawValue > step.rawValue
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.88)) { step = target }
    }

    private func close() {
        focus = nil
        if let onClose { onClose() } else { dismiss() }
    }

    private func export() {
        assistant.makeFile {
            let content = finished
            guard !CVDocumentFormatter().text(from: content.resume, language: content.language).isEmpty else { throw PaginatedTextPDFExporter.ExportError.emptyContent }
            let url = try CVPageDesigner.layout(content).writePDF(
                filename: CVDocumentFormatter().filename(for: content.resume, language: content.language),
                title: "CV — \(content.resume.personal.fullName)"
            )
            draft.save()
            presentShare([url])
        }
    }

    private var tips: some View {
        PaperworkSheet(icon: "lightbulb.fill", title: "CV · \(country.nativeName)") {
            VStack(alignment: .leading, spacing: 16) {
                PaperworkFact(icon: "doc.text.fill", text: "Лаконічний CV: до 2 сторінок, чітка структура, без зайвої графіки.".localized)
                PaperworkFact(icon: "person.crop.circle.fill", text: "Професійне фото бажане, але не обов'язкове. Якщо додаєте — діловий стиль.".localized)
                PaperworkFact(icon: "globe", text: "Вказуйте рівень за CEFR (A1–C2). Німецька/французька — величезний плюс.".localized)
                PaperworkFact(icon: "briefcase.fill", text: "Від найновішого до найстаршого. Конкретні цифри та досягнення.".localized)
                PaperworkFact(icon: "mappin.circle.fill", text: "%@ Для CV %@ перевір вимоги вакансії. З міркувань приватності адресу можна обмежити містом.".localized(with: "\(country.flag)", country.inCountryPhrase))
                PaperworkFact(icon: "checkmark.seal.fill", text: "Перевір контакти, дати та відповідність CV конкретній вакансії перед відправленням.".localized)
            }
        }
    }

    /// `-cvStep 4 -cvSample YES` opens a filled-in step for screenshots, `-cvFresh YES` an empty CV for UI tests.
    private func openStepForScreenshots() {
        #if DEBUG
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "cvSample") { draft.fillWithSample() }
        if defaults.bool(forKey: "cvFresh") { draft.fillWithNothing() }
        if let wanted = CVStep(rawValue: defaults.integer(forKey: "cvStep") - 1) { step = wanted }
        #endif
    }
}
