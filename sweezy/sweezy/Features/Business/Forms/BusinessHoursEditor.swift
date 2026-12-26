import SwiftUI

/// The working week: which days are open, from when to when, and one break a day.
struct BusinessHoursDraft: Equatable {
    /// Minutes since midnight.
    struct Day: Equatable {
        var isOpen = false
        var start = 9 * 60
        var end = 18 * 60
        var rest: Range<Int>?

        var isRight: Bool {
            guard start < end else { return false }
            guard let rest else { return true }
            return start < rest.lowerBound && rest.upperBound < end
        }
        var minutes: Int { isOpen && isRight ? end - start - (rest?.count ?? 0) : 0 }
    }

    enum Problem { case noDays, hours }

    /// Monday first, as on the server.
    var days: [Day] = (0..<7).map { Day(isOpen: $0 < 5) }
    /// The same hours on every open day.
    var isEven = true

    init(rules: [BusinessAvailabilityRule] = []) {
        let active = rules.filter(\.isActive)
        guard !active.isEmpty else { return }
        for weekday in 0..<7 {
            let windows = active.filter { $0.weekday == weekday }.compactMap { rule -> Range<Int>? in
                guard let start = Self.minutes(rule.startTime), let end = Self.minutes(rule.endTime), start < end else { return nil }
                return start..<end
            }.sorted { $0.lowerBound < $1.lowerBound }
            days[weekday].isOpen = !windows.isEmpty
            guard let first = windows.first, let last = windows.last else { continue }
            days[weekday].start = first.lowerBound
            days[weekday].end = last.upperBound
            days[weekday].rest = windows.count > 1 && first.upperBound < last.lowerBound ? first.upperBound..<last.lowerBound : nil
        }
        let open = days.filter(\.isOpen)
        isEven = open.allSatisfy { $0 == open[0] }
        // A day that is opened later starts with the hours of the others.
        if let usual = open.first { for index in days.indices where !days[index].isOpen { days[index] = usual; days[index].isOpen = false } }
    }

    var open: [Int] { days.indices.filter { days[$0].isOpen } }
    var problem: Problem? { open.isEmpty ? .noDays : open.allSatisfy { days[$0].isRight } ? nil : .hours }
    var weekMinutes: Int { days.map(\.minutes).reduce(0, +) }

    mutating func toggle(_ weekday: Int) {
        let isOpening = !days[weekday].isOpen
        if isOpening, isEven, let first = open.first { days[weekday] = days[first] }
        days[weekday].isOpen = isOpening
    }

    /// Changes one day, or every open day while the hours are the same.
    mutating func change(_ weekday: Int, _ edit: (inout Day) -> Void) {
        for index in isEven ? open : [weekday] { edit(&days[index]) }
    }

    /// Back to one set of hours: those of the first open day.
    mutating func setEven(_ even: Bool) {
        isEven = even
        guard even, let first = open.first else { return }
        for index in open { days[index] = days[first] }
    }

    /// Pairs, not ranges: the ticket reads this while the hours are still wrong, and a range that ends before it starts crashes.
    var payload: [BusinessAvailabilityPayload] {
        open.flatMap { weekday -> [BusinessAvailabilityPayload] in
            let day = days[weekday]
            let windows = day.rest.map { [(day.start, $0.lowerBound), ($0.upperBound, day.end)] } ?? [(day.start, day.end)]
            return windows.map { start, end in
                BusinessAvailabilityPayload(weekday: weekday, startTime: Self.text(start), endTime: Self.text(end), isActive: true)
            }
        }
    }

    static func text(_ minutes: Int) -> String { String(format: "%02d:%02d", minutes / 60, minutes % 60) }

    static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        return parts.count >= 2 ? parts[0] * 60 + parts[1] : nil
    }
}

/// Form for the working hours: the owner's street as seven windows, lit on the days that are open.
struct BusinessAvailabilityEditor: View {
    @ObservedObject var model: BusinessProViewModel

    private enum Part: Hashable { case days, hours }

    private let start: BusinessHoursDraft
    @State private var draft: BusinessHoursDraft
    @FocusState private var focused: Part?

    init(model: BusinessProViewModel) {
        self.model = model
        start = BusinessHoursDraft(rules: model.availability)
        _draft = State(initialValue: start)
    }

    var body: some View {
        BusinessForm(
            title: "business.hours.title".localized,
            identifier: "business.hours",
            steps: [
                .init(field: .days, name: "business.hours.next.days".localized, isDone: draft.problem != .noDays, isTyped: false),
                .init(field: .hours, name: "business.hours.next.hours".localized, isDone: draft.problem == nil, isTyped: false)
            ],
            submit: "common.save".localized,
            done: "business.form.saved".localized,
            isChanged: draft != start,
            // The usual week is only a suggestion until it is saved once.
            isIdle: draft == start && !model.availability.isEmpty,
            focused: $focused,
            save: { await model.problem { await model.saveAvailability(draft.payload) } }
        ) { form in
            ticket(form)
        } sections: { _ in
            PostingSection("business.hours.days".localized, done: draft.problem != .noDays) {
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { weekday in dayButton(weekday) }
                }
                .padding(10)
            }
            .id(Part.days)
            if !draft.open.isEmpty {
                PostingSection("business.hours.hours".localized, done: draft.problem == nil) { hourRows }
                    .id(Part.hours)
            }
        }
    }

    private func dayButton(_ weekday: Int) -> some View {
        let isOn = draft.days[weekday].isOpen
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { draft.toggle(weekday) }
        } label: {
            Text(BusinessText.day(weekday))
                .font(.system(size: 15, weight: .heavy))
                .foregroundColor(isOn ? .black : JourneyVisual.primaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(isOn ? JourneyVisual.lime : JourneyVisual.softSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .festiveSnow(cornerRadius: 15, when: isOn)
                .contentShape(Rectangle())
        }
        .buttonStyle(ScaleButtonStyle(scaleAmount: 0.92, hapticStyle: .light))
        .accessibilityLabel(BusinessText.day(weekday, isLong: true))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("business.hours.day.\(weekday)")
    }

    @ViewBuilder private var hourRows: some View {
        if draft.open.count > 1 {
            PostingSegmentTrack {
                PostingSegment("business.hours.even".localized, icon: nil, selected: draft.isEven) { draft.setEven(true) }
                    .accessibilityIdentifier("business.hours.even")
                PostingSegment("business.hours.uneven".localized, icon: nil, selected: !draft.isEven) { draft.setEven(false) }
                    .accessibilityIdentifier("business.hours.uneven")
            }
            .padding(10)
            PostingDivider()
        }
        if draft.isEven {
            if let first = draft.open.first { dayRows(first, name: nil) }
        } else {
            ForEach(draft.open, id: \.self) { weekday in
                if weekday != draft.open.first { PostingDivider() }
                dayRows(weekday, name: BusinessText.day(weekday, isLong: true))
            }
        }
    }

    @ViewBuilder private func dayRows(_ weekday: Int, name: String?) -> some View {
        let day = draft.days[weekday]
        VStack(alignment: .leading, spacing: 10) {
            if let name { Text(name).font(.system(size: 16, weight: .heavy)).foregroundColor(JourneyVisual.primaryText) }
            HStack(spacing: 8) {
                BusinessFormIcon("sun.max.fill")
                time(day.start, label: "business.hours.from") { minutes in draft.change(weekday) { $0.start = minutes } }
                Text(verbatim: "–").foregroundColor(JourneyVisual.secondaryText)
                time(day.end, label: "business.hours.to") { minutes in draft.change(weekday) { $0.end = minutes } }
                Spacer(minLength: 0)
                if day.rest == nil {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) {
                            draft.change(weekday) { day in
                                // Noon, or the middle of the day when noon is not inside it.
                                let middle = day.start < 720 && day.end > 780 ? 720 : (day.start + day.end) / 30 * 15 - 30
                                day.rest = middle..<(middle + 60)
                            }
                        }
                    } label: {
                        Label("business.hours.break".localized, systemImage: "plus")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(JourneyVisual.primaryText)
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(JourneyVisual.softSurface, in: Capsule())
                    }
                    .buttonStyle(ScaleButtonStyle(scaleAmount: 0.95, hapticStyle: .light))
                    .accessibilityIdentifier("business.hours.break.\(weekday)")
                }
            }
            if let rest = day.rest {
                HStack(spacing: 8) {
                    BusinessFormIcon("cup.and.saucer.fill")
                    time(rest.lowerBound, label: "business.hours.break.from") { minutes in
                        draft.change(weekday) { $0.rest = minutes..<max(minutes + 5, $0.rest?.upperBound ?? 0) }
                    }
                    Text(verbatim: "–").foregroundColor(JourneyVisual.secondaryText)
                    time(rest.upperBound, label: "business.hours.break.to") { minutes in
                        draft.change(weekday) { $0.rest = min($0.rest?.lowerBound ?? 0, minutes - 5)..<minutes }
                    }
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { draft.change(weekday) { $0.rest = nil } }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(JourneyVisual.secondaryText)
                            .frame(width: 36, height: 36)
                            .background(JourneyVisual.softSurface, in: Circle())
                    }
                    .accessibilityLabel("business.hours.break.remove".localized)
                    .accessibilityIdentifier("business.hours.break.remove.\(weekday)")
                }
                .transition(.opacity)
            }
            if !day.isRight {
                BusinessFormNote(text: (day.start < day.end ? "business.hours.break.wrong" : "business.hours.wrong").localized, isWarning: true)
                    .accessibilityIdentifier("business.hours.hint")
            }
        }
        .padding(14)
        .accessibilityElement(children: .contain)
    }

    private func time(_ minutes: Int, label: String, set: @escaping (Int) -> Void) -> some View {
        let day = Calendar.current.startOfDay(for: Date())
        return DatePicker(
            label.localized,
            selection: Binding(
                get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day) ?? day },
                set: { set(Calendar.current.component(.hour, from: $0) * 60 + Calendar.current.component(.minute, from: $0)) }
            ),
            displayedComponents: .hourAndMinute
        )
        .labelsHidden()
        .tint(JourneyVisual.accentText)
    }

    private func ticket(_ form: BusinessFormGuide) -> some View {
        let summary = draft.problem == .noDays ? "business.hours.none".localized : BusinessText.hours(draft.payload.map {
            BusinessAvailabilityRule(id: "", weekday: $0.weekday, startTime: $0.startTime, endTime: $0.endTime, isActive: true)
        })
        return PostingTicket(
            title: .constant(summary),
            prompt: "",
            limit: .max,
            category: "business.hours.badge".localized,
            place: "",
            isFixed: true,
            focus: $focused,
            field: .days,
            identifier: "business.hours",
            onTitleSubmit: {},
            onStubTap: { form.show(draft.open.isEmpty ? Part.days : Part.hours) }
        ) {
            BusinessCoverNight(ground: 0.545) { poster in
                BusinessShop(
                    name: model.profile?.displayName ?? "", category: BusinessCategory(rawValue: model.profile?.category ?? "") ?? .other,
                    lights: BusinessShopLights(sign: true, windows: !draft.open.isEmpty, garland: min(draft.open.count, 3)),
                    door: form.isSaved ? .open : .plain, width: min(poster.width * 0.76, 320)
                )
                .offset(x: -8, y: 10)
            }
        } stub: {
            VStack(alignment: .leading, spacing: 12) {
                BusinessWeekWindows(days: draft.days)
                Text("business.hours.week".localized(with: BusinessText.duration(draft.weekMinutes)))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white.opacity(0.65))
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeOut(duration: 0.2), value: draft.weekMinutes)
        }
    }
}

/// Seven windows of a house front: lit from opening to closing, dark during the break and on days off.
private struct BusinessWeekWindows: View {
    let days: [BusinessHoursDraft.Day]
    private let height: CGFloat = 46

    var body: some View {
        HStack(spacing: 8) {
            ForEach(days.indices, id: \.self) { weekday in
                let day = days[weekday]
                VStack(spacing: 6) {
                    ZStack(alignment: .top) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.09))
                        if day.isOpen && day.isRight {
                            let spans = day.rest.map { [day.start..<$0.lowerBound, $0.upperBound..<day.end] } ?? [day.start..<day.end]
                            ForEach(spans.indices, id: \.self) { index in
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(LinearGradient(colors: [Color(red: 1, green: 0.87, blue: 0.5), Color(red: 1, green: 0.71, blue: 0.27)], startPoint: .top, endPoint: .bottom))
                                    .frame(height: max(4, position(spans[index].upperBound) - position(spans[index].lowerBound)))
                                    .offset(y: position(spans[index].lowerBound))
                            }
                            .transition(.opacity)
                        }
                    }
                    .frame(height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(BusinessText.day(weekday))
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white.opacity(day.isOpen ? 0.95 : 0.45))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: days)
        .accessibilityHidden(true)
    }

    /// Six in the morning at the top, ten in the evening at the bottom.
    private func position(_ minutes: Int) -> CGFloat {
        CGFloat(min(max(minutes, 360), 1320) - 360) / 960 * height
    }
}

extension BusinessText {
    /// 0 is Monday: "пн" or "Понеділок".
    static func day(_ weekday: Int, isLong: Bool = false) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = AppLanguage.current.locale
        let name = (isLong ? calendar.standaloneWeekdaySymbols : calendar.shortWeekdaySymbols)[(weekday + 1) % 7]
        return isLong ? name.prefix(1).uppercased() + name.dropFirst() : cased(name)
    }
}
