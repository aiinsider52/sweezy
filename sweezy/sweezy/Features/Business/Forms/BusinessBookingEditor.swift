import SwiftUI

enum BusinessBookingField: Hashable { case name, when, price, place, notes }

/// What is typed into the form for a new booking.
struct BusinessBookingDraft: Equatable {
    enum Limit {
        static let name = 120
        static let place = 240
        static let notes = 1000
    }

    var name = ""
    var clientID: String?
    var serviceID: String?
    var start: Date
    var minutes = 60
    var price = ""
    var place = ""
    var notes = ""

    var end: Date { start.addingTimeInterval(TimeInterval(minutes * 60)) }

    /// Opens on the first free time of that day: from the working hours, or from the next full hour today.
    init(day: Date?, rules: [BusinessAvailabilityRule] = [], bookings: [BusinessBooking] = [], now: Date = Date(), calendar: Calendar = .current) {
        let day = max(day ?? now, calendar.startOfDay(for: now))
        let weekday = (calendar.component(.weekday, from: day) + 5) % 7
        let opening = rules.filter { $0.isActive && $0.weekday == weekday }.map(\.startTime).min() ?? "09:00"
        let parts = opening.split(separator: ":").compactMap { Int($0) }
        start = calendar.date(bySettingHour: parts.first ?? 9, minute: parts.count > 1 ? parts[1] : 0, second: 0, of: day) ?? day
        let soon = calendar.dateInterval(of: .hour, for: now)?.end ?? now
        if start < now { start = soon }
        for booking in bookings.sorted(by: { $0.startsAt < $1.startsAt }) where Self.holdsTime(booking) && start < booking.endsAt && end > booking.startsAt {
            start = booking.endsAt
        }
    }

    private static func holdsTime(_ booking: BusinessBooking) -> Bool { ["requested", "confirmed"].contains(booking.status) }

    /// Who is already there at that time; the server would refuse a second one.
    func clash(with bookings: [BusinessBooking]) -> BusinessBooking? {
        bookings.first { Self.holdsTime($0) && start < $0.endsAt && end > $0.startsAt }
    }

    mutating func setDay(_ day: Date, calendar: Calendar = .current) {
        let time = calendar.dateComponents([.hour, .minute], from: start)
        start = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: day) ?? day
    }

    mutating func setTime(_ time: Date, calendar: Calendar = .current) {
        let time = calendar.dateComponents([.hour, .minute], from: time)
        start = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: start) ?? start
    }

    /// The same customer again takes them out.
    mutating func pick(_ client: BusinessClientItem) {
        let isOn = clientID == client.id
        clientID = isOn ? nil : client.id
        name = isOn ? "" : client.displayName
    }

    /// Another name means another person.
    mutating func checkClient(in clients: [BusinessClientItem]) {
        if let clientID, clients.first(where: { $0.id == clientID })?.displayName != name { self.clientID = nil }
    }

    /// A service brings its length and its price.
    mutating func pick(_ service: BusinessServiceItem) {
        guard serviceID != service.id else {
            serviceID = nil
            return
        }
        serviceID = service.id
        minutes = service.durationMinutes
        price = service.priceCents.map(BusinessAmount.typed) ?? ""
    }

    /// Somebody who has been here gets the same visit again: only the time is new.
    mutating func `repeat`(_ client: BusinessClientItem, last: BusinessBooking?, service: BusinessServiceItem?) {
        clientID = client.id
        name = client.displayName
        if let service {
            serviceID = nil
            pick(service)
        }
        guard let last else { return }
        minutes = max(5, Int(last.endsAt.timeIntervalSince(last.startsAt) / 60))
        if let cents = last.priceCents { price = BusinessAmount.typed(cents) }
        place = last.location ?? ""
    }

    func payload(currency: String) -> BusinessBookingPayload {
        var payload = BusinessBookingPayload()
        payload.clientID = clientID
        payload.serviceID = serviceID
        payload.customerName = name.trimmed
        payload.startsAt = start
        payload.endsAt = end
        payload.location = place.nilIfBlank
        payload.notes = notes.trimmed
        payload.priceCents = businessCents(price)
        payload.currency = currency
        return payload
    }
}

/// Form for a booking made by the business itself: who comes and when.
struct BusinessBookingEditor: View {
    @ObservedObject var model: BusinessProViewModel
    let bookings: [BusinessBooking]

    private let start: BusinessBookingDraft
    @State private var draft: BusinessBookingDraft
    @State private var showCalendar = false
    @State private var isSent = false
    @FocusState private var focused: BusinessBookingField?

    init(model: BusinessProViewModel, bookings: [BusinessBooking], day: Date? = nil, client: BusinessClientItem? = nil, last: BusinessBooking? = nil) {
        self.model = model
        self.bookings = bookings
        var draft = BusinessBookingDraft(day: day, rules: model.availability, bookings: bookings)
        if let client {
            // Kept as nothing when the service has been deleted since.
            draft.repeat(client, last: last, service: model.services.first { $0.id == last?.serviceID && $0.isActive })
        }
        start = draft
        _draft = State(initialValue: start)
    }

    /// Once it is sent, the booking in the way would be this one.
    private var clash: BusinessBooking? { isSent ? nil : draft.clash(with: bookings) }
    private var service: BusinessServiceItem? { model.services.first { $0.id == draft.serviceID } }

    var body: some View {
        BusinessForm(
            title: "business.booking.title".localized,
            identifier: "business.booking",
            steps: [
                .init(field: .name, name: "business.booking.next.name".localized, isDone: !draft.name.trimmed.isEmpty),
                .init(field: .when, name: "business.booking.next.when".localized, isDone: clash == nil, isTyped: false)
            ],
            submit: "business.booking.submit".localized,
            done: "business.form.added".localized,
            isChanged: draft != start,
            onTicket: .name,
            focused: $focused,
            save: save
        ) { form in
            ticket(form)
        } sections: { _ in
            if !model.clients.isEmpty {
                PostingSection("business.booking.client".localized, done: draft.clientID != nil, optional: true, boxed: false) {
                    BusinessQuickPicks(items: model.clients, title: \.displayName, isOn: { $0.id == draft.clientID }, identifier: "business.booking.client") { client in
                        focused = nil
                        draft.pick(client)
                    }
                }
            }
            if !model.services.isEmpty {
                PostingSection("business.booking.service".localized, done: draft.serviceID != nil, optional: true, boxed: false) {
                    BusinessQuickPicks(items: model.services, title: \.title, isOn: { $0.id == draft.serviceID }, identifier: "business.booking.service") { draft.pick($0) }
                }
            }
            PostingSection("business.booking.when".localized, done: clash == nil) { whenRows }
                .id(BusinessBookingField.when)
            PostingSection("business.service.length".localized, done: true) {
                BusinessLengthRows(minutes: $draft.minutes, identifier: "business.booking")
            }
            PostingSection("business.booking.details".localized, done: !draft.price.isEmpty || !draft.place.trimmed.isEmpty, optional: true) {
                BusinessAmountField(
                    text: $draft.price, label: "business.service.price".localized, currency: model.currency,
                    field: .price, focused: $focused, identifier: "business.booking.price"
                )
                PostingDivider()
                BusinessFormRow(
                    icon: "mappin.circle.fill", prompt: "business.booking.place".localized, text: $draft.place,
                    field: .place, focused: $focused, limit: BusinessBookingDraft.Limit.place, identifier: "business.booking.place"
                )
            }
            PostingSection("business.form.notes".localized, done: !draft.notes.trimmed.isEmpty, optional: true) {
                PostingAboutEditor(
                    prompt: "business.booking.notes".localized, text: $draft.notes, shortest: 0, limit: BusinessBookingDraft.Limit.notes,
                    focused: $focused, field: .notes, identifier: "business.booking.notes"
                )
            }
        }
        .onChange(of: draft.name) { draft.checkClient(in: model.clients) }
        .sheet(isPresented: $showCalendar) { calendarSheet }
    }

    private func save() async -> String? {
        isSent = true
        let problem = await model.problem { await model.addBooking(draft.payload(currency: model.currency)) }
        isSent = problem == nil
        return problem
    }

    @ViewBuilder private var whenRows: some View {
        EventDayStrip(selected: draft.start, pick: { draft.setDay($0) }, openCalendar: {
            focused = nil
            showCalendar = true
        })
        PostingDivider()
        HStack(spacing: 12) {
            BusinessFormIcon("clock.fill")
            Text("business.booking.starts".localized)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(JourneyVisual.primaryText)
            Spacer(minLength: 8)
            DatePicker("business.booking.starts".localized, selection: Binding(get: { draft.start }, set: { draft.setTime($0) }), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .tint(JourneyVisual.accentText)
                .accessibilityIdentifier("business.booking.time")
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
        if let clash {
            BusinessFormNote(
                text: "business.booking.clash".localized(with: clash.customerName, "\(BusinessText.time(clash.startsAt))–\(BusinessText.time(clash.endsAt))"),
                isWarning: true
            )
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
            .accessibilityIdentifier("business.booking.clash")
        }
    }

    private var calendarSheet: some View {
        VStack(spacing: 12) {
            DatePicker(
                "events.create.other_date".localized, selection: Binding(get: { draft.start }, set: { draft.setDay($0) }),
                in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .tint(JourneyVisual.accentText)
            BusinessPrimaryButton(title: "common.done".localized, height: 52) { showCalendar = false }
        }
        .padding(.horizontal, 18)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .presentationDetents([.height(500)])
        .presentationBackground(JourneyVisual.pageBackground)
    }

    private func ticket(_ form: BusinessFormGuide) -> some View {
        PostingTicket(
            title: $draft.name,
            prompt: "business.booking.name.prompt".localized,
            limit: BusinessBookingDraft.Limit.name,
            category: service?.title ?? "business.booking.badge".localized,
            place: "",
            isFixed: form.isSaved,
            focus: $focused,
            field: .name,
            identifier: "business.booking",
            onTitleSubmit: form.next,
            onStubTap: { form.show(BusinessBookingField.when) }
        ) {
            BusinessCoverNight { poster in
                BusinessShop(
                    name: model.profile?.displayName ?? "", category: BusinessCategory(rawValue: model.profile?.category ?? "") ?? .other,
                    lights: .lit, door: form.isSaved ? .open : .plain, width: min(poster.width * 0.56, 240)
                )
                .offset(x: poster.width * 0.17, y: 34)
                CalendarLeaf(date: draft.start, width: 78, raised: true, highlighted: true)
                    .rotationEffect(.degrees(-6))
                    .offset(x: -poster.width * 0.34, y: 30)
                    .animation(.spring(response: 0.4, dampingFraction: 0.6), value: draft.start)
                if !draft.name.trimmed.isEmpty {
                    BusinessGuest(name: draft.name, index: draft.name.trimmed.count, size: 42, hatSize: 38)
                        .offset(x: -poster.width * 0.12, y: 112)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.65), value: draft.name.trimmed.isEmpty)
        } stub: {
            BusinessStub(
                headline: "\(BusinessText.time(draft.start))–\(BusinessText.time(draft.end))", isAnswered: clash == nil,
                line: "\(BusinessText.weekday(draft.start)), \(BusinessText.dayAndMonth(draft.start))"
            ) {
                BusinessClock(minutes: Calendar.current.component(.hour, from: draft.start) * 60 + Calendar.current.component(.minute, from: draft.start))
            }
        }
    }
}
