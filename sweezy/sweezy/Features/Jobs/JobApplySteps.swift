import SwiftUI

enum JobApplyFocus: Hashable { case letter, name, email, phone }

// MARK: - 1. The CV

struct JobApplyCVStep: View {
    @ObservedObject var store: JobsStore
    @ObservedObject var model: JobApplyModel
    @ObservedObject var assistant: CVAssistant
    let design: CVDesign
    let read: () -> Void
    let edit: (CVStep) -> Void

    /// Only what one can still do something about.
    private var rows: [JobFit.Row] {
        Array((store.fit(for: model.job)?.rows ?? []).filter { $0.fix != nil && [.missing, .almost].contains($0.state) }.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("jobs.apply.cv.title".localized).jobsTitle(30)
            if !model.hasContact {
                JobNote(icon: "person.crop.circle.badge.exclamationmark", text: "jobs.apply.cv.contact".localized, isWarning: true)
            }
            JobPaper(content: model.content(design: design), open: read)
            Button { edit(.person) } label: { JobSecondLabel(title: "jobs.apply.cv.edit".localized, icon: "pencil") }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                .accessibilityIdentifier("jobs.apply.cv.edit")
            if model.needsTranslation, store.resume != nil { translation }
            JobApplyProfileCard(model: model)
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("jobs.apply.cv.better".localized)
                        .jobsFont(19, .heavy, relativeTo: .headline)
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    JobFitRows(store: store, rows: rows, openCV: edit)
                }
                .padding(18)
                .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            }
        }
    }

    private var translation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("jobs.apply.cv.language".localized)
                .jobsFont(18, .heavy, relativeTo: .headline)
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            CVAssistantButton(title: "jobs.apply.cv.translate".localized, job: .translation, assistant: assistant) {
                assistant.run(.translation) {
                    let source = store.draft.resume
                    let german = try await store.service.translateCV(source)
                    guard store.draft.keep(german: german, of: source) else { throw NSError(domain: "API", code: 409) }
                    store.objectWillChange.send()
                }
            }
            .accessibilityIdentifier("jobs.apply.cv.translate")
        }
        .jobsCard(radius: 26, padding: 16)
    }
}

/// The first page of the CV, exactly as it goes out.
private struct JobPaper: View {
    let content: CVPageContent
    let open: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Button(action: open) {
            ZStack {
                RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color(uiColor: content.design.accent.color))
                Group {
                    if let image { Image(uiImage: image).resizable().interpolation(.high) } else { Color.white }
                }
                .aspectRatio(CVPageLayout.size.width / CVPageLayout.size.height, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
                .padding(.vertical, 24)
            }
            .frame(height: 350)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundColor(JourneyVisual.lime)
                    .frame(width: 44, height: 44)
                    .background(Color.black.opacity(0.88), in: Circle())
                    .padding(14)
            }
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.985, hapticStyle: .light))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("cv.paper.open".localized)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("jobs.apply.paper")
        .task(id: content) {
            let content = content
            let fresh = await Task.detached(priority: .userInitiated) { CVPageDesigner.layout(content).image(page: 0, scale: 2) }.value
            if !Task.isCancelled { image = fresh }
        }
    }
}

/// What the assistant would write about the person for this vacancy. Read first, used only on request.
struct JobApplyProfileCard: View {
    @ObservedObject var model: JobApplyModel

    var body: some View {
        if let profile = model.kit?.cvSummary.trimmed, !profile.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("jobs.apply.profile.title".localized)
                    .jobsFont(18, .heavy, relativeTo: .headline)
                    .foregroundColor(JourneyVisual.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text(profile)
                    .jobsFont(16)
                    .lineSpacing(3)
                    .foregroundColor(JourneyVisual.primaryText)
                    .textSelection(.enabled)
                Toggle(isOn: $model.usesProfile.animation(.snappy)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("jobs.apply.profile.use".localized).jobsFont(16, .bold).foregroundColor(JourneyVisual.primaryText)
                        Text("jobs.apply.profile.once".localized).jobsFont(14, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
                    }
                }
                .tint(JourneyVisual.accentStrong)
                .frame(minHeight: 44)
                .accessibilityIdentifier("jobs.apply.profile")
            }
            .fixedSize(horizontal: false, vertical: true)
            .jobsCard(radius: 26, padding: 16)
        }
    }
}

// MARK: - 2. The letter

struct JobApplyLetterStep: View {
    @ObservedObject var model: JobApplyModel
    var focus: FocusState<JobApplyFocus?>.Binding
    let write: () -> Void
    @State private var selection: TextSelection?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("jobs.apply.letter.title".localized).jobsTitle(30)
            if model.isLetterOff {
                JobNote(icon: "checkmark.circle.fill", text: "jobs.apply.letter.off".localized)
            } else {
                languages
                writeButton
                if !model.gaps.isEmpty { gapsCard }
                field
                if model.isLetterTooLong { CVProblemText(text: "api.error.code.letter_too_long".localized) }
                if !model.advice.isEmpty { advice }
                JobApplyProfileCard(model: model)
            }
        }
    }

    private var languages: some View {
        HStack(spacing: 8) {
            ForEach(JobLetter.languages, id: \.self) { code in
                JobChoice(title: code.uppercased(), isOn: model.language == code) { withAnimation(.snappy) { model.language = code } }
                    .accessibilityLabel(Locale(identifier: AppLanguage.current.rawValue).localizedString(forLanguageCode: code) ?? code)
                    .accessibilityIdentifier("jobs.apply.language.\(code)")
            }
        }
        .disabled(model.isWriting)
    }

    private var writeButton: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: write) {
                HStack(spacing: 12) {
                    Group {
                        if model.isWriting { ProgressView().tint(JourneyVisual.lime) } else { Image(systemName: "sparkles").foregroundColor(JourneyVisual.lime) }
                    }
                    .frame(width: 24)
                    Text((model.isWriting ? "jobs.apply.letter.working" : model.kit == nil ? "jobs.apply.letter.ai" : "jobs.apply.letter.ai_again").localized)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .jobsFont(17, .heavy, relativeTo: .headline)
                .foregroundColor(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(PaperworkStyle.ink, in: RoundedRectangle(cornerRadius: 29, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 29, style: .continuous))
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
            .disabled(model.isWriting)
            .accessibilityIdentifier("jobs.apply.letter.ai")
            FreeUsesBadge(feature: "career_kit", limit: 3) { model.showsPaywall = true }
            if let problem = model.letterProblem { CVProblemText(text: problem) }
        }
    }

    private var field: some View {
        TextEditor(text: $model.letter, selection: $selection)
            .jobsFont(17)
            .lineSpacing(3)
            .foregroundColor(JourneyVisual.primaryText)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .focused(focus, equals: .letter)
            .frame(minHeight: 220)
            .overlay(alignment: .topLeading) {
                if model.letter.isEmpty {
                    Text("jobs.apply.letter.placeholder".localized)
                        .jobsFont(17)
                        .foregroundColor(JourneyVisual.secondaryText)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(12)
            .cvBox(isFocused: focus.wrappedValue == .letter, cornerRadius: 26)
            .disabled(model.isWriting)
            .accessibilityLabel("jobs.apply.step.letter".localized)
            .accessibilityHint("jobs.apply.letter.placeholder".localized)
            .accessibilityIdentifier("jobs.apply.letter")
    }

    /// Each open place as a button that jumps to it and selects it, so that one can type at once.
    private var gapsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("jobs.apply.gaps.title".localized, systemImage: "pencil.line")
                .jobsFont(17, .heavy, relativeTo: .headline)
                .foregroundColor(.black)
            FlowLayout(spacing: 8) {
                ForEach(model.gaps, id: \.self) { gap in
                    Button { jump(to: gap) } label: {
                        Text(gap)
                            .jobsFont(16, .bold, relativeTo: .subheadline)
                            .foregroundColor(.white)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .background(Color.black, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
                    .accessibilityIdentifier("jobs.apply.gap")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(JourneyVisual.lime, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func jump(to gap: String) {
        guard let range = model.letter.range(of: "[\(gap)]") else { return }
        focus.wrappedValue = .letter
        selection = TextSelection(range: range)
    }

    private var advice: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("jobs.apply.letter.advice".localized, systemImage: "lightbulb.fill")
                .jobsFont(18, .heavy, relativeTo: .headline)
                .foregroundColor(JourneyVisual.primaryText)
            ForEach(model.advice, id: \.self) { item in
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).jobsFont(16, .bold).foregroundColor(JourneyVisual.primaryText)
                    Text(item.advice).jobsFont(15, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
        .jobsCard(radius: 26, padding: 16)
    }
}

// MARK: - 3. Sending

struct JobApplySendStep: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ObservedObject var store: JobsStore
    @ObservedObject var model: JobApplyModel
    @ObservedObject var assistant: CVAssistant
    var focus: FocusState<JobApplyFocus?>.Binding
    let isFileSaved: Bool
    let saveFile: () -> Void
    let go: (JobApplyModel.Step) -> Void
    let edit: () -> Void
    @State private var copied: String?

    private var person: CVPersonal { store.draft.resume.personal }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text((model.way == .inApp ? "jobs.apply.send" : "jobs.apply.ready").localized).jobsTitle(30)
            if let obstacle = model.obstacle {
                JobNote(icon: "exclamationmark.triangle.fill", text: obstacle, isWarning: true)
            }
            checklist
            switch model.way {
            case .inApp: contacts
            case .email(let address): mail(address)
            case .form, .website: form
            case .notYet, .nowhere: JobNote(icon: "clock.fill", text: model.way.explanation)
            }
            if let problem = model.sendProblem ?? assistant.problem(with: .file) { CVProblemText(text: problem) }
            if model.way != .inApp {
                Label("jobs.detail.never_pay".localized, systemImage: "exclamationmark.shield")
                    .jobsFont(14, .semibold, relativeTo: .footnote)
                    .foregroundColor(JourneyVisual.secondaryText)
            }
        }
    }

    // MARK: What goes out

    private struct Check: Identifiable {
        let id: String
        let title: String
        var note: String?
        let isDone: Bool
        let tap: () -> Void
    }

    private var checks: [Check] {
        let wanted = model.job.apply_documents
        func note(_ rule: String?) -> String? {
            rule == "required" ? "jobs.apply.check.required".localized : rule == "optional" ? "jobs.apply.check.optional".localized : nil
        }
        var list = [Check(id: "cv", title: "jobs.apply.check.cv".localized, note: note(wanted?.cv), isDone: model.hasContact) { go(.cv) }]
        if !model.isLetterOff {
            list.append(Check(id: "letter", title: "jobs.apply.check.letter".localized, note: note(wanted?.cover_letter), isDone: model.hasLetter && model.gaps.isEmpty) { go(.letter) })
        }
        if ["required", "optional"].contains(wanted?.photo ?? "") {
            list.append(Check(id: "photo", title: "jobs.apply.check.photo".localized, note: note(wanted?.photo), isDone: store.draft.photo != nil, tap: edit))
        }
        if wanted?.phone == "required" {
            list.append(Check(id: "phone", title: "jobs.apply.check.phone".localized, note: note(wanted?.phone), isDone: !person.phone.trimmed.isEmpty, tap: edit))
        }
        return list
    }

    private var checklist: some View {
        VStack(spacing: 0) {
            ForEach(checks) { item in
                Button(action: item.tap) {
                    HStack(spacing: 13) {
                        Image(systemName: item.isDone ? "checkmark" : "minus")
                            .font(.system(size: 14, weight: .black))
                            .foregroundColor(item.isDone ? .black : JourneyVisual.secondaryText)
                            .frame(width: 32, height: 32)
                            .background(item.isDone ? JourneyVisual.lime : JourneyVisual.softSurface, in: Circle())
                        let words = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
                        words {
                            Text(item.title).jobsFont(17, .bold).foregroundColor(JourneyVisual.primaryText).multilineTextAlignment(.leading)
                            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                            if let note = item.note { Text(note).jobsFont(14, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText) }
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").jobsFont(12, .bold, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText)
                    }
                    .frame(minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityValue((item.isDone ? "jobs.apply.check.done" : "jobs.apply.check.missing").localized)
                if item.id != checks.last?.id || questions != nil { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
            }
            if let questions {
                Text(questions)
                    .jobsFont(15, .medium, relativeTo: .subheadline)
                    .foregroundColor(JourneyVisual.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(JourneyVisual.elevatedSurface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
    }

    private var questions: String? {
        guard let count = model.job.apply_documents?.questions, count > 0 else { return nil }
        return "jobs.apply.check.questions".localized(with: count)
    }

    // MARK: Inside Sweezy

    private var contacts: some View {
        VStack(alignment: .leading, spacing: 14) {
            box("jobs.apply.contact.name", $model.form.name, .name, keyboard: .default, content: .name)
            box("jobs.apply.contact.email", $model.form.email, .email, keyboard: .emailAddress, content: .emailAddress)
            box("jobs.apply.contact.phone", $model.form.phone, .phone, keyboard: .phonePad, content: .telephoneNumber)
            Toggle(isOn: $model.hasConsent) {
                Text("jobs.apply.consent".localized(with: model.job.company?.trimmed ?? "")).jobsFont(16, .bold).foregroundColor(JourneyVisual.primaryText)
            }
            .tint(JourneyVisual.accentStrong)
            .frame(minHeight: 48)
            .accessibilityIdentifier("jobs.apply.consent")
            Text("jobs.apply.consent.note".localized)
                .jobsFont(14, .medium, relativeTo: .footnote)
                .foregroundColor(JourneyVisual.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
        .jobsCard(radius: 26, padding: 16)
    }

    private func box(_ title: String, _ text: Binding<String>, _ field: JobApplyFocus, keyboard: UIKeyboardType, content: UITextContentType) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.localized).jobsFont(14, .semibold, relativeTo: .footnote).foregroundColor(JourneyVisual.secondaryText).accessibilityHidden(true)
            TextField("", text: text)
                .jobsFont(18, .semibold)
                .foregroundColor(JourneyVisual.primaryText)
                .keyboardType(keyboard)
                .textContentType(content)
                .textInputAutocapitalization(field == .name ? .words : .never)
                .autocorrectionDisabled()
                .focused(focus, equals: field)
                .submitLabel(.done)
                .padding(.horizontal, 16)
                .frame(minHeight: 54)
                .cvBox(isFocused: focus.wrappedValue == field)
                .accessibilityLabel(title.localized)
                .accessibilityIdentifier("jobs.apply.\(field)")
        }
    }

    // MARK: By mail

    private func mail(_ address: String) -> some View {
        let mail = model.mail
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "envelope.fill").jobsFont(16, .bold).foregroundColor(.black).frame(width: 40, height: 40).background(JourneyVisual.lime, in: Circle())
                Text(verbatim: address).jobsFont(16, .bold).foregroundColor(JourneyVisual.primaryText).textSelection(.enabled)
            }
            if !JobMailComposer.canSend { JobNote(icon: "info.circle.fill", text: "jobs.apply.mail.no_account".localized) }
            Text(verbatim: mail.subject).jobsFont(17, .heavy).foregroundColor(JourneyVisual.primaryText)
            Text(verbatim: mail.body).jobsFont(15, .medium, relativeTo: .subheadline).lineSpacing(3).foregroundColor(JourneyVisual.secondaryText)
            FlowLayout(spacing: 7) {
                JobTag(text: "jobs.apply.check.cv".localized, icon: "paperclip")
                if model.hasLetter { JobTag(text: "jobs.apply.check.letter".localized, icon: "paperclip") }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .jobsCard(radius: 26, padding: 16)
        .accessibilityIdentifier("jobs.apply.mail.preview")
    }

    // MARK: On the page of the employer

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("jobs.apply.form.data".localized)
                .jobsFont(20, .heavy, relativeTo: .headline)
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            tool("jobs.apply.form.save", detail: "jobs.apply.form.hint".localized, icon: isFileSaved ? "checkmark" : "square.and.arrow.down", id: "jobs.apply.form.save", isDone: isFileSaved, action: saveFile)
            if model.hasLetter {
                tool("jobs.apply.form.copy_letter", icon: copied == "letter" ? "checkmark" : "doc.on.doc", id: "jobs.apply.form.copy_letter", isDone: copied == "letter") {
                    if model.gaps.isEmpty { copy(model.letter, "letter") }
                }
                .disabled(!model.gaps.isEmpty)
            }
            ForEach([("name", model.form.name), ("email", model.form.email), ("phone", model.form.phone)].filter { !$0.1.trimmed.isEmpty }, id: \.0) { id, value in
                Button { copy(value, id) } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: value).jobsFont(17, .semibold).foregroundColor(JourneyVisual.primaryText).multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: copied == id ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                            .jobsFont(15, .bold)
                            .foregroundColor(copied == id ? JourneyVisual.accentStrong : JourneyVisual.secondaryText)
                    }
                    .padding(.horizontal, 6)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                    .overlay(alignment: .bottom) { Rectangle().fill(JourneyVisual.hairline).frame(height: 1) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("jobs.apply.form.copy".localized + ": " + value)
                .accessibilityIdentifier("jobs.apply.copy.\(id)")
            }
        }
    }

    private func tool(_ title: String, detail: String? = nil, icon: String, id: String, isDone: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .contentTransition(.symbolEffect(.replace))
                    .jobsFont(17, .bold)
                    .foregroundColor(.black)
                    .frame(width: 46, height: 46)
                    .background(JourneyVisual.lime, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text((isDone && detail == nil ? "jobs.apply.form.copied" : title).localized).jobsFont(17, .heavy).foregroundColor(JourneyVisual.primaryText)
                    if let detail { Text(detail).jobsFont(14, .medium, relativeTo: .subheadline).foregroundColor(JourneyVisual.secondaryText) }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .jobsCard(radius: 26, padding: 14)
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        .accessibilityIdentifier(id)
    }

    private func copy(_ text: String, _ id: String) {
        UIPasteboard.general.string = text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(notification: .announcement, argument: "jobs.apply.form.copied".localized)
        withAnimation(.snappy) { copied = id }
        Task {
            try? await Task.sleep(for: .seconds(2))
            if copied == id { withAnimation(.snappy) { copied = nil } }
        }
    }
}

// MARK: - The end

struct JobApplyDoneView: View {
    let done: JobApplyModel.Done
    let company: String?
    let hasList: Bool
    let openReport: () -> Void
    let openMine: () -> Void
    let close: () -> Void

    private var title: String {
        switch done {
        case .sent: return "jobs.apply.done.sent".localized
        case .handedToMail: return "jobs.apply.done.mail".localized
        case .noted: return "jobs.apply.done.noted".localized
        }
    }

    private var text: String {
        switch done {
        case .sent: return company?.trimmed.isEmpty == false ? "jobs.apply.done.sent.text".localized(with: company?.trimmed ?? "") : "jobs.apply.done.sent.plain".localized
        case .handedToMail: return "jobs.apply.done.mail.text".localized
        case .noted: return "jobs.apply.done.noted.text".localized
        }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 20) {
                PaperworkMascot(pose: .celebrate, size: 210)
                    .background { Circle().fill(JourneyVisual.lime).frame(width: 196, height: 196) }
                    .padding(.top, 54)
                    .paperworkPops(after: 0.05)
                VStack(spacing: 10) {
                    Text(title).jobsTitle(32).multilineTextAlignment(.center)
                    Text(text)
                        .jobsFont(17, .medium)
                        .foregroundColor(JourneyVisual.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("jobs.apply.done")
                Button(action: openReport) {
                    HStack(spacing: 12) {
                        Image(systemName: "list.clipboard.fill").jobsFont(17, .bold).foregroundColor(JourneyVisual.primaryText)
                        Text("jobs.apply.done.report".localized).jobsFont(16, .bold).foregroundColor(JourneyVisual.primaryText).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").jobsFont(13, .bold).foregroundColor(JourneyVisual.secondaryText)
                    }
                    .jobsCard(radius: 24, padding: 16)
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                .accessibilityIdentifier("jobs.apply.done.report")
            }
            .padding(.horizontal, Editorial.pagePadding)
            .padding(.bottom, 20)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if hasList {
                    Button(action: openMine) { JobMainLabel(title: "jobs.apply.done.mine".localized) }
                        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .medium))
                        .accessibilityIdentifier("jobs.apply.done.mine")
                }
                Button(action: close) { JobSecondLabel(title: "common.close".localized) }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.97, hapticStyle: .light))
                    .accessibilityIdentifier("jobs.apply.done.close")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(JourneyVisual.pageBackground.ignoresSafeArea(edges: .bottom))
        }
    }
}
