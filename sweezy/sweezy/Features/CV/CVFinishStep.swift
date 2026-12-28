import SwiftUI

/// The finished CV: how it looks, in which language, and what would make it stronger.
struct CVFinishStep: View {
    @ObservedObject var draft: CVDraft
    @ObservedObject var assistant: CVAssistant
    @Binding var design: CVDesign
    @Binding var language: CVDocumentLanguage
    let content: CVPageContent
    let open: () -> Void
    let go: (CVStep) -> Void
    @State private var isCopied = false

    private var completion: Int { CareerProfileSnapshot(resume: draft.resume).completion }
    /// Mostly empty: what to write comes before how it looks.
    private var isJustBegun: Bool { completion < 50 || !draft.resume.hasNameAndContact }

    /// What employers look for and do not find yet.
    private var missing: [(title: String, step: CVStep)] {
        let cv = draft.resume
        var list: [(String, CVStep)] = []
        if cv.personal.fullName.trimmed.isEmpty { list.append(("Повне ім'я".localized, .person)) }
        if cv.personal.title.trimmed.isEmpty { list.append(("Бажана посада".localized, .person)) }
        if cv.personal.email.trimmed.isEmpty, cv.personal.phone.trimmed.isEmpty { list.append(("Контакти".localized, .person)) }
        if cv.personal.location.trimmed.isEmpty { list.append(("Місто".localized, .person)) }
        if cv.experience.isEmpty { list.append(("Досвід".localized, .experience)) }
        if cv.experience.contains(where: { $0.achievements.contains("…") }) { list.append(("cv.missing.numbers".localized, .experience)) }
        if cv.education.isEmpty { list.append(("Освіта".localized, .education)) }
        if CareerProfileSnapshot(resume: cv).normalizedSkills.count < 3 { list.append(("Навички".localized, .skills)) }
        if cv.languages.isEmpty { list.append(("Мови".localized, .skills)) }
        if cv.personal.summary.trimmed.count < 40 { list.append(("Профіль".localized, .profile)) }
        // Optional, so it comes last.
        if draft.photo == nil { list.append(("Фото".localized, .person)) }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            heading
            if isJustBegun { missingCard }
            languageSwitch
            if language == .german, !draft.isTranslated, CVLocalTerms.needsTranslation(draft.resume) { translationCard }
            CVPaperDesk(content: content, open: open)
                .frame(height: 470)
                .accessibilityIdentifier("cv.preview.card")
            templates
            if design.template != .plain { colours }
            if !isJustBegun, !missing.isEmpty { missingCard }
            copyButton
            if Sales.isOpen, let left = assistant.left {
                Text("cv.free.note".localized(with: "\(left)"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(JourneyVisual.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let problem = assistant.problem(with: .file) { CVProblemText(text: problem) }
        }
    }

    private var heading: some View {
        HStack(alignment: .center, spacing: 0) {
            CVStepTitle(text: (isJustBegun ? "cv.finish.begun" : completion >= 80 ? "cv.finish.ready" : "cv.finish.almost").localized)
            Spacer(minLength: 8)
            PaperworkMascot(pose: completion >= 80 && !isJustBegun ? .celebrate : .documents, size: 92).paperworkPops(after: 0.2)
        }
        .frame(minHeight: 92)
    }

    // MARK: Language

    private var languageSwitch: some View {
        HStack(spacing: 4) {
            languageButton(.german, title: "Deutsch")
            languageButton(.ukrainian, title: "Українська")
        }
        .padding(4)
        .background(JourneyVisual.softSurface, in: Capsule())
        .overlay { Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
    }

    private func languageButton(_ value: CVDocumentLanguage, title: String) -> some View {
        Button { withAnimation(.snappy) { language = value } } label: {
            Text(verbatim: title)
                .font(.system(size: 16, weight: .heavy))
                .foregroundColor(language == value ? JourneyVisual.pageBackground : JourneyVisual.primaryText)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(language == value ? JourneyVisual.primaryText : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(language == value ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("cv.language.\(value.rawValue)")
    }

    private var translationCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("cv.translate.note".localized)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            CVAssistantButton(title: "cv.translate".localized, job: .translation, assistant: assistant) {
                assistant.run(.translation) {
                    let source = draft.resume
                    let german = try await APIClient.translateCVToGerman(resume: source)
                    guard draft.keep(german: german, of: source) else { throw NSError(domain: "API", code: 409) }
                }
            }
            .accessibilityIdentifier("cv.translate")
        }
        .padding(18)
        .cvBox(cornerRadius: 26)
        .transition(.opacity)
    }

    // MARK: Look

    private var templates: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(CVTemplate.allCases) { template in
                CVTemplateThumbnail(content: thumbnail(template), title: "cv.template.\(template.rawValue)".localized, isSelected: design.template == template) {
                    withAnimation(.snappy) { design.template = template }
                }
                .accessibilityIdentifier("cv.template.\(template.rawValue)")
            }
        }
    }

    private func thumbnail(_ template: CVTemplate) -> CVPageContent {
        var content = content
        content.design.template = template
        return content
    }

    private var colours: some View {
        HStack(spacing: 4) {
            ForEach(CVAccent.allCases) { accent in
                Button { withAnimation(.snappy) { design.accent = accent } } label: {
                    Circle()
                        .fill(Color(uiColor: accent.color))
                        .frame(width: 32, height: 32)
                        .padding(4)
                        .overlay { Circle().strokeBorder(design.accent == accent ? JourneyVisual.primaryText : Color.clear, lineWidth: 2.5) }
                        .frame(width: 46, height: 46)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.9, hapticStyle: .light))
                .accessibilityLabel("cv.accent.\(accent.rawValue)".localized)
                .accessibilityAddTraits(design.accent == accent ? [.isButton, .isSelected] : .isButton)
            }
            Spacer(minLength: 8)
            if draft.photo != nil {
                Toggle(isOn: $design.showsPhoto.animation(.snappy)) {
                    Text("Фото".localized).font(.system(size: 16, weight: .bold)).foregroundColor(JourneyVisual.primaryText)
                }
                .tint(JourneyVisual.accentStrong)
                .fixedSize()
            }
        }
        .padding(.leading, -7)
    }

    // MARK: More

    private var missingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            CVGroupTitle(text: (isJustBegun ? "cv.missing.first" : "cv.missing").localized)
            FlowLayout(spacing: 8) {
                ForEach(missing, id: \.title) { item in
                    CVChip(title: item.title) { go(item.step) }
                }
            }
        }
        .padding(.top, 6)
    }

    private var copyButton: some View {
        Button {
            UIPasteboard.general.string = CVDocumentFormatter().text(from: content.resume, language: language)
            withAnimation(.snappy) { isCopied = true }
            Task {
                try? await Task.sleep(for: .seconds(2))
                withAnimation(.snappy) { isCopied = false }
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace))
                Text((isCopied ? "Скопійовано!" : "Копіювати для онлайн-форми").localized)
                Spacer(minLength: 0)
            }
            .font(.system(size: 16, weight: .heavy))
            .foregroundColor(JourneyVisual.primaryText)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 56)
            .overlay { Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
            .contentShape(Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .accessibilityIdentifier("cv.copy")
    }
}
