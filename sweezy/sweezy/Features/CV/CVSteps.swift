import PhotosUI
import SwiftUI

// MARK: - 1. The person

struct CVPersonStep: View {
    @ObservedObject var draft: CVDraft
    var focus: FocusState<CVFocus?>.Binding
    let country: ResidenceCountry
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var isPreparingPhoto = false
    @State private var photoFailed = false

    private var cityHint: String {
        switch country {
        case .switzerland: return "Zürich, ZH"
        case .germany: return "Berlin"
        case .austria: return "Wien"
        }
    }

    private var phoneHint: String {
        switch country {
        case .switzerland: return "+41 79 123 45 67"
        case .germany: return "+49 151 12345678"
        case .austria: return "+43 660 1234567"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CVStepTitle(text: "cv.person.title".localized)
            photoRow
            VStack(alignment: .leading, spacing: 10) {
                CVField(title: "Повне ім'я".localized, placeholder: "Olena Kovalenko", text: $draft.resume.personal.fullName, field: .name, focus: focus,
                        identifier: "cv.field.name", content: .name) { focus.wrappedValue = .title }
                if draft.resume.personal.fullName.hasCyrillic {
                    let latin = PassportSpelling.latin(draft.resume.personal.fullName.trimmed)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("cv.name.latin".localized)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        CVChip(title: latin, icon: "arrow.right") { withAnimation(.snappy) { draft.resume.personal.fullName = latin } }
                            .accessibilityIdentifier("cv.name.latin")
                    }
                    .transition(.opacity)
                }
            }
            CVField(title: "Бажана посада".localized, placeholder: "Marketing Manager", text: $draft.resume.personal.title, field: .title, focus: focus,
                    identifier: "cv.field.title", content: .jobTitle) { focus.wrappedValue = .city }
            CVField(title: "Місто".localized, placeholder: cityHint, text: $draft.resume.personal.location, field: .city, focus: focus,
                    identifier: "cv.field.city", content: .addressCity) { focus.wrappedValue = .phone }
            CVGroupTitle(text: "Контакти".localized).padding(.top, 10)
            CVField(title: "Телефон".localized, placeholder: phoneHint, text: $draft.resume.personal.phone, field: .phone, focus: focus,
                    identifier: "cv.field.phone", keyboard: .phonePad, content: .telephoneNumber,
                    isDone: draft.resume.personal.phone.filter(\.isNumber).count >= 9)
            CVField(title: "Email", placeholder: "olena@example.com", text: $draft.resume.personal.email, field: .email, focus: focus,
                    identifier: "cv.field.email", keyboard: .emailAddress, content: .emailAddress,
                    isDone: draft.resume.personal.email.trimmed.wholeMatch(of: /[^@\s]+@[^@\s]+\.[^@\s]{2,}/) != nil) { focus.wrappedValue = .link }
            CVField(title: "cv.link".localized, placeholder: "linkedin.com/in/olena", text: $draft.resume.link, field: .link, focus: focus,
                    identifier: "cv.field.link", keyboard: .URL, content: .URL, submit: .done)
        }
        .animation(.snappy, value: draft.resume.personal.fullName.hasCyrillic)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            Task {
                isPreparingPhoto = true
                let data = try? await item.loadTransferable(type: Data.self)
                if let data, await draft.setPhoto(data) { photoFailed = false } else { photoFailed = true }
                isPreparingPhoto = false
                pickedPhoto = nil
            }
        }
        .alert("chat.photo.unreadable".localized, isPresented: $photoFailed) { Button("common.ok".localized) {} }
    }

    private var photoRow: some View {
        let photo = draft.photo, isPreparing = isPreparingPhoto
        return HStack(spacing: 16) {
            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                HStack(spacing: 16) {
                    ZStack {
                        if let photo {
                            Image(uiImage: photo).resizable().scaledToFill()
                        } else {
                            Circle().fill(JourneyVisual.softSurface)
                            Image(systemName: "camera.fill").font(.system(size: 26, weight: .bold)).foregroundColor(JourneyVisual.primaryText)
                        }
                        if isPreparing { ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.45)) }
                    }
                    .frame(width: 88, height: 88)
                    .cropped(to: Circle())
                    .padding(5)
                    .overlay { Circle().strokeBorder(photo == nil ? JourneyVisual.softBorder : JourneyVisual.lime, lineWidth: 3) }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: photo == nil ? "plus" : "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .black))
                            .foregroundColor(.black)
                            .frame(width: 32, height: 32)
                            .background(JourneyVisual.lime, in: Circle())
                            .overlay { Circle().strokeBorder(JourneyVisual.pageBackground, lineWidth: 3) }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text((photo == nil ? "Додай фото профілю" : "Змінити фото").localized)
                            .font(.system(size: 18, weight: .heavy))
                            .foregroundColor(JourneyVisual.primaryText)
                        Text((photo == nil ? "cv.photo.note" : "cv.photo.ready").localized)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(JourneyVisual.secondaryText)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("cv.photo")
            if photo != nil {
                Button { withAnimation(.snappy) { draft.removePhoto() } } label: {
                    Image(systemName: "trash").font(.system(size: 16, weight: .bold)).foregroundColor(JourneyVisual.secondaryText).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("cv.photo.remove".localized)
            }
        }
    }
}

// MARK: - 2. and 3. Jobs and schools

struct CVExperienceStep: View {
    @ObservedObject var draft: CVDraft
    let edit: (CVExperience) -> Void

    private var jobs: [CVExperience] { draft.resume.experience }
    private var years: Int { CVPeriod.years(in: jobs.compactMap { CVPeriod($0.period) }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                CVStepTitle(text: "Досвід роботи".localized)
                if years > 0 {
                    LimeMark(text: "\(years) \(CVYears.word(years))").font(.system(size: 17, weight: .heavy)).fixedSize()
                }
            }
            if jobs.isEmpty {
                CVFirstEntryCard(title: "cv.jobs.first".localized, note: "cv.jobs.first.note".localized, pose: .documents) { edit(CVExperience()) }
                    .accessibilityIdentifier("cv.jobs.add")
            } else {
                VStack(spacing: 0) {
                    ForEach(jobs) { job in
                        CVTimelineRow(
                            period: CVPeriod(job.period)?.text(present: "cv.period.now".localized) ?? job.period,
                            title: job.role.trimmed.isEmpty ? job.company : job.role,
                            place: [job.role.trimmed.isEmpty ? "" : job.company.trimmed, job.location.trimmed].filter { !$0.isEmpty }.joined(separator: " · "),
                            details: job.achievements.bulletLines.joined(separator: " · "),
                            isLast: job.id == jobs.last?.id
                        ) { edit(job) }
                    }
                }
                CVAddButton(title: "cv.jobs.more".localized) { edit(CVExperience()) }
                    .accessibilityIdentifier("cv.jobs.add")
            }
        }
        .animation(.snappy, value: jobs)
    }
}

struct CVEducationStep: View {
    @ObservedObject var draft: CVDraft
    let edit: (CVEducation) -> Void

    private var schools: [CVEducation] { draft.resume.education }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CVStepTitle(text: "cv.education.title".localized)
            if schools.isEmpty {
                CVFirstEntryCard(title: "cv.education.first".localized, note: "cv.education.first.note".localized, pose: .guide) { edit(CVEducation()) }
                    .accessibilityIdentifier("cv.education.add")
            } else {
                VStack(spacing: 0) {
                    ForEach(schools) { school in
                        CVTimelineRow(
                            period: CVPeriod(school.period)?.text(present: "cv.period.now".localized) ?? school.period,
                            title: school.degree.trimmed.isEmpty ? school.school : school.degree,
                            place: school.degree.trimmed.isEmpty ? "" : school.school.trimmed,
                            details: school.details.trimmed,
                            isLast: school.id == schools.last?.id
                        ) { edit(school) }
                    }
                }
                CVAddButton(title: "cv.education.more".localized) { edit(CVEducation()) }
                    .accessibilityIdentifier("cv.education.add")
            }
        }
        .animation(.snappy, value: schools)
    }
}

enum CVYears {
    static func word(_ years: Int) -> String {
        switch AppLanguage.current {
        case .uk: return CVProfileDraft.yearWord(years)
        case .de: return years == 1 ? "Jahr" : "Jahre"
        case .en: return years == 1 ? "year" : "years"
        }
    }
}

// MARK: - 4. Skills and languages

struct CVSkillsStep: View {
    @ObservedObject var draft: CVDraft
    var focus: FocusState<CVFocus?>.Binding
    @State private var typed = ""
    @State private var otherLanguage = ""
    @State private var asksOtherLanguage = false

    private var titles: [String] { [draft.resume.personal.title] + draft.resume.experience.map(\.role) }
    private var offers: [CVSkillCatalog.Skill] { Array(CVSkillCatalog.current.suggestions(for: titles, without: draft.resume.skills).prefix(9)) }
    private var languagesLeft: [String] {
        let taken = Set(draft.resume.languages.compactMap { CVLanguageCatalog.code(for: $0.name) })
        return CVLanguageCatalog.offered.filter { !taken.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CVStepTitle(text: "Навички та мови".localized)
            skills
            CVGroupTitle(text: "Мови".localized).padding(.top, 12)
            languages
        }
        .alert("cv.language.other".localized, isPresented: $asksOtherLanguage) {
            TextField("cv.language.name".localized, text: $otherLanguage)
            Button("Скасувати".localized, role: .cancel) { otherLanguage = "" }
            Button("cv.add".localized) {
                let name = otherLanguage.trimmed
                otherLanguage = ""
                if !name.isEmpty { addLanguage(name) }
            }
        }
    }

    @ViewBuilder private var skills: some View {
        if !draft.resume.skills.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(draft.resume.skills, id: \.self) { skill in
                    CVChip(title: skill, isChosen: true) { withAnimation(.snappy) { draft.resume.skills.removeAll { $0 == skill } } }
                        .accessibilityHint("cv.remove".localized(with: skill))
                }
            }
        }
        HStack(spacing: 10) {
            TextField("", text: $typed, prompt: Text("cv.skills.type".localized).foregroundColor(JourneyVisual.secondaryText.opacity(0.7)))
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(JourneyVisual.primaryText)
                .focused(focus, equals: .skill)
                .submitLabel(.done)
                .onSubmit {
                    let hadText = !typed.trimmed.isEmpty
                    addTyped()
                    if hadText { focus.wrappedValue = .skill }
                }
                .onChange(of: typed) { _, text in if text.contains(",") { addTyped() } }
                .accessibilityIdentifier("cv.field.skill")
            Button(action: addTyped) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .black))
                    .foregroundColor(.black)
                    .frame(width: 42, height: 42)
                    .background(JourneyVisual.lime.opacity(typed.trimmed.isEmpty ? 0.35 : 1), in: Circle())
            }
            .disabled(typed.trimmed.isEmpty)
            .accessibilityLabel("cv.add".localized)
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(minHeight: 58)
        .cvBox(isFocused: focus.wrappedValue == .skill)
        if !offers.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(offers, id: \.self) { skill in
                    CVChip(title: skill.name) { withAnimation(.snappy) { add(skill.name) } }
                        .accessibilityIdentifier("cv.skill.offer")
                }
            }
        }
    }

    @ViewBuilder private var languages: some View {
        ForEach($draft.resume.languages) { $language in
            CVLanguageRow(name: language.name, level: $language.level) {
                withAnimation(.snappy) { draft.resume.languages.removeAll { $0.id == language.id } }
            }
            .transition(.scale(scale: 0.95).combined(with: .opacity))
        }
        FlowLayout(spacing: 8) {
            ForEach(languagesLeft, id: \.self) { code in
                CVChip(title: CVLanguageCatalog.name(code)) { addLanguage(CVLanguageCatalog.name(code)) }
                    .accessibilityIdentifier("cv.language.\(code)")
            }
            CVChip(title: "cv.language.other".localized) { asksOtherLanguage = true }
        }
    }

    private func addTyped() {
        let words = typed.components(separatedBy: CharacterSet(charactersIn: ",;\n")).map(\.trimmed).filter { !$0.isEmpty }
        typed = ""
        withAnimation(.snappy) { words.forEach(add) }
    }

    private func add(_ skill: String) {
        guard draft.resume.skills.count < 60, !draft.resume.skills.contains(where: { $0.lowercased() == skill.lowercased() }) else { return }
        draft.resume.skills.append(skill)
    }

    private func addLanguage(_ name: String) {
        withAnimation(.snappy) { draft.resume.languages.append(CVLanguage(name: name, level: CVLanguageLevel.b1.stored)) }
    }
}

// MARK: - 5. A few words

struct CVProfileStep: View {
    @ObservedObject var draft: CVDraft
    @ObservedObject var assistant: CVAssistant
    var focus: FocusState<CVFocus?>.Binding
    /// The text before the last change made for the person.
    @State private var before: String?

    private var summary: String { draft.resume.personal.summary.trimmed }
    private var ownDraft: String? { CVProfileDraft.text(from: draft.resume) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            CVStepTitle(text: "cv.profile.title".localized)
            if summary.isEmpty, let ownDraft {
                CVFirstEntryCard(title: "cv.profile.draft".localized, note: "cv.profile.draft.note".localized, pose: .welcome) {
                    before = nil
                    withAnimation(.snappy) { draft.resume.personal.summary = ownDraft }
                }
                .accessibilityIdentifier("cv.profile.draft")
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
            CVTextBox(title: "Про мене".localized, placeholder: "cv.profile.placeholder".localized, text: $draft.resume.personal.summary, field: .profile, focus: focus,
                      identifier: "cv.textarea.summary", lines: 6)
            if !summary.isEmpty { CVLengthMeter(count: summary.count) }
            if !summary.isEmpty {
                CVAssistantButton(title: "Покращити з AI".localized, job: .profile, assistant: assistant) {
                    focus.wrappedValue = nil
                    assistant.run(.profile) {
                        let old = draft.resume.personal.summary
                        let better = try await APIClient.generateCVText(resume: draft.resume, target: .summary)
                        guard draft.resume.personal.summary == old else { throw NSError(domain: "API", code: 409) }
                        before = old
                        withAnimation(.snappy) { draft.resume.personal.summary = better }
                    }
                }
                .accessibilityIdentifier("cv.ai.summary")
            }
            if let before {
                CVUndoRow(text: "Профіль покращено без додавання нових фактів.".localized) {
                    withAnimation(.snappy) {
                        draft.resume.personal.summary = before
                        self.before = nil
                    }
                }
            }
        }
        .animation(.snappy, value: summary.isEmpty)
    }
}

struct CVUndoRow: View {
    let text: String
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(JourneyVisual.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: undo) {
                Text("cv.undo".localized)
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundColor(JourneyVisual.primaryText)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .overlay { Capsule().strokeBorder(JourneyVisual.softBorder, lineWidth: 1.5) }
            }
        }
        .transition(.opacity)
    }
}

/// Too short, right, or too long. Recruiters read two to four sentences.
struct CVLengthMeter: View {
    let count: Int
    private static let good = 80...450

    private var key: String {
        if count < Self.good.lowerBound { return "cv.length.short" }
        return count > Self.good.upperBound ? "cv.length.long" : "cv.length.good"
    }

    var body: some View {
        HStack(spacing: 12) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(JourneyVisual.softBorder)
                    Capsule()
                        .fill(count > Self.good.upperBound ? JourneyVisual.coral : JourneyVisual.lime)
                        .frame(width: max(8, proxy.size.width * min(1, CGFloat(count) / CGFloat(Self.good.upperBound))))
                }
            }
            .frame(height: 8)
            Text(key.localized)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(JourneyVisual.secondaryText)
                .fixedSize()
        }
        .animation(.snappy, value: count)
        .accessibilityElement(children: .combine)
    }
}
