import SwiftUI

// The parts of an event that are filled in the same way when it is created and when it is changed.

enum EventFormField: Hashable {
    case title, city, venue, address, about, price, contact, organizer
}

extension EventDraft.Step {
    /// Where it is typed; the date has no text field.
    var field: EventFormField? {
        switch self {
        case .title: return .title
        case .when: return nil
        case .city: return .city
        case .about: return .about
        case .contact: return .contact
        case .organizer: return .organizer
        }
    }

    /// As it reads after "Next:".
    var title: String {
        switch self {
        case .title: return "posting.part.title".localized
        case .when: return "events.create.step.when".localized
        case .city: return "events.create.step.city".localized
        case .about: return "posting.part.about".localized
        case .contact: return "events.create.step.contact".localized
        case .organizer: return "events.create.step.organizer".localized
        }
    }
}

/// Day, start and end, for one evening or several days.
struct EventWhenSection: View {
    @Environment(\.locale) private var locale

    @Binding var draft: EventDraft
    var focused: FocusState<EventFormField?>.Binding
    @State private var showCalendar = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            EventDayStrip(
                selected: draft.timing.start,
                pick: { draft.timing.setDay($0) },
                openCalendar: {
                    focused.wrappedValue = nil
                    showCalendar = true
                }
            )

            PostingDivider()

            HStack(alignment: .bottom, spacing: 10) {
                timeCell("events.starts_at", time: draft.timing.start, set: { draft.timing.setStartTime($0) })
                Spacer(minLength: 0)
                if !draft.timing.isMultiDay {
                    Text(length)
                        .font(.system(size: 12, weight: .heavy).monospacedDigit())
                        .foregroundColor(JourneyVisual.primaryText)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(JourneyVisual.lime.opacity(0.28), in: Capsule())
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
                timeCell("events.ends_at", time: draft.timing.end, alignment: .trailing, set: { draft.timing.setEndTime($0) })
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if let note = timeNote {
                Label(note.text, systemImage: note.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(note.isWarning ? Theme.Colors.error : JourneyVisual.secondaryText)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }

            PostingDivider()

            HStack(spacing: 10) {
                multiDayPill
                Spacer(minLength: 8)
                if draft.timing.isMultiDay {
                    DatePicker(
                        "events.ends_at".localized,
                        selection: Binding(get: { draft.timing.end }, set: { draft.timing.setLastDay($0) }),
                        in: draft.timing.start...,
                        displayedComponents: .date
                    )
                    .labelsHidden()
                    .tint(JourneyVisual.accentText)
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 56)
        }
        .animation(.easeOut(duration: 0.2), value: draft.timing)
        .sheet(isPresented: $showCalendar) { calendarSheet }
    }

    private func timeCell(
        _ label: String, time: Date, alignment: HorizontalAlignment = .leading, set: @escaping (Date) -> Void
    ) -> some View {
        VStack(alignment: alignment, spacing: 6) {
            Text(label.localized)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(JourneyVisual.secondaryText)
            DatePicker(label.localized, selection: Binding(get: { time }, set: set), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .tint(JourneyVisual.accentText)
        }
    }

    private var multiDayPill: some View {
        let isOn = draft.timing.isMultiDay
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { draft.timing.setMultiDay(!isOn) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn ? "checkmark" : "plus").font(.system(size: 10, weight: .bold))
                Text("events.create.multi_day".localized).font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
            .padding(.horizontal, 13)
            .frame(height: 34)
            .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: Capsule())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("events.create.multi_day")
    }

    /// "2 год", "1 год 30 хв".
    private var length: String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .short
        var calendar = Calendar.current
        calendar.locale = locale
        formatter.calendar = calendar
        return formatter.string(from: draft.timing.start, to: draft.timing.end) ?? ""
    }

    private var timeNote: (text: String, icon: String, isWarning: Bool)? {
        if !draft.isDone(.when) { return ("events.create.past".localized, "exclamationmark.circle", true) }
        if draft.timing.endsNextDay { return ("events.create.next_day".localized, "moon.stars", false) }
        return nil
    }

    private var calendarSheet: some View {
        VStack(spacing: 12) {
            DatePicker(
                "events.create.other_date".localized,
                selection: Binding(get: { draft.timing.start }, set: { draft.timing.setDay($0) }),
                in: Calendar.current.startOfDay(for: Date())...,
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .tint(JourneyVisual.accentText)
            Button { showCalendar = false } label: {
                Text("common.done".localized)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(JourneyVisual.lime, in: Capsule())
            }
            .buttonStyle(ScaleButtonStyle(scaleAmount: 0.98, hapticStyle: .light))
        }
        .padding(.horizontal, 18)
        .padding(.top, 24)
        .padding(.bottom, 12)
        .presentationDetents([.height(500)])
        .presentationBackground(JourneyVisual.pageBackground)
    }
}

struct EventAboutSection: View {
    @Binding var draft: EventDraft
    var focused: FocusState<EventFormField?>.Binding

    var body: some View {
        PostingAboutEditor(
            prompt: "events.create.about_prompt".localized,
            text: $draft.about,
            shortest: EventDraft.shortestAbout,
            limit: EventDraft.Limit.about,
            focused: focused,
            field: .about,
            identifier: "events.create.about"
        )
    }
}

struct EventEntrySection: View {
    @Binding var draft: EventDraft
    var focused: FocusState<EventFormField?>.Binding
    /// Where the return key leads after the price.
    var next: EventFormField?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PostingSegmentTrack {
                PostingSegment("events.free".localized, icon: "gift.fill", selected: draft.isFree) {
                    if focused.wrappedValue == .price { focused.wrappedValue = nil }
                    draft.isFree = true
                }
                PostingSegment("events.create.paid".localized, icon: "ticket.fill", selected: !draft.isFree) { draft.isFree = false }
            }
            .padding(10)

            if !draft.isFree {
                PostingDivider()
                EventFormRow("banknote", "events.price_placeholder", text: $draft.priceInfo, field: .price, focused: focused, limit: EventDraft.Limit.price, next: next)
                    .transition(.opacity)
            }
        }
    }
}

/// Name and address of the venue, below the city.
struct EventVenueRows: View {
    @Binding var draft: EventDraft
    var focused: FocusState<EventFormField?>.Binding
    var next: EventFormField?

    var body: some View {
        EventFormRow("mappin.circle.fill", "events.create.venue_prompt", text: $draft.venueName, field: .venue, focused: focused, limit: EventDraft.Limit.venue, next: .address, optional: true)
        PostingDivider()
        EventFormRow("location.fill", "events.address_placeholder", text: $draft.address, field: .address, focused: focused, limit: EventDraft.Limit.address, next: next, optional: true)
            .textContentType(.fullStreetAddress)
    }
}

// MARK: - Rows

struct EventRowIcon: View {
    let name: String

    init(_ name: String) { self.name = name }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(JourneyVisual.accentStrong)
            .frame(width: 20)
    }
}

struct EventFormRow: View {
    let icon: String
    let prompt: String
    @Binding var text: String
    let field: EventFormField
    var focused: FocusState<EventFormField?>.Binding
    let limit: Int
    let next: EventFormField?
    let optional: Bool

    init(
        _ icon: String, _ prompt: String, text: Binding<String>, field: EventFormField,
        focused: FocusState<EventFormField?>.Binding, limit: Int, next: EventFormField?, optional: Bool = false
    ) {
        self.icon = icon
        self.prompt = prompt
        _text = text
        self.field = field
        self.focused = focused
        self.limit = limit
        self.next = next
        self.optional = optional
    }

    var body: some View {
        HStack(spacing: 10) {
            EventRowIcon(icon)
            EventFormTextField(prompt.localized, text: $text, field: field, focused: focused, limit: limit, next: next)
            if optional && text.isEmpty {
                Text("marketplace.optional".localized)
                    .font(.system(size: 12))
                    .foregroundColor(JourneyVisual.secondaryText.opacity(0.8))
                    .fixedSize()
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .contentShape(Rectangle())
        .onTapGesture { focused.wrappedValue = field }
    }
}

struct EventFormTextField: View {
    let prompt: String
    @Binding var text: String
    let field: EventFormField
    var focused: FocusState<EventFormField?>.Binding
    let limit: Int
    let next: EventFormField?

    init(
        _ prompt: String, text: Binding<String>, field: EventFormField,
        focused: FocusState<EventFormField?>.Binding, limit: Int, next: EventFormField?
    ) {
        self.prompt = prompt
        _text = text
        self.field = field
        self.focused = focused
        self.limit = limit
        self.next = next
    }

    var body: some View {
        TextField(prompt, text: $text)
            .focused(focused, equals: field)
            .submitLabel(next == nil ? .done : .next)
            .onSubmit { focused.wrappedValue = next }
            .font(.system(size: 16, weight: .medium))
            .accessibilityIdentifier("events.create.\(field)")
            .id(field)
            .onChange(of: text) { _, value in
                if value.count > limit { text = String(value.prefix(limit)) }
            }
    }
}
