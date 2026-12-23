import SwiftUI

/// The event as others will see it: the name is typed right on the poster, and the stub below it follows
/// the date, the time and the entry while the form is filled in.
struct EventPosterTicket: View {
    @Binding var title: String
    let category: EventCategory
    let city: String
    let timing: EventTiming
    let entry: String
    let isFree: Bool
    /// Set for an event that was sent already.
    var status: ListingStatus?
    var focus: FocusState<EventFormField?>.Binding
    let onTitleSubmit: () -> Void
    let onStubTap: () -> Void

    var body: some View {
        PostingTicket(
            title: $title,
            prompt: "events.create.title_prompt".localized,
            limit: EventDraft.Limit.title,
            category: category.displayName,
            place: city,
            status: status,
            focus: focus,
            field: .title,
            identifier: "events.create",
            onTitleSubmit: onTitleSubmit,
            onStubTap: onStubTap
        ) {
            BundledPicture(name: EventCoverImage.pictureName(for: category), size: .card)
                .id(EventCoverImage.pictureName(for: category))
                .transition(.opacity)
        } stub: {
            EventTicketStub(timing: timing, entry: entry, isFree: isFree)
        }
        .animation(.easeInOut(duration: 0.35), value: category)
    }
}

/// Date, time and entry in white and lime, for the black stub of a ticket.
struct EventTicketStub: View {
    @Environment(\.locale) private var locale

    /// Nil while the date is not known.
    let timing: EventTiming?
    /// Off when the author left the end open.
    var showsEnd = true
    let entry: String
    let isFree: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            if let timing {
                day(timing.start)
                if timing.isMultiDay {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundColor(JourneyVisual.lime)
                        .padding(.horizontal, 12)
                    day(timing.end)
                } else {
                    Spacer(minLength: 14)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(time(timing.start))
                            .font(Editorial.display(32))
                            .tracking(-1)
                            .foregroundColor(JourneyVisual.lime)
                        if showsEnd {
                            Text("— \(time(timing.end))")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white.opacity(0.6))
                        }
                    }
                    .monospacedDigit()
                    .lineLimit(1)
                    .contentTransition(.numericText())
                }
            } else {
                Text("journey.event.date_tbd".localized)
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundColor(.white)
            }
            Spacer(minLength: 12)
            if let timing, timing.isMultiDay {
                // Two dates leave room for one column only.
                VStack(alignment: .leading, spacing: 3) {
                    Text(time(timing.start))
                        .font(Editorial.display(20))
                        .monospacedDigit()
                        .foregroundColor(JourneyVisual.lime)
                        .contentTransition(.numericText())
                    entryText
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("journey.event.entry".localized.uppercased(with: locale))
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.8)
                        .foregroundColor(.white.opacity(0.55))
                    entryText
                }
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: timing)
        .animation(.easeOut(duration: 0.2), value: isFree)
    }

    private func day(_ date: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(date.formatted(.dateTime.day(.twoDigits).locale(locale)))
                .font(Editorial.display(46))
                .tracking(-2)
                .monospacedDigit()
                .foregroundColor(.white)
                .contentTransition(.numericText())
            Text([
                date.formatted(.dateTime.weekday(.abbreviated).locale(locale)),
                date.formatted(.dateTime.month(.abbreviated).locale(locale))
            ].joined(separator: " · ").uppercased(with: locale))
                .font(.system(size: 11, weight: .heavy))
                .tracking(0.6)
                .foregroundColor(.white.opacity(0.6))
        }
        .lineLimit(1)
        .fixedSize()
    }

    private var entryText: some View {
        Text(entry)
            .font(.system(size: 14, weight: .bold).monospacedDigit())
            .foregroundColor(isFree ? JourneyVisual.lime : .white)
            .multilineTextAlignment(.leading)
    }

    private func time(_ date: Date) -> String { date.formatted(.dateTime.hour().minute().locale(locale)) }
}

/// The next two weeks as small calendar pages, and a last one that opens the whole calendar.
struct EventDayStrip: View {
    @Environment(\.locale) private var locale
    @Namespace private var marker

    let selected: Date
    let pick: (Date) -> Void
    let openCalendar: () -> Void

    private static let length = 14

    private var days: [Date] {
        let today = Calendar.current.startOfDay(for: Date())
        return (0..<Self.length).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    var body: some View {
        let days = days
        let isFurther = !days.contains { Calendar.current.isDate($0, inSameDayAs: selected) }
        let selectedDay = Calendar.current.startOfDay(for: selected)
        ScrollViewReader { strip in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if isFurther { page(selected, isSelected: true).id(selectedDay) }
                    ForEach(days, id: \.self) { day in
                        page(day, isSelected: day == selectedDay)
                    }
                    Button(action: openCalendar) {
                        VStack(spacing: 6) {
                            Image(systemName: "calendar").font(.system(size: 18, weight: .bold))
                            Text("events.create.other_date".localized)
                                .font(.system(size: 10, weight: .bold))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .minimumScaleFactor(0.8)
                        }
                        .foregroundColor(JourneyVisual.primaryText)
                        .frame(width: 64, height: 72)
                        .background(JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.96, hapticStyle: .light))
                    .accessibilityIdentifier("events.create.calendar")
                }
                .padding(10)
            }
            .onAppear { strip.scrollTo(selectedDay, anchor: .center) }
            .onChange(of: selectedDay) { _, day in
                withAnimation(.easeInOut(duration: 0.3)) { strip.scrollTo(day, anchor: .center) }
            }
        }
    }

    private func page(_ day: Date, isSelected: Bool) -> some View {
        Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { pick(day) }
        } label: {
            VStack(spacing: 1) {
                Text(day.formatted(.dateTime.weekday(.abbreviated).locale(locale)).uppercased(with: locale))
                    .font(.system(size: 10, weight: .heavy))
                    .opacity(0.6)
                Text(day.formatted(.dateTime.day().locale(locale)))
                    .font(.system(size: 23, weight: .black).monospacedDigit())
                Text(day.formatted(.dateTime.month(.abbreviated).locale(locale)).replacingOccurrences(of: ".", with: ""))
                    .font(.system(size: 10, weight: .semibold))
                    .opacity(0.6)
            }
            .lineLimit(1)
            .foregroundColor(isSelected ? .black : JourneyVisual.primaryText)
            .frame(width: 50, height: 72)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(JourneyVisual.lime)
                        .matchedGeometryEffect(id: "day", in: marker)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
