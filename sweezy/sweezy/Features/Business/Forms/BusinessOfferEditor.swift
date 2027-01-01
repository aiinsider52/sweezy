import SwiftUI

enum BusinessOfferField: Hashable { case title, label, about, code }

/// What is typed into the form for a special offer.
struct BusinessOfferDraft: Equatable {
    enum Limit {
        static let shortestTitle = 2
        static let title = 120
        static let label = 40
        static let about = 2000
        static let code = 40
    }

    var title = ""
    var label = ""
    var about = ""
    var code = ""
    var hasEnd = false
    var lastDay = Calendar.current.date(byAdding: .day, value: 14, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    var isActive = true

    init() {}
    init(_ offer: BusinessOffer) {
        title = offer.title
        label = offer.discountLabel
        about = offer.description
        code = offer.promoCode ?? ""
        isActive = offer.isActive
        if let end = offer.endsAt {
            hasEnd = true
            lastDay = Calendar.current.startOfDay(for: end)
        }
    }

    /// "Until the 5th" includes the 5th.
    var end: Date? {
        guard hasEnd else { return nil }
        let day = Calendar.current.startOfDay(for: lastDay)
        return Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: day) ?? day
    }

    var payload: BusinessOfferPayload {
        BusinessOfferPayload(title: title.trimmed, description: about.trimmed, discountLabel: label.trimmed, promoCode: code.nilIfBlank, endsAt: end, isActive: isActive)
    }
}

/// Form for a discount or another special offer: the sign goes up in front of the shop.
struct BusinessOfferEditor: View {
    @ObservedObject var growth: BusinessGrowthModel
    let editing: BusinessOffer?
    let profile: BusinessProfile?

    @State private var start: BusinessOfferDraft
    @State private var draft: BusinessOfferDraft
    @FocusState private var focused: BusinessOfferField?

    init(growth: BusinessGrowthModel, editing: BusinessOffer?, profile: BusinessProfile?) {
        self.growth = growth
        self.editing = editing
        self.profile = profile
        let draft = editing.map(BusinessOfferDraft.init) ?? BusinessOfferDraft()
        _start = State(initialValue: draft)
        _draft = State(initialValue: draft)
    }

    private var usualLabels: [String] { ["−10%", "−15%", "−20%", "2+1", "business.offers.label.gift".localized, "business.offers.label.trial".localized] }

    var body: some View {
        BusinessForm(
            title: (editing == nil ? "business.offers.add" : "business.offers.edit").localized,
            identifier: "business.offer",
            steps: [
                .init(field: .title, name: "posting.part.title".localized, isDone: draft.title.trimmed.count >= BusinessOfferDraft.Limit.shortestTitle),
                .init(field: .label, name: "business.offers.next.label".localized, isDone: !draft.label.trimmed.isEmpty)
            ],
            submit: (editing == nil ? "business.offers.submit" : "common.save").localized,
            done: (editing == nil ? "business.form.added" : "business.form.saved").localized,
            isChanged: draft != start,
            isIdle: editing != nil && draft == start,
            onTicket: .title,
            planNote: editing == nil ? BusinessPlanNote("business.offers.full", used: growth.offers.filter(\.isActive).count, limit: growth.plan?.limits.offers) : nil,
            growth: growth,
            focused: $focused,
            save: { await growth.problem { await growth.saveOffer(draft.payload, editing: editing) } }
        ) { form in
            ticket(form)
        } sections: { _ in
            PostingSection("business.offers.label".localized, done: !draft.label.trimmed.isEmpty) {
                BusinessFormRow(
                    icon: "tag.fill", prompt: "business.offers.label.prompt".localized, text: $draft.label, field: .label, focused: $focused,
                    limit: BusinessOfferDraft.Limit.label, identifier: "business.offer.label"
                )
                PostingDivider()
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(Array(usualLabels.enumerated()), id: \.offset) { index, label in
                        BusinessFormPill(title: label, isOn: draft.label == label) {
                            focused = nil
                            draft.label = label
                        }
                        .accessibilityIdentifier("business.offer.label.\(index)")
                    }
                }
                .padding(12)
            }
            PostingSection("business.offers.until".localized, done: true) {
                PostingSegmentTrack {
                    PostingSegment("business.offers.until.open".localized, icon: "infinity", selected: !draft.hasEnd) { draft.hasEnd = false }
                    PostingSegment("business.offers.until.day".localized, icon: "calendar", selected: draft.hasEnd) { draft.hasEnd = true }
                        .accessibilityIdentifier("business.offer.until.day")
                }
                .padding(10)
                if draft.hasEnd {
                    PostingDivider()
                    HStack(spacing: 10) {
                        BusinessFormIcon("calendar")
                        Text("business.offers.field.ends".localized).font(.system(size: 16, weight: .medium)).foregroundColor(JourneyVisual.primaryText)
                        Spacer(minLength: 8)
                        DatePicker(
                            "business.offers.field.ends".localized, selection: $draft.lastDay,
                            in: min(draft.lastDay, Calendar.current.startOfDay(for: Date()))..., displayedComponents: .date
                        )
                        .labelsHidden()
                        .tint(JourneyVisual.accentText)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 56)
                }
            }
            PostingSection("business.offers.field.description".localized, done: !draft.about.trimmed.isEmpty, optional: true) {
                PostingAboutEditor(
                    prompt: "business.offers.field.description_hint".localized, text: $draft.about, shortest: 0, limit: BusinessOfferDraft.Limit.about,
                    focused: $focused, field: .about, identifier: "business.offer.about"
                )
            }
            PostingSection("business.offers.code".localized, done: !draft.code.trimmed.isEmpty, optional: true) {
                BusinessFormRow(
                    icon: "ticket.fill", prompt: "SWEEZY10", text: $draft.code, field: .code, focused: $focused,
                    limit: BusinessOfferDraft.Limit.code, identifier: "business.offer.code"
                )
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .onChange(of: draft.code) { _, code in if code != code.uppercased() { draft.code = code.uppercased() } }
            }
        }
    }

    private var line: String {
        let until = draft.end.map { "\("business.offers.field.ends".localized) \(BusinessText.dayAndMonth($0))" }
        return [draft.code.nilIfBlank, until ?? "business.offers.until.open".localized].compactMap(\.self).joined(separator: " · ")
    }

    private func ticket(_ form: BusinessFormGuide) -> some View {
        PostingTicket(
            title: $draft.title,
            prompt: "business.offers.title.prompt".localized,
            limit: BusinessOfferDraft.Limit.title,
            category: "business.offers.badge".localized,
            place: "",
            isFixed: form.isSaved,
            focus: $focused,
            field: .title,
            identifier: "business.offer",
            onTitleSubmit: form.next,
            onStubTap: { focused = .label }
        ) {
            BusinessCoverNight(ground: 0.545) { poster in
                BusinessShop(
                    name: profile?.displayName ?? "", category: BusinessCategory(rawValue: profile?.category ?? "") ?? .other,
                    lights: .lit, door: form.isSaved ? .open : .plain, width: min(poster.width * 0.76, 320)
                )
                .offset(x: -8, y: 10)
                if !draft.label.trimmed.isEmpty { BusinessSaleSign(text: draft.label.trimmed).offset(x: poster.width * 0.3, y: 50) }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.55), value: draft.label.trimmed.isEmpty)
        } stub: {
            BusinessStub(headline: draft.label.nilIfBlank ?? "business.offers.stub".localized, isAnswered: !draft.label.trimmed.isEmpty, line: line) {
                BusinessStubSign(icon: "tag.fill")
            }
        }
    }
}

/// The round sign on the shop window.
private struct BusinessSaleSign: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 24, weight: .black))
            .tracking(-0.6)
            .minimumScaleFactor(0.35)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .foregroundColor(.black)
            .padding(8)
            .frame(width: 82, height: 82)
            .background(JourneyVisual.lime, in: Circle())
            .overlay(Circle().strokeBorder(.black.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).padding(5))
            .rotationEffect(.degrees(10))
            .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
            .transition(.scale(scale: 0.3).combined(with: .opacity))
            .accessibilityHidden(true)
    }
}

/// The owner's answer to a review, written right below it.
struct BusinessReviewReplyEditor: View {
    @ObservedObject var growth: BusinessGrowthModel
    let review: BusinessReview

    private enum Field: Hashable { case text }
    @State private var text = ""
    @FocusState private var focused: Field?

    var body: some View {
        BusinessForm(
            title: "business.reviews.reply_title".localized,
            identifier: "business.review",
            steps: [.init(field: .text, name: "business.reviews.next.text".localized, isDone: !text.trimmed.isEmpty)],
            submit: "business.reviews.reply_send".localized,
            done: "business.reviews.reply_sent".localized,
            isChanged: !text.trimmed.isEmpty,
            focused: $focused,
            save: { await growth.problem { await growth.reply(to: review, text: text.trimmed) } }
        ) { _ in
            BusinessReviewPaper(review: review)
        } sections: { _ in
            PostingSection("business.reviews.reply_text".localized, done: !text.trimmed.isEmpty) {
                PostingAboutEditor(
                    prompt: "business.reviews.reply_hint".localized, text: $text, shortest: 0, limit: 2000,
                    focused: $focused, field: .text, identifier: "business.review.text"
                )
                PostingDivider()
                BusinessFormNote(text: "business.reviews.reply_note".localized).padding(14)
            }
        }
    }
}

private struct BusinessReviewPaper: View {
    let review: BusinessReview

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                BusinessGuest(name: review.authorName, index: review.authorName.count, size: 46, hatSize: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(review.authorName).font(.system(size: 17, weight: .heavy)).foregroundColor(.white)
                    Text(BusinessText.dayAndMonth(review.createdAt)).font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { star in
                    Image(systemName: "star.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(star <= review.rating ? JourneyVisual.lime : .white.opacity(0.16))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("business.review.stars".localized(with: review.rating))
            if !review.text.trimmed.isEmpty {
                Text(review.text)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TicketInk.color, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .festiveSnow(cornerRadius: 26)
        .shadow(color: .black.opacity(0.14), radius: 18, y: 10)
        .accessibilityElement(children: .combine)
    }
}
