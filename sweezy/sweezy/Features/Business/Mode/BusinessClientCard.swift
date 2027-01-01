import SwiftUI

/// Everything about one customer of this business: how to reach them, what was, what is next, and what to remember.
struct BusinessClientCard: View {
    let clientID: String
    @EnvironmentObject private var store: BusinessModeStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    /// All bookings of the business; the store itself only holds the last month and the next four.
    @State private var all: [BusinessBooking]?
    @State private var hasFailed = false
    @State private var editor: BusinessEditor?
    @State private var conversation: Conversation?

    private struct Conversation: Identifiable, Hashable { let id: String }

    private var client: BusinessClientItem? { store.model.clients.first { $0.id == clientID } }

    /// What is on the phone wins: it already knows about a change made a moment ago.
    static func history(of clientID: String, all: [BusinessBooking], recent: [BusinessBooking]) -> [BusinessBooking] {
        let known = Set(recent.map(\.id))
        return (recent + all.filter { !known.contains($0.id) }).filter { $0.clientID == clientID }.sorted { $0.startsAt > $1.startsAt }
    }

    private var history: [BusinessBooking] { Self.history(of: clientID, all: all ?? [], recent: store.bookings) }

    var body: some View {
        Group {
            if let client { page(client) } else { Color.clear.onAppear { dismiss() } }
        }
        .toolbar(.hidden, for: .navigationBar)
        .interactiveSwipeBackEnabled()
        .businessEditor($editor)
        .navigationDestination(item: $conversation) { BusinessLeadView(leadID: $0.id) }
        .task(id: clientID) { await load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("business.client.card")
    }

    private func page(_ client: BusinessClientItem) -> some View {
        let history = self.history
        // Somebody who did not come stays here until the hour is over: the question whether to write to them hangs on this row.
        let next = history.last { ["requested", "confirmed", "no_show"].contains($0.status) && $0.endsAt > Date() }
        let past = history.filter { $0.id != next?.id }
        // The visit that really took place says best what they will want again.
        let last = past.first { $0.status == "completed" } ?? past.first { $0.status != "cancelled" } ?? next
        return BusinessPage {
            HStack(spacing: 12) {
                BusinessRoundButton(icon: "arrow.left", label: "common.back".localized) { dismiss() }
                Spacer()
                BusinessRoundButton(icon: "pencil", label: "common.edit".localized) { editor = .client(client) }
                    .accessibilityIdentifier("business.client.edit")
            }
            .padding(.top, 8)
            HStack(spacing: 14) {
                BusinessGuest(name: client.displayName, index: client.displayName.count, size: 58, hatSize: 0, bobs: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(client.displayName).font(.system(size: 26, weight: .black)).tracking(-0.4).foregroundStyle(JourneyVisual.primaryText).fixedSize(horizontal: false, vertical: true)
                    let line = [client.language.map(BusinessLanguagePicks.name), client.tags.isEmpty ? nil : client.tags.joined(separator: ", ")].compactMap(\.self).joined(separator: " · ")
                    if !line.isEmpty { Text(line).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText) }
                }
            }
            .accessibilityElement(children: .combine)
            .padding(.top, 18)
            .businessRise()
            contact(client).padding(.top, 18).businessRise(1)
            BusinessPrimaryButton(title: "bm.client.again".localized, icon: "calendar.badge.plus") { editor = .again(client, last: last) }
                .accessibilityIdentifier("business.client.again")
                .padding(.top, 12)
                .businessRise(2)
            numbers(client, history: history).padding(.top, 22).businessRise(3)
            if let next {
                section("bm.client.next") { BusinessBookingRow(booking: next, showsDay: true) { conversation = Conversation(id: $0) } }
            }
            notes(client)
            section("bm.client.history") {
                if past.isEmpty {
                    Text((all == nil && !hasFailed ? "bm.client.loading" : "bm.client.no_history").localized).font(.system(size: 17)).foregroundStyle(JourneyVisual.secondaryText).padding(.vertical, 12)
                } else {
                    ForEach(past) { visit($0) }
                }
                if hasFailed {
                    HStack {
                        Text("bm.client.history.recent".localized).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        BusinessRoundButton(icon: "arrow.clockwise", label: "bm.retry".localized) { Task { await load() } }
                    }
                    .padding(.top, 12)
                }
            }
        }
    }

    // MARK: Parts

    @ViewBuilder private func contact(_ client: BusinessClientItem) -> some View {
        let lead = store.lead(of: client), phone = client.phone?.nilIfBlank, email = client.email?.nilIfBlank
        if lead != nil || phone != nil || email != nil {
            HStack(spacing: 8) {
                if let phone { BusinessSecondaryButton(title: "business.page.call".localized, icon: "phone.fill") { ChatCardLink.call(phone) }.accessibilityIdentifier("business.client.call") }
                if let lead {
                    BusinessSecondaryButton(title: "business.page.message".localized, icon: "bubble.left.fill") { conversation = Conversation(id: lead.id) }.accessibilityIdentifier("business.client.message")
                } else if let email, let link = URL(string: "mailto:\(email)") {
                    BusinessSecondaryButton(title: "Email", icon: "envelope.fill") { openURL(link) }
                }
            }
        } else {
            BusinessRow(icon: "phone.badge.plus", swatch: JourneyCategoryPalette.sky, title: "business.client.stub".localized) { editor = .client(client) }
        }
    }

    private func numbers(_ client: BusinessClientItem, history: [BusinessBooking]) -> some View {
        let missed = history.count { $0.status == "no_show" }
        return VStack(alignment: .leading, spacing: 6) {
            Text(BusinessText.plural("bm.client.visits", client.completedCount))
            if client.totalSpendCents > 0 { Text("bm.client.spent".localized(with: BusinessText.price(client.totalSpendCents, upTo: nil, currency: store.model.currency))) }
            if missed > 0 { Label(BusinessText.plural("bm.client.missed", missed), systemImage: "person.fill.xmark").foregroundStyle(Theme.Colors.warning) }
        }
        .font(.system(size: 17, weight: .bold))
        .foregroundStyle(JourneyVisual.primaryText)
    }

    private func notes(_ client: BusinessClientItem) -> some View {
        section("business.form.notes") {
            Button { editor = .client(client) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(client.notes.trimmed.isEmpty ? "business.client.notes".localized : client.notes)
                        .font(.system(size: 17))
                        .foregroundStyle(client.notes.trimmed.isEmpty ? JourneyVisual.secondaryText : JourneyVisual.primaryText)
                    Text("bm.client.notes.hint".localized).font(.system(size: 13)).foregroundStyle(JourneyVisual.secondaryText)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(CardPressStyle())
            .padding(.top, 8)
            .accessibilityIdentifier("business.client.card.notes")
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            BusinessSubtitle(text: title.localized)
            content()
        }
        .padding(.top, 28)
        .businessRise(4)
    }

    private func visit(_ booking: BusinessBooking) -> some View {
        let price = booking.priceCents.map { BusinessText.price($0, upTo: nil, currency: booking.currency) }
        let service = booking.serviceTitle ?? store.model.services.first { $0.id == booking.serviceID }?.title
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(BusinessText.dayAndMonth(booking.startsAt)) \(String(Calendar.current.component(.year, from: booking.startsAt)))").font(.system(size: 17, weight: .heavy)).foregroundStyle(JourneyVisual.primaryText)
                Spacer(minLength: 8)
                Text(booking.ownerStatus).font(.system(size: 14, weight: .bold)).foregroundStyle(booking.status == "no_show" ? Theme.Colors.warning : JourneyVisual.secondaryText)
            }
            let line = [service, price].compactMap(\.self).joined(separator: ", ")
            if !line.isEmpty { Text(line).font(.system(size: 15)).foregroundStyle(JourneyVisual.secondaryText) }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { BusinessHairline() }
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        hasFailed = false
        do { all = try await BusinessProAPI.bookings() } catch { if !Task.isCancelled { hasFailed = true } }
    }
}

extension BusinessBooking {
    /// The state of a booking in the words of the owner.
    var ownerStatus: String { Self.ownerStatus(status) }

    static func ownerStatus(_ status: String) -> String {
        switch status {
        case "requested": return "Очікує".localized
        case "confirmed": return "Підтверджено".localized
        case "completed": return "Завершено".localized
        case "no_show": return "bm.booking.missed".localized
        default: return "Скасовано".localized
        }
    }
}
