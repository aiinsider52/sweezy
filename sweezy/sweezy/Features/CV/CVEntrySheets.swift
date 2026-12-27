import SwiftUI

/// Title, form and one button: the frame of the sheets for a job and a school.
private struct CVEntrySheet<Content: View>: View {
    let title: String
    let isNew: Bool
    let canSave: Bool
    /// The part that has to be in sight while typing, because something opens below it.
    var top: CVFocus?
    let remove: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var keyboardIsUp = false
    @State private var asksToRemove = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    CVStepTitle(text: title)
                    content()
                    if !isNew {
                        Button { asksToRemove = true } label: {
                            Label("cv.entry.remove".localized, systemImage: "trash")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(JourneyVisual.secondaryText)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .contentShape(Rectangle())
                        }
                        .confirmationDialog("cv.entry.remove.ask".localized, isPresented: $asksToRemove, titleVisibility: .visible) {
                            Button("cv.entry.remove".localized, role: .destructive) { remove(); dismiss() }
                        }
                    }
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: top) { _, top in
                guard let top else { return }
                withAnimation(reduceMotion ? nil : .snappy) { page.scrollTo(top, anchor: .top) }
            }
            }
            .background(JourneyPageBackground(garland: false, isCalm: true, hills: false))
            // Always there, also above the keyboard: one tap keeps the entry and closes the sheet.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 10) {
                    if keyboardIsUp { KeyboardAwayButton(identifier: "cv.keyboard.done", action: hideKeyboard) }
                    Button {
                        hideKeyboard()
                        dismiss()
                    } label: { PaperworkButtonLabel(title: "Готово".localized, icon: "checkmark") }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                        .opacity(canSave ? 1 : 0.4)
                        .disabled(!canSave)
                        .accessibilityIdentifier("cv.entry.done")
                }
                .padding(.horizontal, Editorial.pagePadding)
                .padding(.vertical, keyboardIsUp ? 8 : 12)
                .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .bold)) }
                        .tint(JourneyVisual.primaryText)
                        .accessibilityLabel("common.close".localized)
                }
            }
            .onKeyboard($keyboardIsUp)
        }
        .presentationDragIndicator(.visible)
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// Schools and universities that fit what is being typed. Nobody has to choose one.
private struct CVInstitutionList: View {
    let offers: [Institution]
    let typed: String
    let choose: (Institution) -> Void
    let keep: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(offers) { offer in
                Button { choose(offer) } label: {
                    HStack(spacing: 12) {
                        Text(offer.flag).font(.system(size: 22)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(offer.name)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(JourneyVisual.primaryText)
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                            if !offer.city.isEmpty {
                                Text(offer.city)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(JourneyVisual.secondaryText)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("cv.school.offer")
                Divider().overlay(JourneyVisual.softBorder).padding(.leading, 48)
            }
            Button(action: keep) {
                HStack(spacing: 12) {
                    Image(systemName: "pencil")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 26)
                    Text("cv.school.keep".localized(with: typed))
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .foregroundColor(JourneyVisual.secondaryText)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
            .accessibilityIdentifier("cv.school.keep")
        }
        .cvBox()
    }
}

/// One job. Whatever is typed is kept, also when the sheet is pulled down.
struct CVExperienceSheet: View {
    @ObservedObject var draft: CVDraft
    @ObservedObject var assistant: CVAssistant
    @State var job: CVExperience
    @FocusState private var focus: CVFocus?
    @State private var isRemoved = false
    @State private var before: String?
    private let isNew: Bool

    init(draft: CVDraft, assistant: CVAssistant, job: CVExperience) {
        self.draft = draft
        self.assistant = assistant
        _job = State(initialValue: job)
        isNew = !draft.resume.experience.contains { $0.id == job.id }
    }

    /// An entry without a job and a company is not kept.
    private var canSave: Bool { !job.role.trimmed.isEmpty || !job.company.trimmed.isEmpty }
    /// The text of this job in the CV. While the sheet is open only the assistant changes it.
    private var kept: String? { draft.resume.experience.first { $0.id == job.id }?.achievements }

    private var starters: [String] {
        ["cv.starter.team", "cv.starter.growth", "cv.starter.customers", "cv.starter.saving"].map(\.localized)
    }

    var body: some View {
        CVEntrySheet(title: "cv.job.title".localized, isNew: isNew, canSave: canSave) {
            isRemoved = true
            draft.resume.experience.removeAll { $0.id == job.id }
        } content: {
            CVField(title: "Посада".localized, placeholder: "Marketing Specialist", text: $job.role, field: .role, focus: $focus, identifier: "cv.field.role", content: .jobTitle) { focus = .company }
            CVField(title: "Компанія".localized, placeholder: "Company AG", text: $job.company, field: .company, focus: $focus, identifier: "cv.field.company", content: .organizationName) { focus = .place }
            CVField(title: "Місто".localized, placeholder: "Zürich", text: $job.location, field: .place, focus: $focus, identifier: "cv.field.place", content: .addressCity, submit: .done)
            CVPeriodPicker(text: $job.period, currentTitle: "cv.period.current.job".localized)
            CVTextBox(title: "Досягнення".localized, placeholder: "cv.results.placeholder".localized, text: $job.achievements, field: .details, focus: $focus,
                      identifier: "cv.textarea.results", lines: 4)
            if job.achievements.contains("…") {
                Label("cv.results.numbers".localized, systemImage: "number")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(JourneyVisual.primaryText)
                    .transition(.opacity)
            }
            FlowLayout(spacing: 8) {
                ForEach(starters, id: \.self) { starter in
                    CVChip(title: starter) {
                        let lines = job.achievements.trimmed
                        job.achievements = lines.isEmpty ? starter : lines + "\n" + starter
                        focus = .details
                    }
                }
            }
            if canSave, !job.achievements.trimmed.isEmpty {
                CVAssistantButton(title: "Покращити з AI".localized, job: .experience, assistant: assistant) {
                    focus = nil
                    assistant.run(.experience) {
                        // The sheet can be closed before the answer is there, so the answer goes into the CV.
                        let sent = job
                        draft.put(sent)
                        let better = try await APIClient.generateCVText(resume: draft.resume, target: .experience(id: sent.id))
                        guard draft.improve(sent, to: better) else { throw NSError(domain: "API", code: 409) }
                    }
                }
                .accessibilityIdentifier("cv.ai.experience")
            }
            if let before {
                CVUndoRow(text: "Досягнення оформлено у швейцарському стилі без нових фактів.".localized) {
                    withAnimation(.snappy) {
                        job.achievements = before
                        self.before = nil
                    }
                }
            }
        }
        .onChange(of: kept) { _, text in
            guard let text, text != job.achievements else { return }
            before = job.achievements
            withAnimation(.snappy) { job.achievements = text }
        }
        .cvAssistantQuestions(assistant, on: .sheet)
        .onAppear { assistant.host = .sheet }
        .onDisappear {
            assistant.host = .page
            if !isRemoved { draft.put(job) }
        }
    }
}

struct CVEducationSheet: View {
    @ObservedObject var draft: CVDraft
    @State var school: CVEducation
    @FocusState private var focus: CVFocus?
    @State private var isRemoved = false
    @State private var offers: [Institution] = []
    /// The name that has been chosen or left as it is. The list stays closed until it is changed.
    @State private var settled: String?
    private let isNew: Bool

    init(draft: CVDraft, school: CVEducation) {
        self.draft = draft
        _school = State(initialValue: school)
        isNew = !draft.resume.education.contains { $0.id == school.id }
    }

    private var degrees: [String] { ["cv.degree.bachelor", "cv.degree.master", "cv.degree.vocational", "cv.degree.course"].map(\.localized) }

    var body: some View {
        CVEntrySheet(title: "cv.school.title".localized, isNew: isNew, canSave: !school.school.trimmed.isEmpty || !school.degree.trimmed.isEmpty, top: offers.isEmpty ? nil : .school) {
            isRemoved = true
            draft.resume.education.removeAll { $0.id == school.id }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                CVField(title: "cv.school.degree".localized, placeholder: "cv.school.degree.placeholder".localized, text: $school.degree, field: .degree, focus: $focus, identifier: "cv.field.degree") { focus = .school }
                if school.degree.trimmed.isEmpty {
                    FlowLayout(spacing: 8) {
                        ForEach(degrees, id: \.self) { degree in
                            CVChip(title: degree) {
                                school.degree = degree + ", "
                                focus = .degree
                            }
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                CVField(title: "cv.school.name".localized, placeholder: "Universität Zürich", text: $school.school, field: .school, focus: $focus, identifier: "cv.field.school", submit: .done)
                if !offers.isEmpty {
                    CVInstitutionList(offers: offers, typed: school.school.trimmed) { settle(on: $0.written) } keep: { settle(on: school.school.trimmed) }
                        .transition(.opacity)
                }
            }
            .id(CVFocus.school)
            .task(id: search) { await look() }
            CVPeriodPicker(text: $school.period, hasMonths: false, currentTitle: "cv.period.current.school".localized, yearsAhead: 6)
            CVTextBox(title: "cv.school.details".localized, placeholder: "cv.school.details.placeholder".localized, text: $school.details, field: .details, focus: $focus,
                      identifier: "cv.textarea.details", lines: 2)
        }
        .task { await InstitutionCatalog.shared.prepare() }
        .onDisappear {
            guard !isRemoved else { return }
            var school = school
            school.degree = school.degree.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ", "))
            draft.put(school)
        }
    }

    /// What to look for: nothing unless the field is being typed in.
    private var search: String? { focus == .school && school.school != settled ? school.school : nil }

    private func look() async {
        guard let search else { return withAnimation(.snappy) { offers = [] } }
        // A short pause, so that fast typing does not start a search with every letter.
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled else { return }
        let found = await InstitutionCatalog.shared.matches(search)
        guard !Task.isCancelled else { return }
        withAnimation(.snappy) { offers = found }
    }

    private func settle(on name: String) {
        settled = name
        school.school = name
        focus = nil
        withAnimation(.snappy) { offers = [] }
    }
}
