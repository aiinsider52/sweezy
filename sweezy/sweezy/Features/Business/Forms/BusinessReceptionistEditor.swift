import SwiftUI

enum BusinessReceptionistField: Hashable { case mode, greeting, facts, rules, topic, question, answer }

/// What the receptionist knows and may do, with the words that are typed but not added yet.
struct BusinessReceptionistDraft: Equatable {
    enum Mode: CaseIterable {
        case off, drafts, answers

        var title: String { "business.ai.mode.\(self)".localized }
        var note: String { "business.ai.mode.\(self).note".localized }
        var icon: String {
            switch self {
            case .off: return "moon.zzz.fill"
            case .drafts: return "pencil.line"
            case .answers: return "bolt.fill"
            }
        }
        var swatch: JourneyCategorySwatch {
            switch self {
            case .off: return JourneyCategoryPalette.graphite
            case .drafts: return JourneyCategoryPalette.sky
            case .answers: return JourneyCategoryPalette.sand
            }
        }
    }

    enum Limit {
        static let greeting = 500
        static let facts = 8000
        static let rules = 5000
        static let topics = 20
        static let topic = 60
        static let answers = 30
        static let question = 300
        static let answer = 1200
    }

    static let tones = ["friendly_professional", "warm", "concise", "formal"]
    /// Topics every business has; the server knows them by these words.
    static let usualTopics = ["refund", "complaint", "legal"]

    var settings: BusinessAISettings
    var topic = ""
    var question = ""
    var answer = ""

    static func title(ofTopic topic: String) -> String {
        usualTopics.contains(topic) ? "business.ai.topic.\(topic)".localized : topic
    }

    var mode: Mode {
        get { settings.aiEnabled ? settings.aiAutoReply ? .answers : .drafts : .off }
        set {
            settings.aiEnabled = newValue != .off
            settings.aiAutoReply = newValue == .answers
        }
    }

    var greeting: String {
        get { settings.aiGreeting ?? "" }
        set { settings.aiGreeting = newValue.isEmpty ? nil : newValue }
    }

    var canAddTopic: Bool { !topic.trimmed.isEmpty && settings.aiHandoffTopics.count < Limit.topics }
    var canAddAnswer: Bool { !question.trimmed.isEmpty && !answer.trimmed.isEmpty && settings.aiFAQ.count < Limit.answers }
    /// Only one half is there: saving now would lose it.
    var isHalfAnswered: Bool { question.trimmed.isEmpty != answer.trimmed.isEmpty }

    mutating func addTopic() {
        guard canAddTopic else { return }
        if !settings.aiHandoffTopics.contains(topic.trimmed) { settings.aiHandoffTopics.append(topic.trimmed) }
        topic = ""
    }

    mutating func addAnswer() {
        guard canAddAnswer else { return }
        settings.aiFAQ.append(["question": question.trimmed, "answer": answer.trimmed])
        question = ""
        answer = ""
    }

    mutating func toggle(topic: String) {
        if let index = settings.aiHandoffTopics.firstIndex(of: topic) { settings.aiHandoffTopics.remove(at: index) } else { settings.aiHandoffTopics.append(topic) }
    }

    /// The first language is the one the receptionist falls back to, so the order of tapping is kept. One always stays.
    mutating func toggle(language: String) {
        if let index = settings.aiAllowedLanguages.firstIndex(of: language) {
            if settings.aiAllowedLanguages.count > 1 { settings.aiAllowedLanguages.remove(at: index) }
        } else {
            settings.aiAllowedLanguages.append(language)
        }
    }

    /// Words that were typed and not added yet go along.
    var finished: BusinessAISettings {
        var draft = self
        draft.addTopic()
        draft.addAnswer()
        return draft.settings
    }
}

/// The receptionist: how it works, how it talks, what it knows and what it leaves to the owner.
struct AIReceptionistSettingsView: View {
    @ObservedObject var model: BusinessProViewModel

    @State private var start: BusinessReceptionistDraft
    @State private var draft: BusinessReceptionistDraft
    @State private var isTalking = false
    @FocusState private var focused: BusinessReceptionistField?

    init(model: BusinessProViewModel) {
        self.model = model
        let saved = BusinessReceptionistDraft(settings: model.aiSettings)
        _start = State(initialValue: saved)
        _draft = State(initialValue: saved)
    }

    var body: some View {
        BusinessForm(
            title: "bm.cabinet.receptionist".localized,
            identifier: "business.ai",
            steps: draft.isHalfAnswered
                ? [.init(
                    field: draft.question.trimmed.isEmpty ? .question : .answer,
                    name: (draft.question.trimmed.isEmpty ? "business.ai.next.question" : "business.ai.next.answer").localized, isDone: false
                )]
                : [],
            submit: "common.save".localized,
            done: "business.form.saved".localized,
            isChanged: draft != start,
            isIdle: draft == start,
            isPage: true,
            focused: $focused,
            save: save
        ) { form in
            ticket(form)
        } sections: { _ in
            BusinessSecondaryButton(title: "business.ai.try".localized, icon: "bubble.left.and.bubble.right.fill") {
                focused = nil
                isTalking = true
            }
            .accessibilityIdentifier("business.ai.try")

            PostingSection("business.ai.mode".localized, done: true, boxed: false) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ForEach(BusinessReceptionistDraft.Mode.allCases, id: \.self) { mode in
                            PostingTile(title: mode.title, icon: mode.icon, swatch: mode.swatch, isOn: draft.mode == mode) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { draft.mode = mode }
                            }
                            .accessibilityIdentifier("business.ai.mode.\(mode)")
                        }
                    }
                    BusinessFormNote(text: draft.mode.note).padding(.horizontal, 4)
                }
            }
            .id(BusinessReceptionistField.mode)

            PostingSection("business.ai.tone".localized, done: true) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(BusinessReceptionistDraft.tones, id: \.self) { tone in
                        BusinessFormPill(title: "business.ai.tone.\(tone)".localized, isOn: draft.settings.aiTone == tone) { draft.settings.aiTone = tone }
                            .accessibilityIdentifier("business.ai.tone.\(tone)")
                    }
                }
                .padding(12)
            }

            PostingSection("business.ai.languages".localized, done: !draft.settings.aiAllowedLanguages.isEmpty, boxed: false) {
                BusinessLanguagePicks(
                    isOn: { draft.settings.aiAllowedLanguages.contains($0) }, others: start.settings.aiAllowedLanguages, identifier: "business.ai"
                ) { draft.toggle(language: $0) }
            }

            text("business.ai.greeting", $draft.greeting, .greeting, limit: BusinessReceptionistDraft.Limit.greeting)
            text("business.ai.facts", $draft.settings.aiBusinessFacts, .facts, limit: BusinessReceptionistDraft.Limit.facts)
            text("business.ai.rules", $draft.settings.aiInstructions, .rules, limit: BusinessReceptionistDraft.Limit.rules)

            PostingSection("business.ai.topics".localized, done: !draft.settings.aiHandoffTopics.isEmpty) { topics }
            PostingSection("business.ai.answers".localized, done: !draft.settings.aiFAQ.isEmpty, optional: true, boxed: false) { answers }
        }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $isTalking) { AIReceptionistTestView(model: model, hasUnsavedChanges: draft != start) }
        .onChange(of: model.aiSettings) { _, saved in
            // The page may open before the settings have arrived.
            guard draft == start else { return }
            start = BusinessReceptionistDraft(settings: saved)
            draft = start
        }
    }

    private func save() async -> String? {
        let settings = draft.finished
        let problem = await model.problem { await model.saveAI(settings) }
        if problem == nil {
            start = BusinessReceptionistDraft(settings: model.aiSettings)
            draft = start
        }
        return problem
    }

    // MARK: - Parts

    private func text(_ key: String, _ text: Binding<String>, _ field: BusinessReceptionistField, limit: Int) -> some View {
        PostingSection(key.localized, done: !text.wrappedValue.trimmed.isEmpty, optional: true) {
            PostingAboutEditor(prompt: "\(key).prompt".localized, text: text, shortest: 0, limit: limit, focused: $focused, field: field, identifier: "business.ai.\(field)")
        }
    }

    @ViewBuilder private var topics: some View {
        let usual = BusinessReceptionistDraft.usualTopics
        BusinessFlow(spacing: 8) {
            ForEach(usual + draft.settings.aiHandoffTopics.filter { !usual.contains($0) }, id: \.self) { topic in
                BusinessChip(title: BusinessReceptionistDraft.title(ofTopic: topic), isOn: draft.settings.aiHandoffTopics.contains(topic)) {
                    withAnimation(.easeOut(duration: 0.2)) { draft.toggle(topic: topic) }
                }
                .accessibilityIdentifier("business.ai.topic.\(topic)")
            }
        }
        .padding(14)
        PostingDivider()
        HStack(spacing: 0) {
            BusinessFormRow(
                icon: "hand.raised.fill", prompt: "business.ai.topic.prompt".localized, text: $draft.topic, field: .topic, focused: $focused,
                limit: BusinessReceptionistDraft.Limit.topic, identifier: "business.ai.topic"
            ) { draft.addTopic() }
            addButton("business.ai.topic.add", isOn: draft.canAddTopic) { draft.addTopic() }
                .padding(.trailing, 8)
        }
    }

    private var answers: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(draft.settings.aiFAQ.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item["question"] ?? "").font(.system(size: 16, weight: .heavy)).foregroundColor(JourneyVisual.primaryText)
                        Text(item["answer"] ?? "").font(.system(size: 15)).foregroundColor(JourneyVisual.secondaryText)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { _ = draft.settings.aiFAQ.remove(at: index) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("common.delete".localized)
                    .accessibilityIdentifier("business.ai.faq.\(index).remove")
                }
                .padding(14)
                .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder))
            }
            if draft.settings.aiFAQ.count < BusinessReceptionistDraft.Limit.answers {
                VStack(alignment: .leading, spacing: 0) {
                    BusinessFormRow(
                        icon: "questionmark.circle.fill", prompt: "business.ai.question".localized, text: $draft.question, field: .question, focused: $focused,
                        limit: BusinessReceptionistDraft.Limit.question, submit: .next, identifier: "business.ai.question"
                    ) { focused = .answer }
                    PostingDivider()
                    PostingAboutEditor(
                        prompt: "business.ai.answer".localized, text: $draft.answer, shortest: 0, limit: BusinessReceptionistDraft.Limit.answer,
                        focused: $focused, field: .answer, identifier: "business.ai.answer"
                    )
                    if draft.canAddAnswer {
                        PostingDivider()
                        Button {
                            focused = nil
                            withAnimation(.easeOut(duration: 0.2)) { draft.addAnswer() }
                        } label: {
                            Label("business.ai.answer.add".localized, systemImage: "plus")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(JourneyVisual.accentText)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("business.ai.answer.add")
                    }
                }
                .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder))
            }
        }
    }

    private func addButton(_ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { action() }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(isOn ? .black : JourneyVisual.secondaryText)
                .frame(width: 36, height: 36)
                .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: Circle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
        .disabled(!isOn)
        .accessibilityLabel(label.localized)
        .accessibilityIdentifier(label)
    }

    private func ticket(_ form: BusinessFormGuide) -> some View {
        PostingTicket(
            title: .constant("business.ai.state.\(draft.mode)".localized),
            prompt: "",
            limit: .max,
            category: draft.mode.title,
            place: draft.settings.aiAllowedLanguages.map { $0.uppercased() }.joined(separator: " · "),
            placeIcon: "bubble.left.fill",
            isFixed: true,
            focus: $focused,
            field: .mode,
            identifier: "business.ai",
            onTitleSubmit: {},
            onStubTap: { focused = .greeting }
        ) {
            BusinessCoverNight { poster in
                SweezyCompanionPicture(pose: .welcome)
                    .frame(height: 168)
                    .offset(x: -poster.width * 0.24, y: 20)
                    .saturation(draft.mode == .off ? 0.1 : 1)
                    .opacity(draft.mode == .off ? 0.5 : 1)
                BusinessReceptionistBubbles(mode: draft.mode)
                    .frame(width: poster.width * 0.46)
                    .offset(x: poster.width * 0.2, y: 26)
            }
            .animation(.easeInOut(duration: 0.35), value: draft.mode)
        } stub: {
            HStack(spacing: 14) {
                Text(draft.greeting.nilIfBlank ?? "business.ai.stub".localized)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.white.opacity(draft.greeting.trimmed.isEmpty ? 0.65 : 1))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                BusinessStubSign(icon: draft.mode.icon)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
    }
}

/// A question comes in; what happens to it depends on how the receptionist works.
private struct BusinessReceptionistBubbles: View {
    let mode: BusinessReceptionistDraft.Mode

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            bubble(lines: [70, 44], ink: .white.opacity(0.6))
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            if mode != .off {
                bubble(lines: [92, 58], ink: .black.opacity(0.75))
                    .background(JourneyVisual.lime.opacity(mode == .drafts ? 0.55 : 1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        if mode == .drafts {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(JourneyVisual.lime, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.scale(scale: 0.6, anchor: .bottomTrailing).combined(with: .opacity))
            }
        }
        .accessibilityHidden(true)
    }

    private func bubble(lines: [CGFloat], ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(lines, id: \.self) { Capsule().fill(ink).frame(width: $0, height: 6) }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 12)
    }
}
