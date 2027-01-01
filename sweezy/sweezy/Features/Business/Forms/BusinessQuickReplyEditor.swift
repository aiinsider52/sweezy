import SwiftUI

enum BusinessReplyField: Hashable { case title, text }

/// What is typed into the form for a ready answer.
struct BusinessReplyDraft: Equatable {
    enum Limit {
        static let title = 80
        /// The server takes 2000; the words in brackets grow a little when they are stored.
        static let text = 1900
    }

    var title = ""
    var text = ""
    var language = "uk"

    /// The word goes to the end, with a space in front of it unless there is one.
    mutating func add(_ word: BusinessReplyWord) {
        if let last = text.last, !last.isWhitespace { text += " " }
        text += word.shown
    }

    var payload: BusinessQuickReplyPayload {
        BusinessQuickReplyPayload(title: title.trimmed, body: BusinessReplyTemplate.stored(text.trimmed), language: language)
    }
}

/// Form for an answer that is one tap away in every chat.
struct BusinessQuickReplyEditor: View {
    @ObservedObject var model: BusinessProViewModel
    @ObservedObject var growth: BusinessGrowthModel

    private let start: BusinessReplyDraft
    @State private var draft: BusinessReplyDraft
    @FocusState private var focused: BusinessReplyField?

    init(model: BusinessProViewModel, growth: BusinessGrowthModel) {
        self.model = model
        self.growth = growth
        start = BusinessReplyDraft(language: model.profile?.languages.first ?? AppLanguage.current.rawValue)
        _draft = State(initialValue: start)
    }

    var body: some View {
        BusinessForm(
            title: "business.reply.title".localized,
            identifier: "business.reply",
            steps: [
                .init(field: .title, name: "posting.part.title".localized, isDone: !draft.title.trimmed.isEmpty),
                .init(field: .text, name: "business.reply.next.text".localized, isDone: !draft.text.trimmed.isEmpty)
            ],
            submit: "business.reply.submit".localized,
            done: "business.form.added".localized,
            isChanged: draft != start,
            onTicket: .title,
            planNote: BusinessPlanNote("business.reply.full", used: model.quickReplies.count, limit: growth.plan?.limits.quickReplies),
            growth: growth,
            focused: $focused,
            save: { await model.problem { await model.addQuickReply(draft.payload) } }
        ) { form in
            ticket(form)
        } sections: { _ in
            PostingSection("business.reply.text".localized, done: !draft.text.trimmed.isEmpty) {
                // Above the text, so that the keyboard never covers them.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(BusinessReplyWord.allCases, id: \.self) { word in
                            BusinessChip(title: "+ \(word.title)", isOn: draft.text.contains(word.shown)) { draft.add(word) }
                                .accessibilityIdentifier("business.reply.word.\(word)")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                }
                PostingDivider()
                PostingAboutEditor(
                    prompt: "business.reply.text.prompt".localized, text: $draft.text, shortest: 0, limit: BusinessReplyDraft.Limit.text,
                    focused: $focused, field: .text, identifier: "business.reply.text"
                )
                PostingDivider()
                BusinessFormNote(text: "business.reply.words".localized).padding(14)
            }
            PostingSection("business.client.language".localized, done: true, boxed: false) {
                BusinessLanguagePicks(isOn: { $0 == draft.language }, others: [start.language], identifier: "business.reply") { draft.language = $0 }
            }
        }
    }

    private func ticket(_ form: BusinessFormGuide) -> some View {
        PostingTicket(
            title: $draft.title,
            prompt: "business.reply.title.prompt".localized,
            limit: BusinessReplyDraft.Limit.title,
            category: "business.reply.badge".localized,
            place: BusinessLanguagePicks.name(draft.language),
            placeIcon: "bubble.left.fill",
            isFixed: form.isSaved,
            focus: $focused,
            field: .title,
            identifier: "business.reply",
            onTitleSubmit: form.next,
            onStubTap: { focused = .text }
        ) {
            BusinessCoverNight { poster in
                BusinessTalkCover(answer: draft.text.trimmed.count).frame(width: poster.width - 48).offset(y: 24)
            }
        } stub: {
            HStack(spacing: 14) {
                Text(preview ?? "business.reply.stub".localized)
                    .font(.system(size: 17, weight: preview == nil ? .black : .semibold))
                    .foregroundColor(.white)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .contentTransition(.opacity)
                Spacer(minLength: 0)
                BusinessStubSign(icon: "arrow.up")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
    }

    /// The answer the way a customer would read it, with an example in place of every word in brackets.
    private var preview: String? {
        guard let text = draft.text.nilIfBlank else { return nil }
        return BusinessReplyTemplate.filled(BusinessReplyTemplate.stored(text)) { word in
            switch word {
            case .client: return "business.reply.example.client".localized
            case .service: return model.services.first?.title ?? "business.reply.example.service".localized
            case .date: return BusinessText.slot(Calendar.current.date(bySettingHour: 10, minute: 0, second: 0, of: Date().addingTimeInterval(86_400)) ?? Date())
            case .price: return model.services.lazy.map(BusinessText.price).first { !$0.isEmpty } ?? "80 \(model.currency)"
            }
        }
    }
}

/// A question and the answer to it, which grows line by line while it is typed.
struct BusinessTalkCover: View {
    /// Letters in the answer.
    let answer: Int

    private var lines: Int { min((answer + 34) / 35, 3) }

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                BusinessGuest(name: "business.reply.example.client".localized, index: 1, size: 36, hatSize: 32, bobs: false)
                VStack(alignment: .leading, spacing: 6) {
                    bar(118, .white.opacity(0.55))
                    bar(74, .white.opacity(0.55))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(.white.opacity(0.16), in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 5, bottomTrailingRadius: 18, topTrailingRadius: 18, style: .continuous))
                Spacer(minLength: 0)
            }
            HStack {
                Spacer(minLength: 0)
                Group {
                    if lines == 0 {
                        HStack(spacing: 6) { ForEach(0..<3) { _ in Circle().fill(.black.opacity(0.5)).frame(width: 7, height: 7) } }
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(0..<lines, id: \.self) { index in bar(index == lines - 1 ? 84 : 138, .black.opacity(0.75)) }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(JourneyVisual.lime, in: UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: 18, bottomTrailingRadius: 5, topTrailingRadius: 18, style: .continuous))
                .festiveSnow(cornerRadius: 18)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: lines)
        .accessibilityHidden(true)
    }

    private func bar(_ width: CGFloat, _ color: Color) -> some View { Capsule().fill(color).frame(width: width, height: 7) }
}
