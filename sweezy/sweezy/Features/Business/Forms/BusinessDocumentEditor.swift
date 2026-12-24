import SwiftUI

enum BusinessDocumentField: Hashable {
    case title, lineTitle(UUID), linePrice(UUID), notes
}

/// What is typed into the form for a new document.
struct BusinessDocumentDraft: Equatable {
    enum Kind: String, CaseIterable {
        case quote, confirmation, invoice

        var title: String { "business.document.kind.\(rawValue)".localized }
        var icon: String {
            switch self {
            case .quote: return "tag.fill"
            case .confirmation: return "checkmark.seal.fill"
            case .invoice: return "banknote.fill"
            }
        }
        var swatch: JourneyCategorySwatch {
            switch self {
            case .quote: return JourneyCategoryPalette.sky
            case .confirmation: return JourneyCategoryPalette.teal
            case .invoice: return JourneyCategoryPalette.sand
            }
        }
    }

    struct Line: Identifiable, Equatable {
        let id = UUID()
        var title = ""
        var price = ""
        var quantity = 1

        var cents: Int? { businessCents(price) }
        var isEmpty: Bool { title.trimmed.isEmpty && price.isEmpty }
        var isDone: Bool { !title.trimmed.isEmpty && cents != nil }
    }

    enum Limit {
        static let shortestTitle = 2
        static let title = 160
        static let lineTitle = 200
        static let lines = 50
        static let quantity = 1...100
        static let notes = 2000
    }

    var kind = Kind.quote
    var title = ""
    var clientID: String?
    var lines = [Line()]
    var notes = ""

    /// Lines that were opened and left alone are not sent.
    var used: [Line] { lines.filter { !$0.isEmpty } }
    var total: Int { used.reduce(0) { $0 + ($1.cents ?? 0) * $1.quantity } }

    /// The first thing a line still needs.
    var openLine: BusinessDocumentField? {
        guard let line = (used.isEmpty ? lines : used).first(where: { !$0.isDone }) else { return nil }
        return line.title.trimmed.isEmpty ? .lineTitle(line.id) : .linePrice(line.id)
    }

    /// A service of the business as a line, in place of an empty one.
    mutating func add(_ service: BusinessServiceItem) {
        guard used.count < Limit.lines else { return }
        lines = used + [Line(title: service.title, price: service.priceCents.map(BusinessAmount.typed) ?? "")]
    }

    mutating func remove(_ id: UUID) {
        lines.removeAll { $0.id == id }
        if lines.isEmpty { lines = [Line()] }
    }

    func payload(currency: String) -> BusinessDocumentPayload {
        BusinessDocumentPayload(
            clientID: clientID, documentType: kind.rawValue, title: title.trimmed,
            lineItems: used.map { .init(title: $0.title.trimmed, quantity: $0.quantity, unitPriceCents: $0.cents ?? 0) },
            notes: notes.trimmed, currency: currency
        )
    }
}

/// Form for an offer, a confirmation or an invoice: a sheet of paper that adds itself up.
struct BusinessDocumentEditor: View {
    @ObservedObject var model: BusinessProViewModel

    @State private var start: BusinessDocumentDraft
    @State private var draft: BusinessDocumentDraft
    @FocusState private var focused: BusinessDocumentField?

    init(model: BusinessProViewModel) {
        self.model = model
        let empty = BusinessDocumentDraft()
        _start = State(initialValue: empty)
        _draft = State(initialValue: empty)
    }

    private var isNamed: Bool { draft.title.trimmed.count >= BusinessDocumentDraft.Limit.shortestTitle }

    var body: some View {
        BusinessForm(
            title: "business.document.title".localized,
            identifier: "business.document",
            steps: [
                .init(field: .title, name: "posting.part.title".localized, isDone: isNamed),
                .init(field: draft.openLine ?? .notes, name: lineStep, isDone: draft.openLine == nil)
            ],
            submit: "business.document.submit".localized,
            done: "business.document.done".localized,
            isChanged: draft != start,
            onTicket: .title,
            focused: $focused,
            save: { await model.problem { await model.addDocument(draft.payload(currency: model.currency)) } }
        ) { form in
            ticket(form)
        } sections: { _ in
            PostingSection("business.document.kind".localized, done: true, boxed: false) {
                HStack(spacing: 8) {
                    ForEach(BusinessDocumentDraft.Kind.allCases, id: \.self) { kind in
                        PostingTile(title: kind.title, icon: kind.icon, swatch: kind.swatch, isOn: draft.kind == kind) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { draft.kind = kind }
                        }
                        .accessibilityIdentifier("business.document.kind.\(kind.rawValue)")
                    }
                }
            }
            if !model.clients.isEmpty {
                PostingSection("business.booking.client".localized, done: draft.clientID != nil, optional: true, boxed: false) {
                    BusinessQuickPicks(items: model.clients, title: \.displayName, isOn: { $0.id == draft.clientID }, identifier: "business.document.client") { client in
                        draft.clientID = draft.clientID == client.id ? nil : client.id
                    }
                }
            }
            PostingSection("business.document.lines".localized, done: draft.openLine == nil, boxed: false) { lines }
            PostingSection("business.form.notes".localized, done: !draft.notes.trimmed.isEmpty, optional: true) {
                PostingAboutEditor(
                    prompt: "business.document.notes".localized, text: $draft.notes, shortest: 0, limit: BusinessDocumentDraft.Limit.notes,
                    focused: $focused, field: .notes, identifier: "business.document.notes"
                )
            }
        }
    }

    private var lineStep: String {
        if case .linePrice = draft.openLine { return "business.service.next.price".localized }
        return "business.document.next.line".localized
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !model.services.isEmpty {
                BusinessQuickPicks(items: model.services, title: { "+ \($0.title)" }, identifier: "business.document.service") { service in
                    withAnimation(.easeOut(duration: 0.2)) { draft.add(service) }
                }
            }
            ForEach($draft.lines) { $line in
                lineCard($line).transition(.opacity)
            }
            if draft.lines.count < BusinessDocumentDraft.Limit.lines {
                Button {
                    let line = BusinessDocumentDraft.Line()
                    withAnimation(.easeOut(duration: 0.2)) { draft.lines.append(line) }
                    focused = .lineTitle(line.id)
                } label: {
                    Label("business.document.line.add".localized, systemImage: "plus")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(JourneyVisual.primaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(JourneyVisual.softBorder, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                        .contentShape(Rectangle())
                }
                .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
                // A second empty line next to an empty one helps nobody.
                .disabled(draft.lines.contains(where: \.isEmpty))
                .opacity(draft.lines.contains(where: \.isEmpty) ? 0.45 : 1)
                .accessibilityIdentifier("business.document.line.add")
            }
        }
    }

    private func lineCard(_ line: Binding<BusinessDocumentDraft.Line>) -> some View {
        let id = line.wrappedValue.id
        let number = draft.lines.firstIndex { $0.id == id } ?? 0
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                BusinessFormRow(
                    icon: "list.bullet", prompt: "business.document.line.prompt".localized, text: line.title, field: .lineTitle(id), focused: $focused,
                    limit: BusinessDocumentDraft.Limit.lineTitle, submit: .next, identifier: "business.document.line.\(number)"
                ) { focused = .linePrice(id) }
                if draft.lines.count > 1 || !line.wrappedValue.isEmpty {
                    Button {
                        focused = nil
                        withAnimation(.easeOut(duration: 0.2)) { draft.remove(id) }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("common.delete".localized)
                    .accessibilityIdentifier("business.document.line.\(number).remove")
                }
            }
            PostingDivider()
            HStack(spacing: 10) {
                let range = BusinessDocumentDraft.Limit.quantity, quantity = line.wrappedValue.quantity
                BusinessStepButton(icon: "minus", label: "business.document.less".localized, isOff: quantity <= range.lowerBound, size: 36) { line.wrappedValue.quantity -= 1 }
                Text(verbatim: "× \(quantity)")
                    .font(.system(size: 17, weight: .heavy))
                    .monospacedDigit()
                    .foregroundColor(JourneyVisual.primaryText)
                    .contentTransition(.numericText(value: Double(quantity)))
                    .frame(minWidth: 42)
                BusinessStepButton(icon: "plus", label: "business.document.more".localized, isOff: quantity >= range.upperBound, size: 36) { line.wrappedValue.quantity += 1 }
                    .accessibilityIdentifier("business.document.line.\(number).more")
                BusinessAmountField(
                    text: line.price, currency: model.currency, size: 20, field: .linePrice(id), focused: $focused,
                    identifier: "business.document.line.\(number).price"
                )
            }
            .padding(.leading, 12)
        }
        .background(Theme.Colors.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(JourneyVisual.softBorder))
    }

    private func ticket(_ form: BusinessFormGuide) -> some View {
        PostingTicket(
            title: $draft.title,
            prompt: "business.document.title.prompt".localized,
            limit: BusinessDocumentDraft.Limit.title,
            category: draft.kind.title,
            place: model.clients.first { $0.id == draft.clientID }?.displayName ?? "",
            placeIcon: "person.fill",
            isFixed: form.isSaved,
            focus: $focused,
            field: .title,
            identifier: "business.document",
            onTitleSubmit: form.next,
            onStubTap: { focused = draft.openLine ?? draft.lines.last.map { .linePrice($0.id) } }
        ) {
            BusinessCoverNight { _ in
                BusinessPaper(kind: draft.kind, shop: model.profile?.displayName ?? "", lines: draft.used.filter(\.isDone).count, isDone: form.isSaved)
                    .rotationEffect(.degrees(3))
                    .offset(y: 18)
            }
        } stub: {
            BusinessStub(
                headline: draft.total > 0 ? BusinessText.price(draft.total, upTo: nil, currency: model.currency) : "business.document.stub".localized,
                isAnswered: draft.total > 0,
                line: draft.used.isEmpty ? "" : BusinessText.plural("business.document.count", draft.used.count)
            ) {
                BusinessStubSign(icon: draft.kind.icon)
            }
        }
    }
}

/// The sheet the customer will get: the name of the shop on top, a line for every item, a stamp once it is made.
private struct BusinessPaper: View {
    let kind: BusinessDocumentDraft.Kind
    let shop: String
    let lines: Int
    let isDone: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 6).fill(JourneyVisual.lime).frame(width: 24, height: 24)
                    .overlay { Image(systemName: kind.icon).font(.system(size: 11, weight: .bold)).foregroundColor(.black).contentTransition(.symbolEffect(.replace)) }
                Text(shop).font(.system(size: 12, weight: .black)).foregroundColor(.black).lineLimit(1)
            }
            Rectangle().fill(.black.opacity(0.12)).frame(height: 1)
            ForEach(0..<4, id: \.self) { index in
                HStack {
                    Capsule().fill(.black.opacity(index < lines ? 0.8 : 0.1)).frame(width: [92, 70, 104, 60][index], height: 6)
                    Spacer(minLength: 0)
                    Capsule().fill(.black.opacity(index < lines ? 0.8 : 0.1)).frame(width: 26, height: 6)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(width: 196, height: 200, alignment: .top)
        .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if isDone {
                Image(systemName: "checkmark")
                    .font(.system(size: 22, weight: .black))
                    .foregroundColor(.black)
                    .frame(width: 54, height: 54)
                    .background(JourneyVisual.lime, in: Circle())
                    .overlay(Circle().strokeBorder(.black, lineWidth: 2.5))
                    .rotationEffect(.degrees(-14))
                    .offset(x: 20, y: -6)
                    .transition(.scale(scale: 1.8).combined(with: .opacity))
            }
        }
        .festiveSnow(cornerRadius: 10)
        .shadow(color: .black.opacity(0.3), radius: 14, y: 8)
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: isDone)
        .animation(.easeOut(duration: 0.25), value: lines)
        .accessibilityHidden(true)
    }
}
