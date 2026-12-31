import SwiftUI

enum BusinessClientField: Hashable { case name, phone, email, notes }

/// What is typed into the form for a new customer.
struct BusinessClientDraft: Equatable {
    enum Limit {
        static let name = 120
        static let email = 255
        static let notes = 1000
    }

    var name = ""
    var phone: PhoneNumber
    var email = ""
    var language: String?
    var notes = ""

    /// Notes from the web cabinet can be longer than what this form lets one type.
    var notesLimit = Limit.notes
    /// A number that was saved in some other shape stays as it is until somebody changes it.
    private var saved: (phone: PhoneNumber, text: String?)?

    init(name: String = "", phone: PhoneNumber, email: String = "", language: String? = nil, notes: String = "") {
        self.name = name
        self.phone = phone
        self.email = email
        self.language = language
        self.notes = notes
    }

    init(_ client: BusinessClientItem, home: String) {
        let phone = PhoneNumber(client.phone, home: home)
        self.init(name: client.displayName, phone: phone, email: client.email ?? "", language: client.language, notes: client.notes)
        notesLimit = max(Limit.notes, client.notes.count)
        saved = (phone, client.phone)
    }

    static func == (one: Self, other: Self) -> Bool {
        (one.name, one.email, one.language, one.notes) == (other.name, other.email, other.language, other.notes) && one.phone == other.phone
    }

    private var isPhoneUntouched: Bool { saved?.phone == phone }

    /// Something that is typed has to be right; nothing at all is fine.
    var isPhoneRight: Bool { phone.isEmpty || phone.isValid || isPhoneUntouched }
    var isEmailRight: Bool { email.trimmed.isEmpty || Self.isEmail(email) }

    static func isEmail(_ text: String) -> Bool {
        text.trimmed.range(of: #"^[^@\s]+@[^@\s]+\.[^@\s.]{2,}$"#, options: .regularExpression) != nil
    }

    var payload: BusinessClientPayload {
        BusinessClientPayload(displayName: name.trimmed, email: email.nilIfBlank, phone: phone.line, language: language, notes: notes.trimmed)
    }

    var changes: BusinessClientChanges {
        BusinessClientChanges(displayName: name.trimmed, email: email.nilIfBlank, phone: isPhoneUntouched ? saved?.text : phone.line, language: language, notes: notes.trimmed)
    }
}

/// Form for a customer of the business: their card.
struct BusinessClientEditor: View {
    @ObservedObject var model: BusinessProViewModel

    private let editing: BusinessClientItem?
    private let update: (BusinessClientItem, BusinessClientChanges) async -> String?
    private let start: BusinessClientDraft
    @State private var draft: BusinessClientDraft
    @FocusState private var focused: BusinessClientField?

    init(
        model: BusinessProViewModel, editing: BusinessClientItem? = nil,
        update: @escaping (BusinessClientItem, BusinessClientChanges) async -> String? = { _, _ in nil }
    ) {
        self.model = model
        self.editing = editing
        self.update = update
        let home = model.profile?.countryCode ?? APIClient.countryCode
        start = editing.map { BusinessClientDraft($0, home: home) } ?? BusinessClientDraft(phone: PhoneNumber(nil, home: home))
        _draft = State(initialValue: start)
    }

    private var steps: [BusinessFormStep<BusinessClientField>] {
        var steps: [BusinessFormStep<BusinessClientField>] = [
            .init(field: .name, name: "business.booking.next.name".localized, isDone: !draft.name.trimmed.isEmpty)
        ]
        if !draft.isPhoneRight { steps.append(.init(field: .phone, name: "business.client.next.phone".localized, isDone: false)) }
        if !draft.isEmailRight { steps.append(.init(field: .email, name: "business.client.next.email".localized, isDone: false)) }
        return steps
    }

    var body: some View {
        BusinessForm(
            title: (editing == nil ? "business.client.title" : "bm.client.edit").localized,
            identifier: "business.client",
            steps: steps,
            submit: (editing == nil ? "business.client.submit" : "common.save").localized,
            done: (editing == nil ? "business.form.added" : "business.form.saved").localized,
            isChanged: draft != start,
            isIdle: editing != nil && draft == start,
            onTicket: .name,
            focused: $focused,
            save: {
                if let editing { return await update(editing, draft.changes) }
                return await model.problem { await model.addClient(draft.payload) }
            }
        ) { form in
            ticket(form)
        } sections: { _ in
            PostingSection("business.client.contact".localized, done: draft.phone.isValid || BusinessClientDraft.isEmail(draft.email), optional: true) { contactRows }
            PostingSection("business.client.language".localized, done: draft.language != nil, optional: true, boxed: false) {
                BusinessLanguagePicks(isOn: { $0 == draft.language }, identifier: "business.client") { code in
                    draft.language = draft.language == code ? nil : code
                }
            }
            PostingSection("business.form.notes".localized, done: !draft.notes.trimmed.isEmpty, optional: true) {
                PostingAboutEditor(
                    prompt: "business.client.notes".localized, text: $draft.notes, shortest: 0, limit: draft.notesLimit,
                    focused: $focused, field: .notes, identifier: "business.client.notes"
                )
                BusinessFormNote(text: "bm.client.notes.hint".localized).padding(.horizontal, 14).padding(.bottom, 12)
            }
        }
        .onChange(of: focused) { old, _ in if old == .phone { draft.phone.tidy() } }
    }

    @ViewBuilder private var contactRows: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                DialCodeButton(country: $draft.phone.country, height: 48)
                TextField(
                    draft.phone.country.sample.isEmpty ? "bm.reg.number".localized : draft.phone.country.sample,
                    text: Binding(get: { draft.phone.national }, set: { if $0 != draft.phone.national { draft.phone.enter($0) } })
                )
                .focused($focused, equals: .phone)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .font(.system(size: 18, weight: .semibold))
                .monospacedDigit()
                .accessibilityIdentifier("business.client.phone")
                .padding(.horizontal, 6)
                .frame(height: 48)
                .contentShape(Rectangle())
                .onTapGesture { focused = .phone }
            }
            PhoneDigitsHint(phone: draft.phone, isTyping: focused == .phone)
        }
        .id(BusinessClientField.phone)
        .padding(10)
        PostingDivider()
        BusinessFormRow(
            icon: "envelope.fill", prompt: "Email", text: $draft.email, field: .email, focused: $focused,
            limit: BusinessClientDraft.Limit.email, identifier: "business.client.email"
        )
        .keyboardType(.emailAddress)
        .textContentType(.emailAddress)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        if !draft.isEmailRight && focused != .email {
            BusinessFormNote(text: "business.client.email.wrong".localized, isWarning: true).padding(.horizontal, 14).padding(.bottom, 12)
        }
    }

    private func ticket(_ form: BusinessFormGuide) -> some View {
        PostingTicket(
            title: $draft.name,
            prompt: "business.client.name.prompt".localized,
            limit: BusinessClientDraft.Limit.name,
            category: "business.client.badge".localized,
            place: draft.language.map(BusinessLanguagePicks.name) ?? "",
            placeIcon: "bubble.left.fill",
            isFixed: form.isSaved,
            focus: $focused,
            field: .name,
            identifier: "business.client",
            onTitleSubmit: { focused = .phone },
            onStubTap: { focused = .phone }
        ) {
            BusinessCoverNight { poster in
                BusinessPersonCard(name: draft.name, signs: [
                    ("phone.fill", draft.phone.isValid),
                    ("envelope.fill", BusinessClientDraft.isEmail(draft.email)),
                    ("text.alignleft", !draft.notes.trimmed.isEmpty)
                ])
                .frame(width: min(poster.width * 0.66, 270))
                .rotationEffect(.degrees(-4))
                .offset(y: 26)
            }
        } stub: {
            BusinessStub(
                headline: draft.phone.isValid ? draft.phone.line ?? "" : draft.phone.isEmpty ? "business.client.stub".localized : draft.phone.national,
                isAnswered: draft.phone.isValid, line: draft.email.trimmed
            ) {
                BusinessStubSign(icon: draft.phone.isValid ? "phone.fill" : BusinessClientDraft.isEmail(draft.email) ? "envelope.fill" : "person.crop.circle.badge.plus")
            }
        }
    }
}

/// A paper card about someone: their tile and small signs that light up with what is known.
struct BusinessPersonCard: View {
    let name: String
    let signs: [(icon: String, isOn: Bool)]

    var body: some View {
        HStack(spacing: 16) {
            BusinessGuest(name: name.trimmed.isEmpty ? "?" : name, index: name.trimmed.count, size: 62, hatSize: 54)
            VStack(alignment: .leading, spacing: 10) {
                Capsule().fill(.black.opacity(name.trimmed.isEmpty ? 0.1 : 0.85)).frame(height: 9)
                HStack(spacing: 8) {
                    ForEach(signs.indices, id: \.self) { index in
                        Image(systemName: signs[index].icon)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.black.opacity(signs[index].isOn ? 1 : 0.3))
                            .frame(width: 30, height: 30)
                            .background(signs[index].isOn ? JourneyVisual.lime : Color.black.opacity(0.06), in: Circle())
                            .scaleEffect(signs[index].isOn ? 1.08 : 1)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 20)
        .background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 8)
        .environment(\.colorScheme, .light)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: signs.map(\.isOn))
        .animation(.easeOut(duration: 0.25), value: name.trimmed.isEmpty)
        .accessibilityHidden(true)
    }
}
